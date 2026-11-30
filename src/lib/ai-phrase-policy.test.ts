import { describe, expect, it } from "vitest";
import type { PersonalizationOption, Product } from "@/data/catalog";
import { fit, resolvePhraseField } from "./ai-phrase-policy";

const field: PersonalizationOption = { type: "text", key: "frase", label: "Mensagem", maxLength: 12, ai: true };
const product: Pick<Product, "published" | "personalizable" | "personalization"> = {
  published: true, personalizable: true, personalization: [field],
};

describe("published phrase policy", () => {
  it("honors the lower of the client and catalog limits", () => {
    expect(resolvePhraseField(product, "frase", 400)?.limit).toBe(12);
    expect(resolvePhraseField(product, "frase", 7)?.limit).toBe(7);
    expect(resolvePhraseField(product, "frase", 1)?.limit).toBe(1);
  });
  it("rejects absent, unpublished and non-personalizable products", () => {
    for (const candidate of [null, { ...product, published: false }, { ...product, personalizable: false }]) {
      expect(resolvePhraseField(candidate, "frase", 100)).toBeNull();
    }
  });
  it("rejects missing, ambiguous or disabled fields", () => {
    expect(resolvePhraseField(product, "other", 100)).toBeNull();
    expect(resolvePhraseField({ ...product, personalization: [field, field] }, "frase", 100)).toBeNull();
    expect(resolvePhraseField({ ...product, personalization: [{ ...field, ai: false }] }, "frase", 100)).toBeNull();
    expect(resolvePhraseField({ ...product, personalization: [{ type: "notes", key: "frase", label: "Notas" }] }, "frase", 100)).toBeNull();
  });
  it("rejects malformed or unsafe catalog and client limits", () => {
    for (const maxLength of [0, -1, 401, NaN, 12.5]) {
      expect(resolvePhraseField({ ...product, personalization: [{ ...field, maxLength }] }, "frase", 100)).toBeNull();
      expect(resolvePhraseField(product, "frase", maxLength)).toBeNull();
    }
  });
  it("fits text including ellipsis within every small field limit", () => {
    for (let limit = 1; limit <= 40; limit++) {
      expect(fit("Uma mensagem especial para você, com todo o carinho.", limit).length).toBeLessThanOrEqual(limit);
    }
    expect(fit("ab", 1)).toBe("…");
    expect(fit("  a   b ", 3)).toBe("a b");
  });
  it("does not split a UTF-16 surrogate pair", () => {
    expect(fit("😀abc", 2)).toBe("…");
    expect(fit("😀abc", 3)).toBe("😀…");
  });
});
