import { describe, expect, it } from "vitest";
import { products } from "../data/catalog";
import { productJsonLd, productJsonLdScript } from "./product-jsonld";
import { publicCanonical } from "./social-preview";

describe("public product JSON-LD — R22", () => {
  it("matches the existing published catalog without converting reference prices to offers", () => {
    const eligible = products.filter((p) => p.published);
    expect(eligible.length).toBeGreaterThan(0);
    for (const p of eligible) {
      const schema = productJsonLd(p);
      expect(schema).not.toBeNull();
      const canonical = publicCanonical(`/produto/${encodeURIComponent(p.slug)}`).href;
      expect(schema).toMatchObject({
        "@context": "https://schema.org",
        "@type": "Product",
        "@id": canonical + "#product",
        url: canonical,
        name: p.name,
        description: p.description,
      });
      expect(schema?.image).toEqual(p.images.map((image) => new URL(image, canonical).href));
      for (const field of ["offers", "price", "priceCurrency", "availability", "stock", "aggregateRating", "review", "personalization"]) {
        expect(schema).not.toHaveProperty(field);
      }
      expect(JSON.parse(productJsonLdScript(p) ?? "")).toEqual(schema);
    }
  });
  it("normalizes valid public images, removes duplicates and omits unsafe or missing pictures", () => {
    const p = { slug: "teste-seo", name: "Fixture de teste", description: "", published: true,
      images: ["/images/papelemi/teste.jpg", "/images/papelemi/teste.jpg", "https://example.invalid/teste.png", "http://example.invalid/teste.png", "//example.invalid/teste.png", "javascript:alert(1)", "https://user:pass@example.invalid/a.png", "invalid"] };
    expect(productJsonLd(p)?.image).toEqual(["https://www.papelemi.com.br/images/papelemi/teste.jpg", "https://example.invalid/teste.png"]);
    expect(productJsonLd({ ...p, images: [] })).not.toHaveProperty("image");
  });
  it("emits nothing for missing or unpublished products and protects the script boundary", () => {
    const p = { slug: "teste-seo", name: "Fixture de teste", description: "</script><script>fixture</script>", images: [], published: true };
    expect(productJsonLdScript(null)).toBeNull();
    expect(productJsonLdScript({ ...p, published: false })).toBeNull();
    expect(productJsonLdScript({ ...p, name: "" })).toBeNull();
    const serialized = productJsonLdScript(p) ?? "";
    expect(serialized).not.toContain("<");
    expect(JSON.parse(serialized).description).toBe(p.description);
  });
});
