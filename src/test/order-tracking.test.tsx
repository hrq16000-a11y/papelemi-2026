import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, render, screen } from "@testing-library/react";
import type { ComponentType, ReactNode } from "react";

const api = vi.hoisted(() => ({ getOrderStatus: vi.fn(), id: "11111111-1111-4111-8111-111111111111" }));
vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: unknown) => ({ ...(options as object), useParams: () => ({ id: api.id }) }),
  Link: ({ children, to }: { children: ReactNode; to: string }) => <a href={to}>{children}</a>,
}));
vi.mock("@/lib/shop.functions", () => ({ getOrderStatus: api.getOrderStatus }));
import { Route } from "@/routes/pedido.$id";
const route = Route as unknown as { component: ComponentType; head: () => { meta: Array<{ name?: string; content?: string }> } };
const TrackingPage = route.component;
const A = "11111111-1111-4111-8111-111111111111";
const B = "22222222-2222-4222-8222-222222222222";
type Status = { status: string; total: number };
const deferred = () => {
  let resolve!: (value: Status) => void;
  let reject!: (reason: unknown) => void;
  const promise = new Promise<Status>((yes, no) => { resolve = yes; reject = no; });
  return { promise, resolve, reject };
};
const flush = async () => { await act(async () => {}); };
const advance = async (ms = 5000) => { await act(async () => { await vi.advanceTimersByTimeAsync(ms); }); };
beforeEach(() => { vi.useFakeTimers(); api.id = A; api.getOrderStatus.mockReset(); });
afterEach(() => { cleanup(); vi.clearAllTimers(); vi.useRealTimers(); });
const mount = () => render(<TrackingPage />);
const switchTo = (view: ReturnType<typeof mount>, id: string) => { api.id = id; view.rerender(<TrackingPage />); };

describe("order tracking page: ID-scoped UI and polling", () => {
  it("retains private tracking noindex and existing contact/store links", async () => {
    expect(route.head().meta).toContainEqual({ name: "robots", content: "noindex" });
    api.getOrderStatus.mockRejectedValue(new Error("synthetic"));
    mount();
    await flush();
    expect(screen.getByRole("heading", { name: "Pedido não encontrado" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Falar com a PapeLemi" }).getAttribute("href")).toBe("/contato");
  });
  it("clears the previous result synchronously when changing tracking ID", async () => {
    const b = deferred();
    api.getOrderStatus.mockResolvedValueOnce({ status: "paid", total: 10 }).mockReturnValueOnce(b.promise);
    const view = mount();
    await flush();
    expect(screen.getByRole("heading", { name: "Pagamento confirmado" })).toBeTruthy();
    expect(screen.getByText("11111111")).toBeTruthy();
    switchTo(view, B);
    expect(screen.queryByRole("heading", { name: "Pagamento confirmado" })).toBeNull();
    expect(screen.queryByText("11111111")).toBeNull();
    expect(screen.queryByText("22222222")).toBeNull();
    await act(async () => { b.resolve({ status: "received", total: 30 }); });
    expect(screen.getByRole("heading", { name: "Encomenda recebida" })).toBeTruthy();
    expect(screen.getByText("22222222")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Voltar à loja" }).getAttribute("href")).toBe("/loja");
  });
  it("ignores a delayed previous success and prevents a fresh poll after leaving that ID", async () => {
    const old = deferred();
    api.getOrderStatus.mockReturnValueOnce(old.promise).mockResolvedValueOnce({ status: "paid", total: 40 });
    const view = mount();
    switchTo(view, B);
    await flush();
    await act(async () => { old.resolve({ status: "pending", total: 999 }); });
    expect(screen.getByRole("heading", { name: "Pagamento confirmado" })).toBeTruthy();
    expect(screen.getByText("22222222")).toBeTruthy();
    expect(screen.queryByText("11111111")).toBeNull();
    await advance(20000);
    expect(api.getOrderStatus.mock.calls).toEqual([[{ data: { orderId: A } }], [{ data: { orderId: B } }]]);
  });
  it("ignores an old error arriving after the current ID has succeeded", async () => {
    const old = deferred();
    api.getOrderStatus.mockReturnValueOnce(old.promise).mockResolvedValueOnce({ status: "received", total: 12 });
    const view = mount();
    switchTo(view, B);
    await flush();
    await act(async () => { old.reject(new Error("old synthetic")); });
    expect(screen.getByRole("heading", { name: "Encomenda recebida" })).toBeTruthy();
    expect(screen.queryByRole("heading", { name: "Pedido não encontrado" })).toBeNull();
  });
  it("clears the previous error on a new tracking ID and allows a fresh result", async () => {
    const b = deferred();
    api.getOrderStatus.mockRejectedValueOnce(new Error("synthetic")).mockReturnValueOnce(b.promise);
    const view = mount();
    await flush();
    expect(screen.getByRole("heading", { name: "Pedido não encontrado" })).toBeTruthy();
    switchTo(view, B);
    expect(screen.queryByRole("heading", { name: "Pedido não encontrado" })).toBeNull();
    await act(async () => { b.resolve({ status: "paid", total: 25 }); });
    expect(screen.getByRole("heading", { name: "Pagamento confirmado" })).toBeTruthy();
  });
  it("cancels a scheduled previous poll, then continues only the current ID until terminal", async () => {
    api.getOrderStatus.mockResolvedValueOnce({ status: "pending", total: 10 }).mockResolvedValueOnce({ status: "pending", total: 20 }).mockResolvedValueOnce({ status: "paid", total: 20 });
    const view = mount();
    await flush();
    expect(screen.getByRole("heading", { name: "Aguardando confirmação" })).toBeTruthy();
    await advance(1000);
    switchTo(view, B);
    await flush();
    await advance(4000);
    expect(api.getOrderStatus).toHaveBeenCalledTimes(2);
    await advance(1000);
    expect(api.getOrderStatus).toHaveBeenCalledTimes(3);
    expect(api.getOrderStatus).toHaveBeenLastCalledWith({ data: { orderId: B } });
    expect(screen.getByRole("heading", { name: "Pagamento confirmado" })).toBeTruthy();
    await advance(30000);
    expect(api.getOrderStatus).toHaveBeenCalledTimes(3);
  });
  it("does not create a timer when an outstanding request completes after unmount", async () => {
    const old = deferred();
    api.getOrderStatus.mockReturnValueOnce(old.promise);
    const view = mount();
    view.unmount();
    await act(async () => { old.resolve({ status: "pending", total: 10 }); });
    await advance(30000);
    expect(api.getOrderStatus).toHaveBeenCalledTimes(1);
  });
  it("retains the original cap of 24 checks and stops if the first poll fails", async () => {
    api.getOrderStatus.mockResolvedValue({ status: "pending", total: 10 });
    const view = mount();
    await flush();
    for (let i = 0; i < 24; i++) await advance();
    expect(api.getOrderStatus).toHaveBeenCalledTimes(24);
    view.unmount();
    api.getOrderStatus.mockReset();
    api.getOrderStatus.mockResolvedValueOnce({ status: "pending", total: 10 }).mockRejectedValueOnce(new Error("synthetic"));
    mount();
    await flush();
    await advance();
    expect(screen.getByRole("heading", { name: "Pedido não encontrado" })).toBeTruthy();
    await advance(30000);
    expect(api.getOrderStatus).toHaveBeenCalledTimes(2);
  });
});
