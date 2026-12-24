import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import type { ReactNode } from "react";
import { brl, type Product } from "@/data/catalog";
import type { CatalogSnapshot } from "@/lib/catalog-state";
import { CatalogProvider } from "@/lib/catalog-store";

const api = vi.hoisted(() => ({ add: vi.fn(), generate: vi.fn(), navigate: vi.fn(), toastSuccess: vi.fn(), toastError: vi.fn() }));
vi.mock("@tanstack/react-router", () => ({
  Link: ({ children, ...p }: { children: ReactNode; className?: string; "aria-label"?: string }) => <a href="#" className={p.className} aria-label={p["aria-label"]}>{children}</a>,
  useNavigate: () => api.navigate,
}));
vi.mock("@tanstack/react-start", () => ({ useServerFn: () => api.generate }));
vi.mock("@/lib/ai.functions", () => ({ suggestPhrases: vi.fn() }));
vi.mock("@/lib/cart", () => ({ useCart: () => ({ add: api.add, count: 0, storageStatus: "ready" }) }));
vi.mock("@/lib/shop.functions", () => ({ getCatalog: vi.fn() }));
vi.mock("sonner", () => ({ toast: { success: api.toastSuccess, error: api.toastError } }));

import { Header } from "@/components/store/Header";
import { Footer } from "@/components/store/Footer";
import { ProductCard } from "@/components/store/ProductCard";
import { RelatedProducts } from "@/components/store/RelatedProducts";
import { PhraseGenerator } from "@/components/store/PhraseGenerator";

const p: Product = {
  slug: "produto-qa", name: "Produto sintético QA", category: "qa", description: "Fixture",
  images: ["/qa.webp"], price: 30, colors: [], sizes: [], finishes: [], productionDays: "10 dias",
  published: true, bestSeller: true, personalizable: true, minQty: 3,
  personalization: [{ type: "text", key: "frase", label: "Dedicatória", ai: true, maxLength: 140 }],
};
const related = { ...p, slug: "outro-qa", name: "Relacionado sintético QA" };
const data = { products: [p, related], categories: [{ slug: "qa", name: "Coleção QA", description: "Fixture", image: "/qa.webp" }] };
const ready: CatalogSnapshot = { status: "ready", revision: 1, ...data };
const empty: CatalogSnapshot = { status: "empty", revision: 1, products: [], categories: [] };
const error: CatalogSnapshot = { status: "error", revision: 1, products: [], categories: [] };
const loading: CatalogSnapshot = { status: "loading", revision: 1, products: [], categories: [] };
const never = () => new Promise<never>(() => {});
const mount = (snapshot: CatalogSnapshot, node: ReactNode) => render(<CatalogProvider strategy="engine" initialSnapshot={snapshot} loadCatalog={never}>{node}</CatalogProvider>);
beforeEach(() => vi.clearAllMocks());
afterEach(cleanup);

describe("shared opt-in catalog consumers", () => {
  it("retains fixed navigation when loading and never publishes invented categories", () => {
    mount(loading, <><Header /><Footer /></>);
    expect(screen.getAllByText("Carregando coleções…")).toHaveLength(2);
    expect(screen.getAllByText("Todos os produtos")).toHaveLength(2);
    expect(screen.queryByText("Coleção QA")).toBeNull();
  });
  it("distinguishes empty collections from an outage", () => {
    mount(empty, <><Header /><Footer /></>);
    expect(screen.getAllByText("Ainda não há coleções disponíveis.")).toHaveLength(2);
    expect(screen.queryByRole("button", { name: "Tentar novamente" })).toBeNull();
  });
  it("retries navigation without losing fixed links", async () => {
    const loader = vi.fn(async () => data);
    render(<CatalogProvider strategy="engine" initialSnapshot={error} loadCatalog={loader}><Header /><Footer /></CatalogProvider>);
    expect(screen.getAllByText("Coleções indisponíveis.", { exact: false }).length).toBeGreaterThan(0);
    fireEvent.click(screen.getAllByRole("button", { name: "Tentar novamente" })[0]!);
    await waitFor(() => expect(screen.getAllByText("Coleção QA")).toHaveLength(2));
    expect(loader).toHaveBeenCalledTimes(1);
  });
  it("shows compact mobile navigation status too", () => {
    mount(loading, <Header />);
    fireEvent.click(screen.getByRole("button", { name: "Abrir menu" }));
    expect(screen.getAllByText("Carregando coleções…")).toHaveLength(2);
    expect(screen.getAllByText("Nossa história")).toHaveLength(2);
  });
  it("keeps legacy navigation without catalog status", () => {
    render(<CatalogProvider loadCatalog={never}><Header /><Footer /></CatalogProvider>);
    expect(screen.queryByText("Carregando coleções…")).toBeNull();
    expect(screen.getAllByText("Todos os produtos")).toHaveLength(2);
  });
  it("guards quick-add for unavailable engine while preserving the verified card", () => {
    mount(error, <ProductCard p={p} />);
    expect(screen.getByText(p.name)).toBeTruthy();
    const button = screen.getByRole("button", { name: "Adição indisponível" });
    expect((button as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(button);
    expect(api.add).not.toHaveBeenCalled();
    expect(screen.queryByText(brl(p.price), { normalizer: (text) => text })).toBeNull();
    expect(screen.queryByText(/Produção:/)).toBeNull();
  });
  it("does not quick-add an item absent even from a ready engine snapshot", () => {
    mount(ready, <ProductCard p={{ ...p, slug: "ausente" }} />);
    expect((screen.getByRole("button", { name: "Adição indisponível" }) as HTMLButtonElement).disabled).toBe(true);
    expect(api.add).not.toHaveBeenCalled();
  });
  it("uses the authoritative minimum quantity for a valid quick-add", () => {
    mount(ready, <ProductCard p={p} />);
    fireEvent.click(screen.getByRole("button", { name: "Adicionar ao carrinho" }));
    expect(api.add).toHaveBeenCalledWith({ slug: p.slug, qty: 3, options: {} });
  });
  it("uses the current engine display and quantity when category SSR is older", () => {
    mount(ready, <ProductCard p={{ ...p, name: "Nome antigo QA", price: 999, minQty: 1, productionDays: "99 dias" }} />);
    expect(screen.getByText(p.name)).toBeTruthy();
    expect(screen.getByText(brl(p.price), { normalizer: (text) => text })).toBeTruthy();
    expect(screen.queryByText("Nome antigo QA")).toBeNull();
    expect(screen.queryByText(brl(999), { normalizer: (text) => text })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Adicionar ao carrinho" }));
    expect(api.add).toHaveBeenCalledWith({ slug: p.slug, qty: 3, options: {} });
  });
  it("reports the failed quick-add rather than a false success", () => {
    api.add.mockReturnValueOnce(false);
    mount(ready, <ProductCard p={p} />);
    fireEvent.click(screen.getByRole("button", { name: "Adicionar ao carrinho" }));
    expect(api.toastError).toHaveBeenCalledTimes(1);
    expect(api.toastSuccess).not.toHaveBeenCalled();
  });
  it("does not hide the legacy quick-add", () => {
    render(<CatalogProvider loadCatalog={never}><ProductCard p={p} /></CatalogProvider>);
    fireEvent.click(screen.getByRole("button", { name: "Adicionar ao carrinho" }));
    expect(api.add).toHaveBeenCalledWith({ slug: p.slug, qty: 3, options: {} });
  });
  it.each([loading, empty, error])("shows no related cards before authoritative products: $status", (snapshot) => {
    mount(snapshot, <RelatedProducts p={p} />);
    expect(screen.getByRole("heading", { name: "Você também pode gostar" })).toBeTruthy();
    expect(screen.queryByText(related.name)).toBeNull();
    expect(screen.getByRole(snapshot.status === "error" ? "alert" : "status")).toBeTruthy();
  });
  it("renders related products, excluding current product", () => {
    mount(ready, <RelatedProducts p={p} />);
    expect(screen.getByText(related.name)).toBeTruthy();
    expect(screen.queryByText(p.name)).toBeNull();
  });
  it.each([loading, empty, error])("does not mount a phrase wizard for an unavailable catalog: $status", (snapshot) => {
    mount(snapshot, <PhraseGenerator fixedProduct={p} onApply={vi.fn()} />);
    expect(screen.queryByText(/Etapa \d de 7/)).toBeNull();
    expect(api.generate).not.toHaveBeenCalled();
    expect(api.add).not.toHaveBeenCalled();
  });
  it("mounts the wizard only for an actual compatible fixed product", () => {
    mount(ready, <PhraseGenerator fixedProduct={p} onApply={vi.fn()} />);
    expect(screen.getByText("Etapa 2 de 7")).toBeTruthy();
    expect(api.generate).not.toHaveBeenCalled();
  });
  it("does not apply a changed dedication field to the older product form", () => {
    mount(ready, <PhraseGenerator fixedProduct={{ ...p, personalization: [{ type: "text", key: "other", label: "Dedicatória", ai: true, maxLength: 140 }] }} onApply={vi.fn()} />);
    expect(screen.getByText("Ainda não há produtos disponíveis para dedicatórias.")).toBeTruthy();
    expect(screen.queryByText(/Etapa \d de 7/)).toBeNull();
    expect(api.generate).not.toHaveBeenCalled();
  });
  it("legacy fixed-product wizard remains available", () => {
    render(<CatalogProvider loadCatalog={never}><PhraseGenerator fixedProduct={p} onApply={vi.fn()} /></CatalogProvider>);
    expect(screen.getByText("Etapa 2 de 7")).toBeTruthy();
    expect(api.generate).not.toHaveBeenCalled();
  });
});
