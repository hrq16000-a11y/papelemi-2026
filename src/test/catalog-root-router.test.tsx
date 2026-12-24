import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { createMemoryHistory, createRootRoute, createRoute, createRouter, Outlet, RouterProvider, useRouterState } from "@tanstack/react-router";
import { hydrateRoot } from "react-dom/client";
import { renderToString } from "react-dom/server";
import { useState } from "react";
import type { Product } from "@/data/catalog";
import { useCatalog } from "@/lib/catalog-store";
import { isPublicCatalogPath } from "@/lib/catalog-root-snapshot";
import { RootCatalogProvider, rootCatalogLoaderOptions } from "@/lib/catalog-root-router";
import { getCatalog } from "@/lib/shop.functions";

vi.mock("@/lib/shop.functions", () => ({ getCatalog: vi.fn() }));
const product: Product = {
  slug: "produto-qa", name: "Produto QA", category: "colecao-qa", description: "Sintético",
  price: 20, images: [], colors: [], sizes: [], finishes: [], productionDays: "5 dias",
  published: true, personalizable: false, personalization: [],
};
const data = (name = product.name) => ({
  products: [{ ...product, name, privateField: "NOT_PUBLIC" }],
  categories: [{ slug: product.category, name: "Coleção QA", description: "Sintético", image: "" }],
});
function Probe() {
  const catalog = useCatalog();
  const [note, setNote] = useState("");
  return <div>
    <p data-testid="strategy">{catalog.strategy}</p>
    <p data-testid="catalog-status">{catalog.status}</p>
    <p data-testid="name">{catalog.getProduct(product.slug)?.name ?? "Sem produto"}</p>
    <input aria-label="Rascunho QA" value={note} onChange={(e) => setNote(e.target.value)} />
    <button type="button" onClick={catalog.retry}>Repetir QA</button>
  </div>;
}
function makeRouter(flag: unknown, load: () => Promise<unknown>, initial = "/") {
  const root = createRootRoute({
    ...rootCatalogLoaderOptions(flag, load),
    component: Root,
  });
  function Root() {
    const pathname = useRouterState({ select: (state) => flag === "true"
      ? state.resolvedLocation?.pathname ?? state.location.pathname : state.location.pathname });
    const snapshot = root.useLoaderData();
    if (pathname.startsWith("/admin") || (flag === "true" && !isPublicCatalogPath(pathname))) return <Outlet />;
    return <RootCatalogProvider pathname={pathname} data={snapshot} flag={flag} load={load}><Probe /><Outlet /></RootCatalogProvider>;
  }
  const routeTree = root.addChildren([
    createRoute({ getParentRoute: () => root, path: "/", component: () => <p>Início QA</p> }),
    createRoute({ getParentRoute: () => root, path: "/loja", component: () => <p>Loja QA</p> }),
    createRoute({ getParentRoute: () => root, path: "/kits", component: () => <p>Kits QA</p> }),
    createRoute({ getParentRoute: () => root, path: "/admin", component: () => <p>Admin QA</p> }),
    createRoute({ getParentRoute: () => root, path: "/termos-de-uso", component: () => <p>Termos QA</p> }),
    createRoute({ getParentRoute: () => root, path: "/$", component: () => <p>Outro QA</p> }),
  ]);
  return createRouter({ routeTree, history: createMemoryHistory({ initialEntries: [initial] }), defaultPreloadStaleTime: 0 });
}
afterEach(() => { cleanup(); vi.clearAllMocks(); });
const name = () => screen.getByTestId("name").textContent;
const status = () => screen.getByTestId("catalog-status").textContent;
describe("root catalog router wiring (memory routes, injected data)", () => {
  it("keeps legacy default and its only mount fetch, without root request", async () => {
    const load = vi.fn(async () => data("Não deve consultar"));
    vi.mocked(getCatalog).mockResolvedValue(data("Legado QA"));
    const router = makeRouter(undefined, load);
    await router.load();
    render(<RouterProvider router={router} />);
    await waitFor(() => expect(name()).toBe("Legado QA"));
    expect(screen.getByTestId("strategy").textContent).toBe("legacy");
    expect(load).not.toHaveBeenCalled();
    expect(getCatalog).toHaveBeenCalledTimes(1);
  });
  it("renders a loaded route to HTML then hydrates its resolved memory-router state, with no second request", async () => {
    const load = vi.fn(async () => data());
    const router = makeRouter("true", load);
    await router.load();
    const node = <RouterProvider router={router} />;
    const container = document.createElement("div");
    container.innerHTML = renderToString(node);
    document.body.appendChild(container);
    const onRecoverableError = vi.fn();
    let hydrated: ReturnType<typeof hydrateRoot> | undefined;
    try {
      expect(container.textContent).toContain(product.name);
      expect(JSON.stringify(router.state.matches.map(m => m.loaderData))).not.toContain("NOT_PUBLIC");
      await act(async () => { hydrated = hydrateRoot(container, node, { onRecoverableError }); });
      expect(container.querySelector('[data-testid="catalog-status"]')?.textContent).toBe("ready");
      expect(load).toHaveBeenCalledTimes(1);
      expect(getCatalog).not.toHaveBeenCalled();
      expect(onRecoverableError).not.toHaveBeenCalled();
    } finally {
      if (hydrated) await act(async () => { hydrated?.unmount(); });
      container.remove();
    }
  });
  it("does not fetch for initial admin/unknown or speculative preload and reloads the public path once on navigation", async () => {
    const load = vi.fn(async () => data());
    const router = makeRouter("true", load, "/admin");
    await router.load();
    render(<RouterProvider router={router} />);
    expect(await screen.findByText("Admin QA")).toBeTruthy();
    expect(load).not.toHaveBeenCalled();
    await act(async () => { await router.preloadRoute({ to: "/loja" }); });
    expect(load).not.toHaveBeenCalled();
    await act(async () => { await router.navigate({ to: "/loja" }); });
    expect(name()).toBe(product.name);
    expect(load).toHaveBeenCalledTimes(1);
    await act(async () => { await router.navigate({ to: "/admin" }); });
    expect(await screen.findByText("Admin QA")).toBeTruthy();
    expect(load).toHaveBeenCalledTimes(1);
    await act(async () => { await router.navigate({ to: "/$" , params: { _splat: "unknown" } }); });
    expect(await screen.findByText("Outro QA")).toBeTruthy();
    expect(load).toHaveBeenCalledTimes(1);
  });
  it("adopts navigation and projected retry results with stable child state, never legacy fallback", async () => {
    const load = vi.fn(async () => data("QA A"));
    const router = makeRouter("true", load);
    await router.load();
    render(<RouterProvider router={router} />);
    expect(name()).toBe("QA A");
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "Preservado" } });
    load.mockRejectedValueOnce(new Error("PRIVATE"));
    await act(async () => { await router.navigate({ to: "/termos-de-uso" }); });
    expect(await screen.findByText("Termos QA")).toBeTruthy();
    expect(status()).toBe("error");
    expect(name()).toBe("Sem produto");
    expect((screen.getByRole("textbox") as HTMLInputElement).value).toBe("Preservado");
    load.mockResolvedValueOnce(data("QA retry"));
    fireEvent.click(screen.getByRole("button", { name: "Repetir QA" }));
    await waitFor(() => expect(name()).toBe("QA retry"));
    load.mockResolvedValueOnce(data("QA B"));
    await act(async () => { await router.navigate({ to: "/kits" }); });
    expect(name()).toBe("QA B");
    expect(load).toHaveBeenCalledTimes(4);
    expect(getCatalog).not.toHaveBeenCalled();
  });
  it("rejects invalid retry price via the same projection", async () => {
    const load = vi.fn<() => Promise<unknown>>().mockResolvedValueOnce(data()).mockResolvedValueOnce({ ...data(), products: [{ ...product, price: -1 }] });
    const router = makeRouter("true", load);
    await router.load();
    render(<RouterProvider router={router} />);
    fireEvent.click(screen.getByRole("button", { name: "Repetir QA" }));
    await waitFor(() => expect(status()).toBe("error"));
    expect(name()).toBe("Sem produto");
    expect(load).toHaveBeenCalledTimes(2);
  });
  it("shares the pending global snapshot across racing eligible routes without committing the superseded route", async () => {
    let resolvePending!: (value: ReturnType<typeof data>) => void;
    const pending = new Promise<ReturnType<typeof data>>((resolve) => { resolvePending = resolve; });
    const load = vi.fn<() => Promise<unknown>>().mockResolvedValueOnce(data("QA A")).mockReturnValueOnce(pending).mockResolvedValueOnce(data("QA fresh"));
    const router = makeRouter("true", load);
    await router.load();
    render(<RouterProvider router={router} />);
    let older: Promise<unknown> | undefined;
    let newer: Promise<unknown> | undefined;
    await act(async () => { older = router.navigate({ to: "/loja" }); });
    await waitFor(() => expect(load).toHaveBeenCalledTimes(2));
    await act(async () => { newer = router.navigate({ to: "/kits" }); });
    // No pending route may display the prior ready result as its own.
    expect(screen.queryByText("Loja QA")).toBeNull();
    expect(screen.queryByText("Kits QA")).toBeNull();
    expect(router.state.resolvedLocation?.pathname).toBe("/");
    expect(load).toHaveBeenCalledTimes(2);
    await act(async () => { resolvePending(data("QA shared")); await Promise.all([older, newer]); });
    expect(await screen.findByText("Kits QA")).toBeTruthy();
    expect(screen.queryByText("Loja QA")).toBeNull();
    expect(router.state.resolvedLocation?.pathname).toBe("/kits");
    expect(name()).toBe("QA shared");
    expect(load).toHaveBeenCalledTimes(2);
    await act(async () => { await router.navigate({ to: "/termos-de-uso" }); });
    expect(name()).toBe("QA fresh");
    expect(load).toHaveBeenCalledTimes(3);
  });
  it("supersedes a pending public route with admin without a new catalog request or catalog UI in admin", async () => {
    let resolvePending!: (value: ReturnType<typeof data>) => void;
    const pending = new Promise<ReturnType<typeof data>>((resolve) => { resolvePending = resolve; });
    const load = vi.fn<() => Promise<unknown>>().mockResolvedValueOnce(data()).mockReturnValueOnce(pending);
    const router = makeRouter("true", load);
    await router.load();
    render(<RouterProvider router={router} />);
    let older: Promise<unknown> | undefined;
    let admin: Promise<unknown> | undefined;
    await act(async () => { older = router.navigate({ to: "/loja" }); });
    await waitFor(() => expect(load).toHaveBeenCalledTimes(2));
    await act(async () => { admin = router.navigate({ to: "/admin" }); });
    expect(screen.queryByText("Loja QA")).toBeNull();
    await act(async () => { resolvePending(data("QA canceled")); await Promise.all([older, admin]); });
    expect(await screen.findByText("Admin QA")).toBeTruthy();
    expect(screen.queryByTestId("name")).toBeNull();
    expect(router.state.resolvedLocation?.pathname).toBe("/admin");
    expect(load).toHaveBeenCalledTimes(2);
  });
});
