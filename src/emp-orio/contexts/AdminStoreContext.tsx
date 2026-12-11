import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from "react";
import { useQueryClient } from "@tanstack/react-query";
import { clearAdminStoreCache } from "@/emp-orio/lib/adminStoreQueryKeys";

/**
 * Referência opaca da loja para a camada de interface.
 * Não representa nem presume o nome de uma coluna/tabela do banco.
 */
export type AdminStoreRef = string & { readonly __adminStoreRef: unique symbol };

export interface AdminStoreOption {
  ref: AdminStoreRef;
  name: string;
  logoUrl: string | null;
  permissions: Readonly<Record<string, boolean>>;
  role?: "admin" | "staff" | string;
}

export interface AdminStoreSnapshot {
  stores: readonly AdminStoreOption[];
  activeStore: AdminStoreOption | null;
}

/**
 * Porta de integração frontend.
 * A implementação real será fornecida somente após a aprovação do contrato Backend.
 * A preferência local é uma dica de UX; o servidor deve revalidar autorização.
 */
export interface AdminStoreAdapter {
  loadContext(input: {
    preferredStoreRef?: AdminStoreRef;
  }): Promise<AdminStoreSnapshot>;
  switchStore(input: {
    storeRef: AdminStoreRef;
  }): Promise<AdminStoreSnapshot>;
  clearStoreContext?(): Promise<void>;
}

export type AdminStoreStatus =
  | "loading"
  | "ready"
  | "switching"
  | "unavailable"
  | "error";

export interface AdminStoreContextValue {
  stores: readonly AdminStoreOption[];
  currentStoreId: AdminStoreRef | null;
  currentStoreName: string | null;
  currentStoreLogo: string | null;
  permissions: Readonly<Record<string, boolean>>;
  status: AdminStoreStatus;
  error: string | null;
  switchStore: (storeRef: AdminStoreRef) => Promise<void>;
  clearStoreContext: () => Promise<void>;
}

interface InternalState extends AdminStoreSnapshot {
  ownerUserId: string | null;
  status: AdminStoreStatus;
  error: string | null;
}

interface AdminStoreProviderProps {
  children: ReactNode;
  userId: string | null;
  adapter?: AdminStoreAdapter;
}

const PREFERENCE_PREFIX = "papelemi:admin:preferred-store:v1:";
const EMPTY_PERMISSIONS: Readonly<Record<string, boolean>> = Object.freeze({});

const AdminStoreContext = createContext<AdminStoreContextValue | null>(null);

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function createAdminStoreRef(value: string): AdminStoreRef {
  const normalized = value.trim();
  if (!UUID_PATTERN.test(normalized)) {
    throw new Error("A referência da loja deve ser um UUID válido.");
  }
  return normalized as AdminStoreRef;
}

function makeState(
  ownerUserId: string | null,
  status: AdminStoreStatus,
  stores: readonly AdminStoreOption[] = [],
  activeStore: AdminStoreOption | null = null,
  error: string | null = null,
): InternalState {
  return { ownerUserId, status, stores, activeStore, error };
}

function preferenceKey(userId: string) {
  return PREFERENCE_PREFIX + userId;
}

function readPreferredStore(userId: string): AdminStoreRef | null {
  try {
    const value = window.sessionStorage.getItem(preferenceKey(userId));
    return value ? createAdminStoreRef(value) : null;
  } catch {
    return null;
  }
}

function writePreferredStore(userId: string, storeRef: AdminStoreRef) {
  try {
    window.sessionStorage.setItem(preferenceKey(userId), storeRef);
  } catch {
    // A persistência é apenas uma conveniência de UX, nunca uma autorização.
  }
}

function removePreferredStore(userId: string) {
  try {
    window.sessionStorage.removeItem(preferenceKey(userId));
  } catch {
    // O contexto em memória continua sendo limpo mesmo sem sessionStorage.
  }
}

function normalizeSnapshot(input: AdminStoreSnapshot): AdminStoreSnapshot {
  if (!input || !Array.isArray(input.stores)) {
    throw new Error("Contrato de lojas inválido.");
  }

  const seen = new Set<string>();
  const stores = input.stores.map((candidate) => {
    if (
      !candidate ||
      typeof candidate.ref !== "string" ||
      !candidate.ref.trim() ||
      typeof candidate.name !== "string" ||
      !candidate.name.trim()
    ) {
      throw new Error("Uma loja retornada não possui identificação válida.");
    }

    const ref = createAdminStoreRef(candidate.ref);
    if (seen.has(ref)) throw new Error("O contrato retornou referências de loja duplicadas.");
    seen.add(ref);

    const rawPermissions =
      candidate.permissions && typeof candidate.permissions === "object"
        ? candidate.permissions
        : {};
    const permissions = Object.fromEntries(
      Object.entries(rawPermissions).filter((entry): entry is [string, boolean] =>
        typeof entry[1] === "boolean",
      ),
    );

    return {
      ref,
      name: candidate.name.trim(),
      logoUrl: typeof candidate.logoUrl === "string" ? candidate.logoUrl : null,
      permissions,
      role: candidate.role,
    };
  });

  const activeRef = input.activeStore?.ref;
  if (input.activeStore && (!activeRef || !seen.has(activeRef))) {
    throw new Error("A loja ativa não pertence à lista de lojas autorizadas.");
  }

  return {
    stores,
    activeStore: activeRef ? stores.find((store) => store.ref === activeRef) ?? null : null,
  };
}


export function AdminStoreProvider({
  children,
  userId,
  adapter,
}: AdminStoreProviderProps) {
  const queryClient = useQueryClient();
  const [state, setState] = useState<InternalState>(() =>
    makeState(userId, adapter ? "loading" : "unavailable"),
  );
  const stateRef = useRef(state);
  const previousUserIdRef = useRef(userId);
  const switchingRef = useRef(false);
  stateRef.current = state;

  useEffect(() => {
    let cancelled = false;
    const previousUserId = previousUserIdRef.current;

    if (previousUserId && previousUserId !== userId) {
      removePreferredStore(previousUserId);
      void clearAdminStoreCache(queryClient);
    }
    previousUserIdRef.current = userId;

    if (!userId) {
      setState(makeState(null, "unavailable"));
      return () => {
        cancelled = true;
      };
    }

    if (!adapter) {
      setState(makeState(userId, "unavailable"));
      return () => {
        cancelled = true;
      };
    }

    setState(makeState(userId, "loading"));
    const preferredStoreRef = readPreferredStore(userId);

    void adapter
      .loadContext(preferredStoreRef ? { preferredStoreRef } : {})
      .then((rawSnapshot) => {
        const snapshot = normalizeSnapshot(rawSnapshot);
        if (cancelled) return;

        if (snapshot.activeStore) {
          writePreferredStore(userId, snapshot.activeStore.ref);
        } else {
          removePreferredStore(userId);
        }

        setState(
          makeState(
            userId,
            snapshot.stores.length ? "ready" : "unavailable",
            snapshot.stores,
            snapshot.activeStore,
            snapshot.stores.length ? null : "Nenhuma loja autorizada está disponível para esta conta.",
          ),
        );
      })
      .catch(() => {
        if (cancelled) return;
        setState(
          makeState(userId, "error", [], null, "Não foi possível carregar as lojas autorizadas."),
        );
      });

    return () => {
      cancelled = true;
    };
  }, [adapter, queryClient, userId]);

  const clearStoreContext = useCallback(async () => {
    switchingRef.current = false;
    if (userId) removePreferredStore(userId);
    // Remove the active tenant from the UI immediately; server cleanup must not
    // leave the previous store visible while the network request is pending.
    setState(makeState(userId, "unavailable"));
    await clearAdminStoreCache(queryClient);
    try {
      await adapter?.clearStoreContext?.();
    } catch {
      // Logout must still clear the local context if the server cleanup is unavailable.
    }
  }, [adapter, queryClient, userId]);

  const switchStore = useCallback(
    async (storeRef: AdminStoreRef) => {
      const current = stateRef.current;
      if (
        !adapter ||
        !userId ||
        switchingRef.current ||
        current.ownerUserId !== userId ||
        current.status !== "ready"
      ) {
        return;
      }

      if (!current.stores.some((store) => store.ref === storeRef)) {
        setState({
          ...current,
          error: "Esta loja não está disponível para sua conta.",
        });
        return;
      }

      if (current.activeStore?.ref === storeRef) return;

      switchingRef.current = true;
      setState({ ...current, status: "switching", error: null });

      let adapterReturned = false;
      try {
        await clearAdminStoreCache(queryClient);
        const rawSnapshot = await adapter.switchStore({ storeRef });
        adapterReturned = true;
        const snapshot = normalizeSnapshot(rawSnapshot);

        if (snapshot.activeStore?.ref !== storeRef) {
          throw new Error("A troca não foi confirmada pelo adaptador.");
        }

        await clearAdminStoreCache(queryClient);
        writePreferredStore(userId, storeRef);
        setState(makeState(userId, "ready", snapshot.stores, snapshot.activeStore));
      } catch {
        await clearAdminStoreCache(queryClient);
        setState(
          adapterReturned
            ? makeState(userId, "error", [], null, "A resposta da troca não pôde ser validada. Recarregue o contexto antes de continuar.")
            : { ...current, status: "ready", error: "Não foi possível alternar de loja. A loja atual foi mantida." },
        );
      } finally {
        switchingRef.current = false;
      }
    },
    [adapter, queryClient, userId],
  );

  const visibleState =
    !adapter
      ? makeState(userId, "unavailable")
      : state.ownerUserId === userId
        ? state
        : makeState(userId, "loading");

  const value = useMemo<AdminStoreContextValue>(
    () => ({
      stores: visibleState.stores,
      currentStoreId: visibleState.activeStore?.ref ?? null,
      currentStoreName: visibleState.activeStore?.name ?? null,
      currentStoreLogo: visibleState.activeStore?.logoUrl ?? null,
      permissions: visibleState.activeStore?.permissions ?? EMPTY_PERMISSIONS,
      status: visibleState.status,
      error: visibleState.error,
      switchStore,
      clearStoreContext,
    }),
    [clearStoreContext, switchStore, visibleState],
  );

  return <AdminStoreContext.Provider value={value}>{children}</AdminStoreContext.Provider>;
}

export function useAdminStore() {
  const context = useContext(AdminStoreContext);
  if (!context) {
    throw new Error("useAdminStore deve ser utilizado dentro de AdminStoreProvider.");
  }
  return context;
}
