import { supabase } from "@/integrations/supabase/client";

export type AdminStoreRole = "admin" | "staff";

export interface AdminStoreOption {
  storeId: string;
  name: string;
  logoUrl: string | null;
  role: AdminStoreRole | string;
  admin: boolean;
  staff: boolean;
}

interface StoreRpcRow {
  store_id: string;
  name: string;
  logo_url: string | null;
  role: "admin" | "staff" | string;
}

export interface AdminStoreRpcClient {
  auth: {
    getSession(): Promise<{ data: { session: unknown | null }; error: unknown | null }>;
  };
  rpc(
    functionName: "get_user_stores" | "set_store_context" | "clear_store_context",
    params?: Record<string, unknown>,
  ): Promise<{ data: unknown; error: unknown | null }>;
}

function firstRow(value: unknown): StoreRpcRow | null {
  if (Array.isArray(value)) return (value[0] as StoreRpcRow | undefined) ?? null;
  if (value && typeof value === "object") return value as StoreRpcRow;
  return null;
}

function isUuid(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

export function toAdminStoreOption(row: StoreRpcRow): AdminStoreOption {
  if (!row.store_id || !isUuid(row.store_id) || !row.name) {
    throw new Error("O backend retornou uma loja sem identificação válida.");
  }

  return {
    storeId: row.store_id,
    name: row.name,
    logoUrl: row.logo_url ?? null,
    role: row.role,
    admin: row.role === "admin",
    staff: row.role === "staff",
  };
}

export function createAdminStoreContextAdapter(
  client: AdminStoreRpcClient = supabase as unknown as AdminStoreRpcClient,
) {
  async function requireAuthenticatedSession(): Promise<void> {
    const { data, error } = await client.auth.getSession();
    if (error) throw error;
    if (!data.session) {
      throw new Error("Sessão expirada. Entre novamente para continuar.");
    }
  }

  return {
    async getUserStores(): Promise<AdminStoreOption[]> {
      await requireAuthenticatedSession();
      const { data, error } = await client.rpc("get_user_stores");
      if (error) throw error;
      if (!Array.isArray(data)) {
        throw new Error("O backend retornou uma lista de lojas inválida.");
      }
      return data.map((row: StoreRpcRow) => toAdminStoreOption(row));
    },

    async setStoreContext(storeId: string): Promise<AdminStoreOption> {
      await requireAuthenticatedSession();
      if (!isUuid(storeId)) {
        throw new Error("O identificador da loja é inválido.");
      }

      const { data, error } = await client.rpc("set_store_context", {
        _store_id: storeId,
      });
      if (error) throw error;

      const row = firstRow(data);
      if (!row) {
        throw new Error("O backend não confirmou a loja ativa.");
      }

      const store = toAdminStoreOption(row);
      if (store.storeId !== storeId) {
        throw new Error("O backend confirmou uma loja diferente da solicitada.");
      }
      return store;
    },

    async clearStoreContext(): Promise<void> {
      await requireAuthenticatedSession();
      const { error } = await client.rpc("clear_store_context");
      if (error) throw error;
    },
  };
}

const defaultAdminStoreContextAdapter = createAdminStoreContextAdapter();

export const getUserStores = () =>
  defaultAdminStoreContextAdapter.getUserStores();
export const setStoreContext = (storeId: string) =>
  defaultAdminStoreContextAdapter.setStoreContext(storeId);
export const clearStoreContext = () =>
  defaultAdminStoreContextAdapter.clearStoreContext();
