import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, act } from "@testing-library/react";
import { renderToString } from "react-dom/server";
import { webcrypto } from "node:crypto";
import type { ComponentType, ReactNode } from "react";
import type { Product } from "@/data/catalog";
import { CART_STORAGE_KEY } from "@/lib/cart-storage";
import { CartProvider, type CartItem } from "@/lib/cart";
import { CatalogProvider } from "@/lib/catalog-store";
import type { CatalogSnapshot } from "@/lib/catalog-state";
import { ORDER_REQUEST_KEY, decodeOrderRequest, hashCart, selectOrderRequest, type OrderRequestAttempt } from "@/lib/checkout-request-state";

const api = vi.hoisted(() => ({ quote: vi.fn(), coupon: vi.fn(), order: vi.fn(), toastSuccess: vi.fn(), toastError: vi.fn(), navigate: vi.fn() }));
vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: unknown) => options,
  Link: ({ children, to }: { children: ReactNode; to: string }) => <a href={to}>{children}</a>,
  useNavigate: () => api.navigate,
}));
vi.mock("@/lib/shop.functions", () => ({ getCatalog: vi.fn(), getOrderQuote: api.quote, validateCoupon: api.coupon, createOrder: api.order }));
vi.mock("sonner", () => ({ toast: { success: api.toastSuccess, error: api.toastError } }));
vi.mock("@/components/checkout/DeliveryMunicipalityField", () => ({
  DeliveryMunicipalityField: ({ onChange }: { onChange: (value: { id: number; city: string; state: string }) => void }) =>
    <button type="button" onClick={() => onChange({ id: 4106902, city: "Cidade QA", state: "PR" })}>Selecionar município QA</button>,
}));
import { Route } from "@/routes/checkout";
const Checkout = (Route as unknown as { component: ComponentType }).component;

const line: CartItem = { id: "qa-line-1", slug: "qa-product", qty: 2, options: { Nome: "Fixture QA" } };
const newLine: CartItem = { ...line, id: "qa-line-2" };
const product: Product = {
  slug: line.slug, name: "Produto sintético", category: "qa", description: "Fixture", images: [], price: 30,
  colors: [], sizes: [], finishes: [], productionDays: "10 dias", published: true, personalizable: true,
  personalization: [{ type: "text", key: "nome", label: "Nome", maxLength: 100 }],
};
const data = { products: [product], categories: [{ slug: "qa", name: "Coleção QA", description: "Fixture", image: "/qa.webp" }] };
const ready: CatalogSnapshot = { status: "ready", revision: 1, ...data };
const empty: CatalogSnapshot = { status: "empty", revision: 1, products: [], categories: [] };
const error: CatalogSnapshot = { status: "error", revision: 1, products: [], categories: [] };
const loading: CatalogSnapshot = { status: "loading", revision: 1, products: [], categories: [] };
const never = () => new Promise<never>(() => {});
const store = (lines: CartItem[]) => localStorage.setItem(CART_STORAGE_KEY, JSON.stringify(lines));
const mount = (snapshot: CatalogSnapshot, strategy: "engine" | "legacy" = "engine") =>
  render(<CartProvider><CatalogProvider strategy={strategy} initialSnapshot={snapshot} loadCatalog={never}><Checkout /></CatalogProvider></CartProvider>);
const requestId = "12345678-1234-4234-8234-123456789abc";
const option = { id: "qa-frete", provider: "QA", service_name: "Entrega QA", price: 10, estimated_delivery_days: "2 dias", estimated: true, requiresConfirmation: false };
type MockQuoteInput = { data: { items: Array<{ slug: string; qty: number; options: Record<string, string> }>; shippingOptionId?: string } };
function quoteFor(input: MockQuoteInput, name = "Produto sintético", price = 30) {
  const items = input.data.items.map((i) => ({ ...i, name, unit_price: price, line_total: price * i.qty }));
  const subtotal = items.reduce((n, i) => n + i.line_total, 0);
  const chosen = input.data.shippingOptionId === option.id;
  return { items, couponCode: null, quoteToken: `fixture-quote-${price}`, subtotal, discount: 0, shipping: chosen ? 10 : 0,
    total: subtotal + (chosen ? 10 : 0), shippingOptions: [option], selectedShippingOption: chosen ? option : null,
    selectedShippingOptionId: chosen ? option.id : null, shippingSelectionChanged: false };
}
function deferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>((done) => { resolve = done; });
  return { promise, resolve };
}
const fakeOrder = { orderId: "qa-order-confirmed", paymentReady: false, total: 70, initPoint: null };
const button = () => screen.getByRole("button", { name: "Registrar solicitação" }) as HTMLButtonElement;

async function completeForm() {
  await waitFor(() => expect(api.quote).toHaveBeenCalled());
  fireEvent.change(screen.getByRole("textbox", { name: "CEP" }), { target: { value: "80000000" } });
  fireEvent.click(screen.getByRole("button", { name: "Selecionar município QA" }));
  fireEvent.click(await screen.findByRole("radio", { name: /Entrega QA/ }));
  fireEvent.click(screen.getByRole("checkbox"));
  await waitFor(() => expect(button().disabled).toBe(false));
  const form = button().closest("form");
  if (!form) throw new Error("missing checkout form");
  return form;
}

beforeEach(() => {
  localStorage.clear();
  api.quote.mockReset().mockImplementation(async (input: MockQuoteInput) => quoteFor(input));
  api.coupon.mockReset();
  api.order.mockReset();
  api.toastSuccess.mockClear();
  api.toastError.mockClear();
  api.navigate.mockClear();
  vi.stubGlobal("crypto", webcrypto);
});
afterEach(() => { cleanup(); vi.restoreAllMocks(); vi.unstubAllGlobals(); });

describe("checkout direct engine gate and stale async responses", () => {
  it("SSR before hydration does not show false empty or totals", () => {
    const html = renderToString(<CartProvider><CatalogProvider strategy="engine" initialSnapshot={ready} loadCatalog={never}><Checkout /></CatalogProvider></CartProvider>);
    expect(html).toContain("Conferindo carrinho");
    expect(html).not.toContain("Seu carrinho está vazio");
    expect(html).not.toContain("Total de referência");
    expect(api.quote).not.toHaveBeenCalled();
  });
  it.each([loading, empty, error])("does not quote on a direct route when catalog is $status", (snapshot) => {
    store([line]); mount(snapshot);
    expect(screen.getByRole("heading", { name: "Conferir encomenda" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Registrar solicitação" })).toBeNull();
    expect(api.quote).not.toHaveBeenCalled();
    expect(api.coupon).not.toHaveBeenCalled();
    expect(api.order).not.toHaveBeenCalled();
  });
  it("blocks partial or invalid stored rows before making a quote", () => {
    store([line, { ...newLine, slug: "ausente" }]); mount(ready);
    expect(screen.getByRole("alert")).toBeTruthy();
    expect(api.quote).not.toHaveBeenCalled();
    expect(screen.queryByText("Total de referência")).toBeNull();
  });
  it("does not quote if authoritative minimum/option mismatch", () => {
    store([line]); mount({ ...ready, products: [{ ...product, minQty: 3 }] });
    expect(screen.getByRole("alert")).toBeTruthy();
    expect(api.quote).not.toHaveBeenCalled();
  });
  it("blocks malformed existing request marker instead of silently replacing the id", () => {
    store([line]); localStorage.setItem(ORDER_REQUEST_KEY, "{corrompido"); mount(ready);
    expect(screen.getByRole("alert")).toBeTruthy();
    expect(api.quote).not.toHaveBeenCalled();
    expect(localStorage.getItem(ORDER_REQUEST_KEY)).toBe("{corrompido");
  });
  it("ignores quote completion from the previous address", async () => {
    const older = deferred<ReturnType<typeof quoteFor>>();
    const newer = deferred<ReturnType<typeof quoteFor>>();
    api.quote.mockImplementationOnce(() => older.promise).mockImplementationOnce(() => newer.promise);
    store([line]); mount(ready);
    await waitFor(() => expect(api.quote).toHaveBeenCalledTimes(1));
    fireEvent.change(screen.getByRole("textbox", { name: "CEP" }), { target: { value: "80000000" } });
    await waitFor(() => expect(api.quote).toHaveBeenCalledTimes(2));
    await act(async () => { older.resolve(quoteFor({ data: { items: [line] } }, "Cotação antiga")); });
    expect(screen.queryByText(/Cotação antiga/)).toBeNull();
    expect((screen.getByRole("button", { name: "Conferindo valores…" }) as HTMLButtonElement).disabled).toBe(true);
    await act(async () => { newer.resolve(quoteFor({ data: { items: [line] } }, "Cotação atual")); });
    expect(await screen.findByText(/Cotação atual/)).toBeTruthy();
  });
  it("discards an old coupon result after input changes", async () => {
    const coupon = deferred<{ code: string; discountType: "percent"; discountValue: number }>();
    api.coupon.mockReturnValue(coupon.promise);
    store([line]); mount(ready);
    await waitFor(() => expect(api.quote).toHaveBeenCalledTimes(1));
    fireEvent.change(screen.getByRole("textbox", { name: "Cupom" }), { target: { value: "ANTIGO" } });
    fireEvent.click(screen.getByRole("button", { name: "Aplicar" }));
    fireEvent.change(screen.getByRole("textbox", { name: "Cupom" }), { target: { value: "NOVO" } });
    await act(async () => { coupon.resolve({ code: "ANTIGO", discountType: "percent", discountValue: 10 }); });
    expect(api.toastSuccess).not.toHaveBeenCalled();
    expect(api.quote).toHaveBeenCalledTimes(1);
  });
  it("rejects a partial quote response despite the local cart being valid", async () => {
    api.quote.mockImplementation(async (input: MockQuoteInput) => ({ ...quoteFor(input), items: [] }));
    store([line]); mount(ready);
    expect((await screen.findByRole("alert")).textContent).toContain("A cotação não corresponde ao carrinho completo.");
    expect(button().disabled).toBe(true);
    expect(api.order).not.toHaveBeenCalled();
  });
});

describe("request identity and confirmed order recovery (synthetic only)", () => {
  it("validates legacy and confirmed metadata without storing customer details", async () => {
    const digest = await hashCart([line]);
    const saved = { id: requestId, createdAt: Date.now(), cartDigest: digest, submittedLineIds: [line.id], confirmed: true };
    expect(decodeOrderRequest(JSON.stringify({ id: requestId, createdAt: Date.now() })).status).toBe("ready");
    expect(decodeOrderRequest(JSON.stringify({ id: requestId, createdAt: Date.now(), confirmed: true })).status).toBe("unavailable");
    expect(decodeOrderRequest(JSON.stringify(saved))).toEqual({ status: "ready", record: saved });
    expect(selectOrderRequest(saved, [line], digest, () => crypto.randomUUID())).toBeNull();
    expect(selectOrderRequest(saved, [newLine], await hashCart([newLine]), () => "novo-id")?.id).toBe("novo-id");
  });
  it("preserves an overlapping unconfirmed id even when local cart changes", async () => {
    const attempt: OrderRequestAttempt = { id: requestId, createdAt: Date.now(), cartDigest: await hashCart([line]), submittedLineIds: [line.id], confirmed: false };
    expect(selectOrderRequest(attempt, [line, newLine], await hashCart([line, newLine]), () => "novo-id")).toEqual(attempt);
  });
  it("confirmed previous cart blocks quote on reload while disjoint lines permit a new explicit request", async () => {
    const marker = { id: requestId, createdAt: Date.now(), cartDigest: await hashCart([line]), submittedLineIds: [line.id], confirmed: true };
    localStorage.setItem(ORDER_REQUEST_KEY, JSON.stringify(marker)); store([line, newLine]); mount(ready);
    expect(screen.getByRole("heading", { name: "Encomenda anterior confirmada" })).toBeTruthy();
    expect(api.quote).not.toHaveBeenCalled();
    cleanup(); store([newLine]); mount(ready);
    await completeForm();
    expect(api.order).not.toHaveBeenCalled();
    api.order.mockResolvedValue(fakeOrder);
    fireEvent.submit(button().closest("form")!);
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(1));
    expect(api.order.mock.calls[0]?.[0].data.requestId).not.toBe(requestId);
  });
  it("guards synchronous double submit and preserves successful legacy completion", async () => {
    const response = deferred<typeof fakeOrder>();
    api.order.mockReturnValue(response.promise);
    store([line]); mount(ready, "legacy");
    const form = await completeForm();
    fireEvent.submit(form); fireEvent.submit(form);
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(1));
    await act(async () => { response.resolve(fakeOrder); });
    expect(await screen.findByRole("heading", { name: "Encomenda recebida com carinho" })).toBeTruthy();
    expect(api.order).toHaveBeenCalledTimes(1);
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe("[]");
    expect(localStorage.getItem(ORDER_REQUEST_KEY)).toBeNull();
  });
  it("does not submit stale consent changed while hashing", async () => {
    const hashing = deferred<ArrayBuffer>();
    vi.spyOn(webcrypto.subtle, "digest").mockReturnValueOnce(hashing.promise);
    store([line]); mount(ready);
    fireEvent.submit(await completeForm());
    fireEvent.click(screen.getByRole("checkbox"));
    await act(async () => { hashing.resolve(new ArrayBuffer(32)); });
    expect(api.order).not.toHaveBeenCalled();
    expect(api.toastError).toHaveBeenCalledWith("Os dados ou as escolhas mudaram. Confira a solicitação antes de enviar novamente.");
    expect(localStorage.getItem(ORDER_REQUEST_KEY)).toBeNull();
  });
  it("does not remove or overwrite a different tab's request marker", async () => {
    const response = deferred<typeof fakeOrder>();
    api.order.mockReturnValue(response.promise);
    store([line]); mount(ready);
    fireEvent.submit(await completeForm());
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(1));
    const another = { id: "87654321-4321-4321-8321-cba987654321", createdAt: Date.now(), cartDigest: await hashCart([newLine]), submittedLineIds: [newLine.id], confirmed: true };
    localStorage.setItem(ORDER_REQUEST_KEY, JSON.stringify(another));
    await act(async () => { response.resolve(fakeOrder); });
    expect(await screen.findByRole("heading", { name: "Encomenda recebida com carinho" })).toBeTruthy();
    expect(JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!)).toEqual(another);
  });
  it("refreshes changed local storage and aborts before marker or order", async () => {
    store([line]); mount(ready);
    const form = await completeForm();
    store([line, newLine]);
    fireEvent.submit(form);
    await waitFor(() => expect(api.toastError).toHaveBeenCalledWith("O carrinho salvo mudou ou está indisponível. Revise suas escolhas antes de enviar."));
    expect(api.order).not.toHaveBeenCalled();
    expect(localStorage.getItem(ORDER_REQUEST_KEY)).toBeNull();
    expect(JSON.parse(localStorage.getItem(CART_STORAGE_KEY)!)).toEqual([line, newLine]);
  });
  it("does not clear changed cart and persists only minimal confirmation", async () => {
    const response = deferred<typeof fakeOrder>();
    api.order.mockReturnValue(response.promise);
    store([line]); mount(ready);
    fireEvent.submit(await completeForm());
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(1));
    // Another tab changes the cart during the pending request. No lines are erased.
    store([line, newLine]);
    await act(async () => { response.resolve(fakeOrder); });
    expect(await screen.findByRole("heading", { name: "Encomenda recebida com carinho" })).toBeTruthy();
    expect((screen.getByRole("alert")).textContent).toContain("carrinho não foi limpo");
    expect(JSON.parse(localStorage.getItem(CART_STORAGE_KEY)!)).toEqual([line, newLine]);
    const record = JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!);
    expect(Object.keys(record).sort()).toEqual(["cartDigest", "confirmed", "createdAt", "id", "submittedLineIds"]);
    expect(record.confirmed).toBe(true);
    expect(record.submittedLineIds).toEqual([line.id]);
    expect(record.id).toBe(api.order.mock.calls[0]?.[0].data.requestId);
    expect(record.cartDigest).toBe(await hashCart([line]));
  });
  it("retains confirmation and key if cart clear throws; reload doesn't quote or submit", async () => {
    const response = deferred<typeof fakeOrder>();
    api.order.mockReturnValue(response.promise);
    store([line]); mount(ready);
    fireEvent.submit(await completeForm());
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(1));
    const write = Storage.prototype.setItem;
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(function(this: Storage, key, value) {
      if (key === CART_STORAGE_KEY) throw new Error("fixture unavailable");
      return write.call(this, key, value);
    });
    await act(async () => { response.resolve(fakeOrder); });
    expect(await screen.findByRole("heading", { name: "Encomenda recebida com carinho" })).toBeTruthy();
    expect((screen.getByRole("alert")).textContent).toContain("carrinho não foi limpo");
    const record = JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!);
    expect(record.confirmed).toBe(true);
    expect(localStorage.getItem(CART_STORAGE_KEY)).toBe(JSON.stringify([line]));
    cleanup(); api.quote.mockClear(); mount(ready);
    expect(screen.getByRole("heading", { name: "Encomenda anterior confirmada" })).toBeTruthy();
    expect(api.quote).not.toHaveBeenCalled();
    expect(api.order).toHaveBeenCalledTimes(1);
  });
  it("warns if both confirmation persistence and clear fail without discarding original request id", async () => {
    const response = deferred<typeof fakeOrder>();
    api.order.mockReturnValue(response.promise);
    store([line]); mount(ready);
    fireEvent.submit(await completeForm());
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(1));
    const write = Storage.prototype.setItem;
    vi.spyOn(Storage.prototype, "setItem").mockImplementation(function(this: Storage, key, value) {
      if (key === CART_STORAGE_KEY || (key === ORDER_REQUEST_KEY && JSON.parse(value).confirmed)) throw new Error("fixture unavailable");
      return write.call(this, key, value);
    });
    await act(async () => { response.resolve(fakeOrder); });
    expect(await screen.findByRole("heading", { name: "Encomenda recebida com carinho" })).toBeTruthy();
    expect((screen.getByRole("alert")).textContent).toContain("Não foi possível salvar a confirmação");
    const record = JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!);
    expect(record.id).toBe(api.order.mock.calls[0]?.[0].data.requestId);
    expect(record.confirmed).toBe(false);
  });
  it("does not rotate id on ORDER_REQUEST_CONFLICT", async () => {
    api.order.mockRejectedValue(new Error("ORDER_REQUEST_CONFLICT"));
    store([line]); mount(ready);
    fireEvent.submit(await completeForm());
    await waitFor(() => expect(api.toastError).toHaveBeenCalled());
    const record = JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!);
    expect(record.id).toBe(api.order.mock.calls[0]?.[0].data.requestId);
    expect(record.confirmed).toBe(false);
    expect(api.order).toHaveBeenCalledTimes(1);
  });
});

describe("F3.1 checkout price-change recovery", () => {
  const subtotal = () => screen.getByText("Subtotal de referência").parentElement?.textContent ?? "";
  const currentQuoteInput = () => api.quote.mock.calls.at(-1)![0] as MockQuoteInput;

  it.each([
    "PRICE_CHANGED",
    "O orçamento expirou. Atualize o carrinho e tente novamente.",
    "O preço, o cupom ou o frete mudou. Atualize o orçamento antes de pagar.",
  ])("invalidates the quote, refreshes the prices and waits for explicit retry (%s)", async (message) => {
    store([line]); mount(ready);
    const form = await completeForm();
    expect(subtotal()).toMatch(/60,00/);
    const refreshed = deferred<ReturnType<typeof quoteFor>>();
    api.quote.mockReturnValueOnce(refreshed.promise);
    api.order.mockRejectedValueOnce(new Error(message));
    const originalCalls = api.quote.mock.calls.length;
    fireEvent.submit(form);
    await waitFor(() => expect(api.quote).toHaveBeenCalledTimes(originalCalls + 1));
    expect(subtotal()).toContain("A conferir");
    expect(screen.queryByText(/60,00/)).toBeNull();
    expect((screen.getByRole("button", { name: /Registrando encomenda/ }) as HTMLButtonElement).disabled).toBe(true);
    const original = JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!);
    await act(async () => { refreshed.resolve(quoteFor(currentQuoteInput(), "Produto sintético", 35)); });
    await waitFor(() => expect(button().disabled).toBe(false));
    expect(subtotal()).toMatch(/70,00/);
    expect(screen.getByText(/Revise este resumo atualizado/)).toBeTruthy();
    expect(api.order).toHaveBeenCalledTimes(1);
    expect(JSON.parse(localStorage.getItem(ORDER_REQUEST_KEY)!)).toEqual(original);
    api.order.mockResolvedValueOnce({ ...fakeOrder, total: 80 });
    fireEvent.submit(form);
    await waitFor(() => expect(api.order).toHaveBeenCalledTimes(2));
    expect(api.order.mock.calls[1]?.[0].data.requestId).toBe(original.id);
    expect(api.order.mock.calls[1]?.[0].data.quoteToken).toBe("fixture-quote-35");
    expect(await screen.findByRole("heading", { name: "Encomenda recebida com carinho" })).toBeTruthy();
  });

  it("keeps the checkout blocked after a failed refresh until a fresh quote returns", async () => {
    store([line]); mount(ready);
    const form = await completeForm();
    api.quote.mockRejectedValueOnce(new Error("Catálogo indisponível"));
    api.order.mockRejectedValueOnce(new Error("PRICE_CHANGED"));
    fireEvent.submit(form);
    expect(await screen.findByRole("alert")).toBeTruthy();
    expect(subtotal()).toContain("A conferir");
    expect(button().disabled).toBe(true);
    fireEvent.submit(form);
    expect(api.order).toHaveBeenCalledTimes(1);
    const original = localStorage.getItem(ORDER_REQUEST_KEY);
    api.quote.mockImplementationOnce(async (input: MockQuoteInput) => quoteFor(input, "Produto sintético", 35));
    fireEvent.click(screen.getByRole("button", { name: "Atualizar valores" }));
    await waitFor(() => expect(button().disabled).toBe(false));
    expect(subtotal()).toMatch(/70,00/);
    expect(localStorage.getItem(ORDER_REQUEST_KEY)).toBe(original);
    expect(api.order).toHaveBeenCalledTimes(1);
  });

  it("requires another shipping choice after rejection and does not submit automatically", async () => {
    store([line]); mount(ready);
    api.order.mockRejectedValueOnce(new Error("SHIPPING_CHANGED"));
    fireEvent.submit(await completeForm());
    await waitFor(() => expect(api.toastError).toHaveBeenCalledWith("A cotação de frete mudou. Selecione novamente a opção de entrega."));
    const shipping = await screen.findByRole("radio", { name: /Entrega QA/ }) as HTMLInputElement;
    expect(shipping.checked).toBe(false);
    expect(button().disabled).toBe(true);
    expect(api.order).toHaveBeenCalledTimes(1);
    fireEvent.click(shipping);
    await waitFor(() => expect(button().disabled).toBe(false));
    expect(api.order).toHaveBeenCalledTimes(1);
  });
});
