import { describe, expect, it } from "vitest";
import { finishCatalogLoad, startCatalogLoad, type EngineCatalogData } from "@/lib/catalog-state";
import type { Category, Product } from "@/data/catalog";

const category: Category = {
  slug: "colecao-qa",
  name: "Coleção sintética",
  description: "Fixture para teste de estado.",
  image: "/images/fixture.webp",
};
const product: Product = {
  slug: "produto-qa",
  name: "Produto sintético",
  category: category.slug,
  description: "Fixture.",
  images: [],
  price: 1,
  colors: [],
  sizes: [],
  finishes: [],
  productionDays: "",
  published: true,
  personalizable: false,
  personalization: [],
};
const engineData = (): EngineCatalogData => ({ products: [product], categories: [category] });

describe("authoritative catalog snapshot contract", () => {
  it("starts loading with no projected product or category", () => {
    expect(startCatalogLoad()).toEqual({
      status: "loading", revision: 1, products: [], categories: [],
    });
  });

  it("distinguishes a successful empty catalog from an unavailable response", () => {
    const loading = startCatalogLoad();
    expect(finishCatalogLoad(loading, 1, { kind: "success", data: { products: [], categories: [] } })).toEqual({
      status: "empty", revision: 1, products: [], categories: [],
    });
    expect(finishCatalogLoad(loading, 1, { kind: "error" })).toEqual({
      status: "error", revision: 1, products: [], categories: [],
    });
    expect(finishCatalogLoad(loading, 1, { kind: "success", data: null }).status).toBe("error");
    expect(finishCatalogLoad(loading, 1, { kind: "success", data: undefined }).status).toBe("error");
  });

  it("retains real categories when a successful catalog has no products", () => {
    const loading = startCatalogLoad();
    const ready = finishCatalogLoad(loading, 1, { kind: "success", data: { products: [], categories: [category] } });
    expect(ready).toEqual({
      status: "ready", revision: 1, products: [], categories: [category],
    });
  });

  it("copies only the supplied engine lists into a ready snapshot", () => {
    const data = engineData();
    const ready = finishCatalogLoad(startCatalogLoad(), 1, { kind: "success", data });
    expect(ready).toEqual({ status: "ready", revision: 1, ...data });
    expect(ready.products).not.toBe(data.products);
    expect(ready.categories).not.toBe(data.categories);
  });

  it("clears projected data on retry and does not restore it on failure", () => {
    const ready = finishCatalogLoad(startCatalogLoad(), 1, { kind: "success", data: engineData() });
    const retry = startCatalogLoad(ready);
    expect(retry).toEqual({ status: "loading", revision: 2, products: [], categories: [] });
    expect(finishCatalogLoad(retry, 2, { kind: "error" })).toEqual({
      status: "error", revision: 2, products: [], categories: [],
    });
  });

  it("ignores late and duplicate completions instead of overwriting the newest result", () => {
    const first = startCatalogLoad();
    const second = startCatalogLoad(first);
    expect(finishCatalogLoad(second, first.revision, { kind: "success", data: engineData() })).toBe(second);
    expect(finishCatalogLoad(second, first.revision, { kind: "error" })).toBe(second);
    const newest = finishCatalogLoad(second, second.revision, { kind: "success", data: engineData() });
    expect(finishCatalogLoad(newest, second.revision, { kind: "error" })).toBe(newest);
  });
});
