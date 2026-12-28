import { describe, expect, it } from "vitest";
import { toAdminStoreOption } from "./admin-store-context";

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
});
