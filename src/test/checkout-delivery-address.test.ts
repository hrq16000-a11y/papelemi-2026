import { describe, expect, it, vi } from "vitest";
import { validateCheckoutDeliveryAddress } from "@/lib/checkout-delivery-address";

const address = {
  cep: "80010-000", city: "curitiba", state: "PR", municipalityIbgeId: 4106902,
  street: "Rua QA", number: "10", district: "Bairro QA", complement: "",
};
const curitiba = { id: 4106902, city: "Curitiba", state: "PR" };

describe("checkout delivery municipality and quoted destination", () => {
  it("normalizes the explicitly selected municipality without changing other address fields", async () => {
    const resolve = vi.fn().mockResolvedValue(curitiba);
    const result = await validateCheckoutDeliveryAddress(address, "80010000", "pr", resolve);
    expect(resolve).toHaveBeenCalledWith("curitiba", "PR");
    expect(result).toEqual({ ...address, cep: "80010000", city: "Curitiba" });
  });
  it("rejects conflicting quoted CEP before municipality lookup or quote work", async () => {
    const resolve = vi.fn();
    await expect(validateCheckoutDeliveryAddress(address, "80020000", "PR", resolve)).rejects.toThrow(/CEP utilizado na cotação/);
    expect(resolve).not.toHaveBeenCalled();
  });
  it("rejects a quoted UF different from the delivery UF before lookup", async () => {
    const resolve = vi.fn();
    await expect(validateCheckoutDeliveryAddress(address, "80010000", "SC", resolve)).rejects.toThrow(/UF utilizada na cotação/);
    expect(resolve).not.toHaveBeenCalled();
  });
  it("rejects a missing selection or invalid UF before lookup", async () => {
    const resolve = vi.fn();
    await expect(validateCheckoutDeliveryAddress({ ...address, municipalityIbgeId: 0 }, "80010000", "PR", resolve)).rejects.toThrow(/Selecione uma cidade/);
    await expect(validateCheckoutDeliveryAddress({ ...address, state: "XX" }, "80010000", "XX", resolve)).rejects.toThrow(/UF utilizada na cotação/);
    expect(resolve).not.toHaveBeenCalled();
  });
  it("rejects an incompatible IBGE id, municipality or UF", async () => {
    for (const result of [null, { ...curitiba, id: 9999999 }, { ...curitiba, city: "Palmas" }, { ...curitiba, state: "SC" }]) {
      await expect(validateCheckoutDeliveryAddress(address, "80010000", "PR", vi.fn().mockResolvedValue(result))).rejects.toThrow(/município oficial/);
    }
  });
  it("fails closed when official municipality validation is unavailable", async () => {
    const resolve = vi.fn().mockRejectedValue(new Error("unavailable"));
    await expect(validateCheckoutDeliveryAddress(address, "80010000", "PR", resolve)).rejects.toThrow(/Não foi possível validar a cidade/);
  });
});
