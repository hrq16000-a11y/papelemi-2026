import {
  createAdminStoreRef,
  type AdminStoreAdapter,
  type AdminStoreOption,
  type AdminStoreRef,
  type AdminStoreSnapshot,
} from "@/emp-orio/contexts/AdminStoreContext";
import { supabase } from "@/emp-orio/integrations/supabase/client";

interface StoreRpcRow {
  store_id: string;
  name: string;
  logo_url: string | null;
  role: "admin" | "staff" | string;
}

function firstRow(value: unknown): StoreRpcRow | null {
  if (Array.isArray(value)) return (value[0] as StoreRpcRow | undefined) ?? null;
  if (value && typeof value === "object") return value as StoreRpcRow;
  return null;
}

function toStoreOption(row: StoreRpcRow): AdminStoreOption {
  if (!row.store_id || !row.name) {
    throw new Error("O Backend retornou uma loja sem identificação válida.");
  }

  return {
    ref: createAdminStoreRef(row.store_id),
    name: row.name,
    logoUrl: row.logo_url ?? null,
    role: row.role,
    permissions: {
      admin: row.role === "admin",
      staff: row.role === "staff",
    },
  };
}

async function getUserStores(): Promise<AdminStoreOption[]> {
  const { data, error } = await (supabase as any).rpc("get_user_stores");
  if (error) throw error;
  if (!Array.isArray(data)) {
    throw new Error("O Backend retornou uma lista de lojas inválida.");
  }
  return data.map((row: StoreRpcRow) => toStoreOption(row));
}

async function setStoreContext(storeRef: AdminStoreRef): Promise<AdminStoreOption> {
  const { data, error } = await (supabase as any).rpc("set_store_context", {
    _store_id: storeRef,
  });
  if (error) throw error;

  const row = firstRow(data);
  if (!row) {
    throw new Error("O Backend não confirmou a loja ativa.");
  }

  const store = toStoreOption(row);
  if (store.ref !== storeRef) {
    throw new Error("O Backend confirmou uma loja diferente da solicitada.");
  }

  return store;
}

export const adminStoreAdapter: AdminStoreAdapter = {
  async loadContext({ preferredStoreRef }): Promise<AdminStoreSnapshot> {
    const stores = await getUserStores();
    if (stores.length === 0) {
      return { stores, activeStore: null };
    }

    const selected =
      stores.find((store) => store.ref === preferredStoreRef) ?? stores[0];

    const activeStore = await setStoreContext(selected.ref);
    return { stores, activeStore };
  },

  async switchStore({ storeRef }): Promise<AdminStoreSnapshot> {
    const stores = await getUserStores();
    const selected = stores.find((store) => store.ref === storeRef);

    if (!selected) {
      throw new Error("Esta loja não está disponível para a conta autenticada.");
    }

    const activeStore = await setStoreContext(storeRef);
    return { stores, activeStore };
  },

  async clearStoreContext() {
    const { error } = await (supabase as any).rpc("clear_store_context");
    if (error) throw error;
  },
};
