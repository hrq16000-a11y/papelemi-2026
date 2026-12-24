import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { useState } from "react";
import { hydrateRoot } from "react-dom/client";
import { renderToString } from "react-dom/server";
import type { Product } from "@/data/catalog";
import { CatalogProvider, useCatalog } from "@/lib/catalog-store";
import type { CatalogSnapshot, EngineCatalogData } from "@/lib/catalog-state";
import { isPublicCatalogPath, isRootCatalogEnabled, loadProjectedPublicCatalog, projectPublicCatalog, resolveRootCatalog } from "@/lib/catalog-root-snapshot";

vi.mock("@/lib/shop.functions", () => ({ getCatalog: vi.fn() }));

const p: Product = {
  slug: "produto-qa", name: "Produto QA A", category: "colecao-qa", description: "Fixture",
  images: ["/images/qa.webp"], price: 30, promoPrice: 25, colors: [], sizes: [], finishes: [], productionDays: "10 dias",
  published: true, personalizable: true, personalization: [{ type: "text", key: "frase", label: "Dedicatória", ai: true, maxLength: 100 }],
  minQty: 2, stock: 3, requiresShipping: false,
};
const cat = { slug: p.category, name: "Coleção QA", description: "Fixture", image: "/images/qa.webp" };
const data = (name = p.name): EngineCatalogData => ({ products: [{ ...p, name }], categories: [cat] });
const ready = (name = p.name): CatalogSnapshot => ({ status: "ready", revision: 1, ...data(name) });
const empty: CatalogSnapshot = { status: "empty", revision: 1, products: [], categories: [] };
const error: CatalogSnapshot = { status: "error", revision: 1, products: [], categories: [] };
function deferred() {
  let resolve!: (value: EngineCatalogData) => void;
  const promise = new Promise<EngineCatalogData>((done) => { resolve = done; });
  return { promise, resolve };
}
function Probe() {
  const catalog = useCatalog();
  const [note, setNote] = useState("");
  return <div>
    <p data-testid="status">{catalog.status}</p><p data-testid="revision">{catalog.revision}</p>
    <p data-testid="name">{catalog.getProduct(p.slug)?.name ?? "sem produto"}</p>
    <p data-testid="count">{catalog.products.length}</p>
    <input aria-label="Rascunho QA" value={note} onChange={(e) => setNote(e.target.value)} />
    <button type="button" onClick={catalog.retry}>Tentar novamente</button>
  </div>;
}
const name = () => screen.getByTestId("name").textContent;
const rev = () => Number(screen.getByTestId("revision").textContent);
afterEach(cleanup);

describe("root SSR adapter: explicit deployment flag and path allowlist", () => {
  it("never enables on truthy values or URL parameters", async () => {
    const load = vi.fn(async () => data());
    for (const value of [undefined, "false", "1", true, "TRUE", " true "]) {
      expect(isRootCatalogEnabled(value)).toBe(false);
      expect(await resolveRootCatalog("/", value, load)).toEqual({ kind: "legacy" });
    }
    expect(load).not.toHaveBeenCalled();
    expect(isRootCatalogEnabled("true")).toBe(true);
  });
  it("allows storefront, legal, cart and known detail/tracking paths", () => {
    for (const path of ["/", "/loja", "/kits", "/presentes", "/personalizados", "/sobre", "/contato", "/politica-de-privacidade", "/termos-de-uso", "/carrinho", "/checkout", "/categoria/colecao-qa", "/produto/produto-qa", "/pedido/qa-id", "/loja/"]) {
      expect(isPublicCatalogPath(path), path).toBe(true);
    }
  });
  it("never fetches admin, escaped admin, technical or unknown paths on opt-in", async () => {
    const load = vi.fn(async () => data());
    for (const path of ["/admin", "/admin/", "/admin/produtos", "/ADMIN", "/%61dmin", "/admin%2Fprodutos", "/sitemap.xml", "/robots.txt", "/api/catalog", "/produto/../admin", "/produto/x%2Fy", "/desconhecido", "/checkout?engine=true", "//loja", "/%malformado"]) {
      expect(isPublicCatalogPath(path), path).toBe(false);
      expect(await resolveRootCatalog(path, "true", load)).toEqual({ kind: "skip" });
    }
    expect(load).not.toHaveBeenCalled();
  });
  it("projects published fields only and strips nested server-only extras", async () => {
    const withExtras = {
      products: [{ ...p, internalToken: "SECRET_ROW", personalization: [{ ...p.personalization[0], secret: "SECRET_FIELD" }] },
        { ...p, slug: "draft-qa", published: false, name: "SECRET_DRAFT" }],
      categories: [{ ...cat, tenantSecret: "SECRET_CATEGORY" }],
      credentials: "SECRET_ROOT",
    };
    const load = vi.fn(async () => withExtras);
    const result = await resolveRootCatalog("/loja", "true", load);
    expect(load).toHaveBeenCalledTimes(1);
    if (result.kind !== "engine" || result.snapshot.status !== "ready") throw new Error("expected ready root");
    expect(result.snapshot.products).toEqual([p]);
    expect(result.snapshot.categories).toEqual([cat]);
    expect(JSON.stringify(result)).not.toContain("SECRET");
    // A future engine retry uses precisely the same loader projection.
    const retryData = await loadProjectedPublicCatalog(load);
    expect(retryData).toEqual({ products: result.snapshot.products, categories: result.snapshot.categories });
    expect(JSON.stringify(retryData)).not.toContain("SECRET");
  });
  it("does not serialize tracking identifiers or loader errors", async () => {
    const load = vi.fn(async () => { throw new Error("PRIVATE-ERROR"); });
    const result = await resolveRootCatalog("/pedido/PRIVATE-QA-ID", "true", load);
    expect(load).toHaveBeenCalledWith();
    expect(result).toEqual({ kind: "engine", snapshot: error });
    expect(JSON.stringify(result)).not.toContain("PRIVATE");
  });
  it("rejects invalid commercial fields using checkout/catalog constraints, including on retry", async () => {
    for (const invalid of [{ price: -1 }, { price: 0 }, { price: Infinity }, { promoPrice: 30 }, { promoPrice: -1 }, { stock: -1 }, { stock: 1.5 }, { weightKg: -1 }, { heightCm: -1 }, { minQty: 0 }, { minQty: 1.5 }, { minQty: 1000 }]) {
      const load = async () => ({ products: [{ ...p, ...invalid }], categories: [cat] });
      expect(await resolveRootCatalog("/", "true", load)).toEqual({ kind: "engine", snapshot: error });
      expect(await loadProjectedPublicCatalog(load)).toBeNull();
    }
    expect(projectPublicCatalog({ products: [{ ...p, stock: 0, weightKg: 0, widthCm: 0, minQty: 1 }], categories: [cat] })?.products[0]?.stock).toBe(0);
  });
  it("distinguishes valid empty from malformed/duplicate/orphan catalog", async () => {
    expect(await resolveRootCatalog("/", "true", async () => ({ products: [], categories: [] }))).toEqual({ kind: "engine", snapshot: empty });
    for (const value of [null, { products: "bad" }, { products: [p, p], categories: [cat] }, { products: [p], categories: [] }]) {
      expect(projectPublicCatalog(value)).toBeNull();
      expect(await resolveRootCatalog("/", "true", async () => value)).toEqual({ kind: "engine", snapshot: error });
    }
  });
});

describe("SSR snapshot hydration and navigation reconciliation", () => {
  it.each([ready(), empty, error])("hydrates an already-resolved $status snapshot with zero duplicate client requests", async (snapshot) => {
    const loader = vi.fn(async () => data());
    const node = <CatalogProvider strategy="engine" initialSnapshot={snapshot} loadCatalog={loader}><Probe /></CatalogProvider>;
    const container = document.createElement("div");
    container.innerHTML = renderToString(node);
    document.body.appendChild(container);
    const onRecoverableError = vi.fn();
    let root: ReturnType<typeof hydrateRoot> | undefined;
    try {
      await act(async () => { root = hydrateRoot(container, node, { onRecoverableError }); });
      expect(container.querySelector('[data-testid="status"]')?.textContent).toBe(snapshot.status);
      expect(container.querySelector('[data-testid="name"]')?.textContent).toBe(snapshot.status === "ready" ? p.name : "sem produto");
      expect(loader).not.toHaveBeenCalled();
      expect(onRecoverableError).not.toHaveBeenCalled();
    } finally {
      if (root) await act(async () => { root?.unmount(); });
      container.remove();
    }
  });
  it("adopts a newer root snapshot immediately without resetting child input or fetching twice", () => {
    const loader = vi.fn(async () => data());
    const first = ready();
    const next = ready("Produto QA B");
    const view = render(<CatalogProvider strategy="engine" initialSnapshot={first} loadCatalog={loader}><Probe /></CatalogProvider>);
    const before = rev();
    fireEvent.change(screen.getByRole("textbox", { name: "Rascunho QA" }), { target: { value: "Rascunho preservado" } });
    view.rerender(<CatalogProvider strategy="engine" initialSnapshot={next} loadCatalog={loader}><Probe /></CatalogProvider>);
    expect(name()).toBe("Produto QA B");
    expect(rev()).toBeGreaterThan(before);
    expect((screen.getByRole("textbox", { name: "Rascunho QA" }) as HTMLInputElement).value).toBe("Rascunho preservado");
    expect(loader).not.toHaveBeenCalled();
    const adopted = rev();
    view.rerender(<CatalogProvider strategy="engine" initialSnapshot={next} loadCatalog={loader}><Probe /></CatalogProvider>);
    expect(rev()).toBe(adopted);
  });
  it("invalidates an older in-flight retry when a new root result arrives and accepts the next retry", async () => {
    const older = deferred();
    const newer = deferred();
    const loader = vi.fn().mockReturnValueOnce(older.promise).mockReturnValueOnce(newer.promise);
    const first = ready();
    const next = ready("Produto QA B");
    const view = render(<CatalogProvider strategy="engine" initialSnapshot={first} loadCatalog={loader}><Probe /></CatalogProvider>);
    fireEvent.click(screen.getByRole("button", { name: "Tentar novamente" }));
    expect(screen.getByTestId("status").textContent).toBe("loading");
    const retryRevision = rev();
    view.rerender(<CatalogProvider strategy="engine" initialSnapshot={next} loadCatalog={loader}><Probe /></CatalogProvider>);
    expect(name()).toBe("Produto QA B");
    expect(rev()).toBeGreaterThan(retryRevision);
    await act(async () => { older.resolve(data("Produto QA obsoleto")); });
    expect(name()).toBe("Produto QA B");
    const adopted = rev();
    fireEvent.click(screen.getByRole("button", { name: "Tentar novamente" }));
    expect(rev()).toBeGreaterThan(adopted);
    await act(async () => { newer.resolve(data("Produto QA atual")); });
    await waitFor(() => expect(name()).toBe("Produto QA atual"));
    expect(loader).toHaveBeenCalledTimes(2);
  });
  it("root error and empty replace previous ready data without fallback or refetch", () => {
    const loader = vi.fn(async () => data());
    const view = render(<CatalogProvider strategy="engine" initialSnapshot={ready()} loadCatalog={loader}><Probe /></CatalogProvider>);
    view.rerender(<CatalogProvider strategy="engine" initialSnapshot={error} loadCatalog={loader}><Probe /></CatalogProvider>);
    expect(screen.getByTestId("status").textContent).toBe("error");
    expect(screen.getByTestId("count").textContent).toBe("0");
    view.rerender(<CatalogProvider strategy="engine" initialSnapshot={empty} loadCatalog={loader}><Probe /></CatalogProvider>);
    expect(screen.getByTestId("status").textContent).toBe("empty");
    expect(name()).toBe("sem produto");
    expect(loader).not.toHaveBeenCalled();
  });
  it("legacy default still mounts its existing loader and ignores incoming engine snapshots", async () => {
    const loader = vi.fn(async () => data("Legado QA"));
    const view = render(<CatalogProvider loadCatalog={loader}><Probe /></CatalogProvider>);
    await waitFor(() => expect(name()).toBe("Legado QA"));
    view.rerender(<CatalogProvider loadCatalog={loader} initialSnapshot={ready("SSR não ativado")}><Probe /></CatalogProvider>);
    expect(name()).toBe("Legado QA");
    expect(loader).toHaveBeenCalledTimes(1);
  });
});
