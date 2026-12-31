import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { useLayoutEffect, type ComponentType, type ReactNode } from "react";
import { renderToString } from "react-dom/server";
import { brl, type Product } from "@/data/catalog";
import { CART_STORAGE_KEY, MAX_CART_LINE_QTY, decodeCartItems } from "@/lib/cart-storage";
import { CartProvider, useCart, type CartItem } from "@/lib/cart";
import { CatalogProvider } from "@/lib/catalog-store";
import type { CatalogSnapshot } from "@/lib/catalog-state";

const api = vi.hoisted(() => ({ success: vi.fn(), error: vi.fn(), navigate: vi.fn() }));
vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: Record<string, unknown>) => ({ ...options, useLoaderData: () => ({ product, category: null }), useSearch: () => ({}) }),
  notFound: vi.fn(),
  Link: ({ to, children, ...p }: { to: string; children: ReactNode; className?: string; "aria-label"?: string }) =>
    <a href={to} className={p.className} aria-label={p["aria-label"]}>{children}</a>,
  useNavigate: () => api.navigate,
}));
vi.mock("@/lib/shop.functions", () => ({ getCatalog: vi.fn(), getCatalogProduct: vi.fn(), getCatalogCategorySummary: vi.fn() }));
vi.mock("@tanstack/react-start", () => ({ createMiddleware: () => ({ server: (handler: unknown) => handler }) }));
vi.mock("sonner", () => ({ toast: { success: api.success, error: api.error } }));
vi.mock("@/components/ui/dialog", () => ({ Dialog: () => null, DialogContent: () => null, DialogTitle: () => null, DialogDescription: () => null }));
vi.mock("@/components/store/PhraseGenerator", () => ({
  aiField: () => ({ key: "frase", label: "Dedicatória" }),
  PhraseGenerator: ({ onApply }: { onApply: (p: Product, text: string, add: boolean) => void }) => <button type="button" onClick={() => onApply(product, "Lembrança QA", true)}>Aplicar proposta QA</button>,
}));

import { Route } from "@/routes/carrinho";
import { Route as ProductRoute } from "@/routes/produto.$slug";
import { Route as PersonalizedRoute } from "@/routes/personalizados";
import { Header } from "@/components/store/Header";
const CartPage = (Route as unknown as { component: ComponentType }).component;
const ProductPage = (ProductRoute as unknown as { component: ComponentType }).component;
const PersonalizedPage = (PersonalizedRoute as unknown as { component: ComponentType }).component;

const line: CartItem = { id: "linha-qa-1", slug: "produto-qa", qty: 2, options: { "Dedicatória": "Lembrança QA" } };
const missing: CartItem = { id: "linha-qa-2", slug: "ausente-qa", qty: 1, options: { Cor: "Azul" } };
const product: Product = {
  slug: line.slug, name: "Produto sintético QA", category: "qa", description: "Fixture",
  images: ["/qa.webp"], price: 30, colors: [], sizes: [], finishes: [], productionDays: "10 dias",
  published: true, personalizable: true, personalization: [{ type: "text", key: "frase", label: "Dedicatória", ai: true, maxLength: 140 }],
};
const data = { products: [product], categories: [{ slug: "qa", name: "Coleção QA", description: "Fixture", image: "/qa.webp" }] };
const ready: CatalogSnapshot = { status: "ready", revision: 1, ...data };
const empty: CatalogSnapshot = { status: "empty", revision: 1, products: [], categories: [] };
const error: CatalogSnapshot = { status: "error", revision: 1, products: [], categories: [] };
const loading: CatalogSnapshot = { status: "loading", revision: 1, products: [], categories: [] };
const never = () => new Promise<never>(() => {});
const store = (lines: CartItem[]) => localStorage.setItem(CART_STORAGE_KEY, JSON.stringify(lines));
const stored = () => decodeCartItems(localStorage.getItem(CART_STORAGE_KEY));
const mount = (snapshot: CatalogSnapshot, children: ReactNode = <CartPage />) =>
  render(<CartProvider><CatalogProvider strategy="engine" initialSnapshot={snapshot} loadCatalog={never}>{children}</CatalogProvider></CartProvider>);
const assertNoTotal = () => {
  expect(screen.queryByText("Subtotal de referência")).toBeNull();
  expect(screen.queryByRole("link", { name: "Solicitar encomenda" })).toBeNull();
};
function Probe() {
  const cart = useCart();
  return <><p>{cart.storageStatus}</p><p>Itens: {cart.items.length}</p><button type="button" onClick={() => { cart.add({ slug: "novo", qty: 1, options: {} }); cart.add({ slug: "outro", qty: 1, options: {} }); }}>Adicionar dois</button><button type="button" onClick={() => cart.clear()}>Limpar</button><button type="button" onClick={cart.retryStorage}>Recuperar</button></>;
}
function EarlyAdd() {
  const { add } = useCart();
  useLayoutEffect(() => { add({ slug: "cedo-qa", qty: 1, options: {} }); }, []); // mount before provider passive hydration
  return <Probe />;
}
beforeEach(() => { localStorage.clear(); vi.clearAllMocks(); });
afterEach(() => { cleanup(); vi.restoreAllMocks(); });

describe("integridade da hidratação e armazenamento do carrinho", () => {
  it("distinguishes missing raw from malformed and duplicate IDs", () => {
    expect(decodeCartItems(null)).toEqual({ status: "ready", items: [] });
    expect(decodeCartItems("")).toEqual({ status: "corrupt" });
    expect(decodeCartItems(JSON.stringify([line, line]))).toEqual({ status: "corrupt" });
  });
  it("hydrates persisted legacy data and retains rapid consecutive actions", () => {
    store([line]);
    render(<CartProvider><Probe /></CartProvider>);
    expect(screen.getByText("ready")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Adicionar dois" }));
    expect(screen.getByText("Itens: 3")).toBeTruthy();
    const current = stored();
    expect(current.status).toBe("ready");
    if (current.status !== "ready") throw new Error("unexpected corrupt storage");
    expect(current.items[0]).toEqual(line);
    expect(current.items.map((i) => i.slug)).toEqual([line.slug, "novo", "outro"]);
  });
  it("reads existing lines before the first action even before passive hydration", () => {
    store([line]);
    render(<CartProvider><EarlyAdd /></CartProvider>);
    expect(screen.getByText("Itens: 2")).toBeTruthy();
    const current = stored();
    expect(current.status).toBe("ready");
    if (current.status !== "ready") throw new Error("unexpected corrupt storage");
    expect(current.items[0]).toEqual(line);
    expect(current.items[1]?.slug).toBe("cedo-qa");
  });
  it("does not overwrite any corrupt raw storage even on explicit cart mutations", () => {
    const raw = JSON.stringify([line, { id: "inválido" }]);
    localStorage.setItem(CART_STORAGE_KEY, raw);
    render(<CartProvider><Probe /></CartProvider>);
    expect(screen.getByText("unavailable")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Adicionar dois" }));
    fireEvent.click(screen.getByRole("button", { name: "Limpar" }));
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe(raw);
    fireEvent.click(screen.getByRole("button", { name: "Recuperar" }));
    expect(screen.getByText("unavailable")).toBeTruthy();
  });
  it("keeps the previous known cart after storage write failures and retries explicitly", () => {
    store([line]);
    render(<CartProvider><Probe /></CartProvider>);
    const write = vi.spyOn(Storage.prototype, "setItem").mockImplementationOnce(() => { throw new Error("fixture storage outage"); });
    fireEvent.click(screen.getByRole("button", { name: "Adicionar dois" }));
    expect(screen.getByText("Itens: 1")).toBeTruthy();
    expect(screen.getByText("unavailable")).toBeTruthy();
    expect(stored()).toEqual({ status: "ready", items: [line] });
    expect(write).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole("button", { name: "Recuperar" }));
    expect(screen.getByText("ready")).toBeTruthy();
  });
  it("never writes when the initial storage read fails", () => {
    const read = vi.spyOn(Storage.prototype, "getItem").mockImplementationOnce(() => { throw new Error("fixture read outage"); });
    const write = vi.spyOn(Storage.prototype, "setItem");
    render(<CartProvider><Probe /></CartProvider>);
    expect(screen.getByText("unavailable")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Adicionar dois" }));
    expect(write).not.toHaveBeenCalled();
    expect(read).toHaveBeenCalledTimes(1);
  });
  it("preserves storage corrupted by another tab after successful hydration", () => {
    store([line]);
    render(<CartProvider><Probe /></CartProvider>);
    localStorage.setItem(CART_STORAGE_KEY, "{corrompido");
    fireEvent.click(screen.getByRole("button", { name: "Adicionar dois" }));
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe("{corrompido");
    expect(screen.getByText("unavailable")).toBeTruthy();
    expect(screen.getByText("Itens: 1")).toBeTruthy();
  });
});

describe("carrinho engine utiliza somente catálogo autorizado", () => {
  it("SSR before hydration never claims an empty cart or zero badge", () => {
    const html = renderToString(<CartProvider><CatalogProvider strategy="engine" initialSnapshot={ready} loadCatalog={never}><Header /><CartPage /></CatalogProvider></CartProvider>);
    expect(html).toContain("Carregando seu carrinho");
    expect(html).toContain("Carregando carrinho");
    expect(html).not.toContain("Seu carrinho está vazio");
    expect(html).not.toContain("Carrinho, 0 itens");
    expect(html).not.toContain("Subtotal de referência");
  });
  it("shows true empty only after storage confirms no persisted lines", () => {
    mount(error);
    expect(screen.getByRole("heading", { name: "Seu carrinho está vazio" })).toBeTruthy();
    assertNoTotal();
  });
  it("inaccessible or corrupt storage is not an empty cart", () => {
    localStorage.setItem(CART_STORAGE_KEY, "{corrompido");
    mount(ready);
    expect(screen.getByRole("alert")).toBeTruthy();
    expect(screen.queryByRole("heading", { name: "Seu carrinho está vazio" })).toBeNull();
    assertNoTotal();
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe("{corrompido");
  });
  it.each([loading, empty, error])("keeps stored lines and options without subtotal for $status", (snapshot) => {
    store([line, missing]);
    mount(snapshot);
    expect(screen.getByText("Referência: " + line.slug)).toBeTruthy();
    expect(screen.getByText("Referência: " + missing.slug)).toBeTruthy();
    expect(screen.getByText("Lembrança QA")).toBeTruthy();
    expect(screen.queryByRole("heading", { name: "Seu carrinho está vazio" })).toBeNull();
    assertNoTotal();
    expect(stored()).toEqual({ status: "ready", items: [line, missing] });
  });
  it("shows resolved rows and unresolved rows without a partial checkout", () => {
    store([line, missing]);
    mount(ready);
    expect(screen.getByText(product.name)).toBeTruthy();
    expect(screen.getByText("Referência: " + missing.slug)).toBeTruthy();
    expect(screen.getByText(brl(60), { normalizer: (text) => text })).toBeTruthy();
    assertNoTotal();
    expect(stored()).toEqual({ status: "ready", items: [line, missing] });
    fireEvent.click(screen.getByRole("button", { name: "Remover item " + missing.slug }));
    expect(stored()).toEqual({ status: "ready", items: [line] });
    expect(screen.getByRole("link", { name: "Solicitar encomenda" })).toBeTruthy();
  });
  it("recovers to complete authoritative totals without rewriting the cart on catalog retry", async () => {
    store([line]);
    const loader = vi.fn(async () => data);
    render(<CartProvider><CatalogProvider strategy="engine" initialSnapshot={error} loadCatalog={loader}><CartPage /></CatalogProvider></CartProvider>);
    assertNoTotal();
    fireEvent.click(screen.getByRole("button", { name: "Tentar novamente" }));
    await waitFor(() => expect(screen.getByRole("link", { name: "Solicitar encomenda" })).toBeTruthy());
    expect(screen.getAllByText(brl(60), { normalizer: (text) => text })).toHaveLength(2);
    expect(stored()).toEqual({ status: "ready", items: [line] });
  });
  it("blocks valid slug when the authoritative minimum quantity changed", () => {
    store([line]);
    mount({ ...ready, products: [{ ...product, minQty: 3 }] });
    expect(screen.getByText(/quantidade mínima é de 3/)).toBeTruthy();
    expect(screen.getByText("Lembrança QA")).toBeTruthy();
    assertNoTotal();
    expect(screen.queryByText(brl(60), { normalizer: (text) => text })).toBeNull();
    expect(stored()).toEqual({ status: "ready", items: [line] });
    fireEvent.click(screen.getByRole("button", { name: "Aumentar quantidade" }));
    expect(screen.getByRole("link", { name: "Solicitar encomenda" })).toBeTruthy();
  });
  it("blocks valid slug if saved variations or personalizations no longer match", () => {
    const badLine = { ...line, options: { ...line.options, Cor: "Cor antiga" } };
    store([badLine]);
    mount({ ...ready, products: [{ ...product, colors: ["Azul"] }] });
    expect(screen.getByText(/opção de cor não está disponível/)).toBeTruthy();
    expect(screen.getByText("Cor antiga")).toBeTruthy();
    assertNoTotal();
    expect(stored()).toEqual({ status: "ready", items: [badLine] });
  });
  it("does not display an invalid authoritative price or permit partial checkout", () => {
    store([line]);
    mount({ ...ready, products: [{ ...product, price: 0 }] });
    expect(screen.getByText(/Preço inválido cadastrado/)).toBeTruthy();
    expect(screen.queryByText(brl(0), { normalizer: (text) => text })).toBeNull();
    assertNoTotal();
  });
  it("keeps PDP displayed quantity and price identical to stored quantity at the existing limit", () => {
    const originalMinimum = product.minQty;
    try {
      product.minQty = MAX_CART_LINE_QTY - 1;
      mount(ready, <ProductPage />);
      const more = screen.getByRole("button", { name: "Aumentar" }) as HTMLButtonElement;
      const less = screen.getByRole("button", { name: "Diminuir" }) as HTMLButtonElement;
      expect(less.disabled).toBe(true);
      fireEvent.click(more);
      expect(more.disabled).toBe(true);
      expect(less.disabled).toBe(false);
      fireEvent.click(more);
      const add = screen.getByRole("button", { name: /Adicionar ao carrinho/ });
      expect(add.textContent).toContain(brl(product.price * MAX_CART_LINE_QTY));
      expect(screen.getByText(`Limite de ${MAX_CART_LINE_QTY} unidades por item no carrinho. A disponibilidade será confirmada na encomenda.`).getAttribute("role")).toBe("status");
      fireEvent.click(add);
      const saved = stored();
      expect(saved.status).toBe("ready");
      if (saved.status !== "ready") throw new Error("unexpected corrupt storage");
      expect(saved.items[0]?.qty).toBe(MAX_CART_LINE_QTY);
      expect(api.success).toHaveBeenCalledTimes(1);
      // An explicit second add remains a separate line, not a silent increase.
      fireEvent.click(add);
      const two = stored();
      expect(two.status).toBe("ready");
      if (two.status !== "ready") throw new Error("unexpected corrupt storage");
      expect(two.items.map((item) => item.qty)).toEqual([MAX_CART_LINE_QTY, MAX_CART_LINE_QTY]);
      expect(new Set(two.items.map((item) => item.id)).size).toBe(2);
      expect(api.success).toHaveBeenCalledTimes(2);
    } finally {
      if (originalMinimum === undefined) delete product.minQty;
      else product.minQty = originalMinimum;
    }
  });
  it.each([MAX_CART_LINE_QTY + 1, 1.5, 0, Number.NaN])("fails closed when projected minimum %s cannot be ordered", (invalidMinimum) => {
    const originalMinimum = product.minQty;
    try {
      product.minQty = invalidMinimum;
      store([line]);
      const raw = localStorage.getItem(CART_STORAGE_KEY);
      const view = mount(ready, <ProductPage />);
      expect(screen.getByRole("alert").textContent).toContain("quantidade mínima deste produto é incompatível");
      expect(screen.queryByRole("button", { name: /Adicionar ao carrinho/ })).toBeNull();
      expect(screen.queryByRole("button", { name: "Aumentar" })).toBeNull();
      const form = view.container.querySelector("form");
      if (!form) throw new Error("PDP form ausente");
      fireEvent.submit(form);
      expect(api.error).toHaveBeenCalledTimes(1);
      expect(api.success).not.toHaveBeenCalled();
      expect(api.navigate).not.toHaveBeenCalled();
      expect(localStorage.getItem(CART_STORAGE_KEY)).toBe(raw);
    } finally {
      if (originalMinimum === undefined) delete product.minQty;
      else product.minQty = originalMinimum;
    }
  });
  it("does not offer a silent increase above the existing limit in the cart", () => {
    const maximumLine = { ...line, qty: MAX_CART_LINE_QTY };
    store([maximumLine]);
    mount(ready);
    const more = screen.getByRole("button", { name: "Aumentar quantidade" }) as HTMLButtonElement;
    expect(more.disabled).toBe(true);
    expect(screen.getByRole("status").textContent).toContain(String(MAX_CART_LINE_QTY));
    fireEvent.click(more);
    expect(stored()).toEqual({ status: "ready", items: [maximumLine] });
    fireEvent.click(screen.getByRole("button", { name: "Diminuir quantidade" }));
    expect(more.disabled).toBe(false);
    expect(stored()).toEqual({ status: "ready", items: [{ ...maximumLine, qty: MAX_CART_LINE_QTY - 1 }] });
  });
  it("ProductDetail does not report success if stored cart rejects an add", () => {
    const raw = "{corrompido";
    localStorage.setItem(CART_STORAGE_KEY, raw);
    mount(ready, <ProductPage />);
    fireEvent.click(screen.getByRole("button", { name: /Adicionar ao carrinho/ }));
    expect(api.error).toHaveBeenCalledTimes(1);
    expect(api.success).not.toHaveBeenCalled();
    expect(api.navigate).not.toHaveBeenCalled();
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe(raw);
  });
  it("Personalizados does not navigate or report success when add fails", () => {
    const raw = "{corrompido";
    localStorage.setItem(CART_STORAGE_KEY, raw);
    mount(ready, <PersonalizedPage />);
    fireEvent.click(screen.getByRole("button", { name: "Aplicar proposta QA" }));
    expect(api.error).toHaveBeenCalledTimes(1);
    expect(api.success).not.toHaveBeenCalled();
    expect(api.navigate).not.toHaveBeenCalled();
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe(raw);
  });
  it("Personalizados retains legacy successful add and navigation", () => {
    render(<CartProvider><CatalogProvider loadCatalog={never}><PersonalizedPage /></CatalogProvider></CartProvider>);
    fireEvent.click(screen.getByRole("button", { name: "Aplicar proposta QA" }));
    expect(api.error).not.toHaveBeenCalled();
    expect(api.success).toHaveBeenCalledTimes(1);
    expect(api.navigate).toHaveBeenCalledWith({ to: "/carrinho" });
    const current = stored();
    expect(current.status).toBe("ready");
    if (current.status !== "ready") throw new Error("unexpected corrupt storage");
    expect(current.items[0]?.options["Dedicatória"]).toBe("Lembrança QA");
  });
  it("preserves the legacy empty presentation until activation", () => {
    store([missing]);
    render(<CartProvider><CatalogProvider loadCatalog={never}><CartPage /></CatalogProvider></CartProvider>);
    expect(screen.getByRole("heading", { name: "Seu carrinho está vazio" })).toBeTruthy();
    expect(screen.queryByText("Referência: " + missing.slug)).toBeNull();
    expect(stored()).toEqual({ status: "ready", items: [missing] });
  });
});
