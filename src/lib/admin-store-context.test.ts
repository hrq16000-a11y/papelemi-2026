import { describe, expect, it } from "vitest";
import { createAdminStoreContextAdapter, toAdminStoreOption } from "./admin-store-context";

describe("admin store context adapter", () => {
  it("validates and normalizes an authorized store", () => {
    expect(
      toAdminStoreOption({
        store_id: "00000000-0000-4000-8000-000000000001",
        name: "PapeLemi",
        logo_url: null,
        role: "admin",
      }),
    ).toEqual({
      storeId: "00000000-0000-4000-8000-000000000001",
      name: "PapeLemi",
      logoUrl: null,
      role: "admin",
      admin: true,
      staff: false,
    });
  });

  it("rejects a malformed store UUID", () => {
    expect(() =>
      toAdminStoreOption({
        store_id: "not-a-uuid",
        name: "Loja inválida",
        logo_url: null,
        role: "staff",
      }),
    ).toThrow("identificação válida");
  });

  it("rejects a store without a name", () => {
    expect(() =>
      toAdminStoreOption({
        store_id: "00000000-0000-4000-8000-000000000002",
        name: "",
        logo_url: null,
        role: "staff",
      }),
    ).toThrow("identificação válida");
  });

  it("lists only stores returned by the backend", async () => {
    const calls: Array<{ name: string; params?: Record<string, unknown> }> = [];
    const adapter = createAdminStoreContextAdapter({
      auth: {
        getSession: async () => ({
          data: { session: { access_token: "synthetic" } },
          error: null,
        }),
      },
      rpc: async (name, params) => {
        calls.push({ name, params });
        return {
          data: [
            {
              store_id: "00000000-0000-4000-8000-000000000001",
              name: "PapeLemi",
              logo_url: null,
              role: "admin",
            },
          ],
          error: null,
        };
      },
    });

    await expect(adapter.getUserStores()).resolves.toHaveLength(1);
    expect(calls).toEqual([{ name: "get_user_stores", params: undefined }]);
  });

  it("rejects expired sessions before calling store RPCs", async () => {
    const adapter = createAdminStoreContextAdapter({
      auth: {
        getSession: async () => ({ data: { session: null }, error: null }),
      },
      rpc: async () => ({ data: [], error: null }),
    });

    await expect(adapter.getUserStores()).rejects.toThrow("Sessão expirada");
  });

  it("rejects backend confirmation of a different store", async () => {
    const requestedStoreId = "00000000-0000-4000-8000-000000000001";
    const adapter = createAdminStoreContextAdapter({
      auth: {
        getSession: async () => ({
          data: { session: { access_token: "synthetic" } },
          error: null,
        }),
      },
      rpc: async () => ({
        data: [
          {
            store_id: "00000000-0000-4000-8000-000000000002",
            name: "Outra loja",
            logo_url: null,
            role: "staff",
          },
        ],
        error: null,
      }),
    });

    await expect(adapter.setStoreContext(requestedStoreId)).rejects.toThrow(
      "loja diferente",
    );
  });
});
