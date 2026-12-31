import { afterEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import type { ComponentType, ReactNode } from "react";
import type { Product } from "@/data/catalog";
import { CatalogProvider } from "@/lib/catalog-store";
import type { CatalogSnapshot } from "@/lib/catalog-state";

vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: Record<string, unknown>) => ({
    ...options,
    useSearch: () => ({}),
  }),
  useNavigate: () => vi.fn(),
  Link: ({ children }: { children: ReactNode }) => <a href="/loja">{children}</a>,
}));
vi.mock("@/lib/shop.functions", () => ({ getCatalog: vi.fn() }));
vi.mock("@/lib/cart", () => ({ useCart: () => ({ add: vi.fn() }) }));
vi.mock("@/components/store/PhraseGenerator", () => ({
  aiField: () => ({ label: "Dedicatória" }),
  PhraseGenerator: () => <div data-testid="phrase-generator" />,
}));
vi.mock("@/components/store/ProductCard", () => ({
  ProductGrid: ({ items }: { items: Product[] }) => (
    <div data-testid="grid">{items.map((p) => <p key={p.slug}>{p.name}</p>)}</div>
  ),
}));

import { Route as Home } from "@/routes/index";
import { Route as Shop } from "@/routes/loja";
import { Route as Kits } from "@/routes/kits";
import { Route as Presents } from "@/routes/presentes";
import { Route as Personalized } from "@/routes/personalizados";

const routes = [Home, Shop, Kits, Presents, Personalized].map(
  (route) => (route as unknown as { component: ComponentType }).component,
);
const product: Product = {
  slug: "kit-qa", name: "Kit sintético QA", category: "kits",
  description: "Fixture", images: [], price: 29, colors: [], sizes: [], finishes: [],
  productionDays: "10 dias", published: true, bestSeller: true, personalizable: true,
  personalization: [{ type: "text", label: "Dedicatória", key: "frase", ai: true, maxLength: 140 }],
};
const data = {
  products: [product],
  categories: [{ slug: "kits", name: "Kits QA", description: "Fixture", image: "/qa.webp" }],
};
const ready: CatalogSnapshot = { status: "ready", revision: 1, ...data };
const empty: CatalogSnapshot = { status: "empty", revision: 1, products: [], categories: [] };
const error: CatalogSnapshot = { status: "error", revision: 1, products: [], categories: [] };
const loading: CatalogSnapshot = { status: "loading", revision: 1, products: [], categories: [] };
const never = () => new Promise<never>(() => {});
afterEach(cleanup);

describe.each(routes)("opt-in storefront route %#", (Page) => {
  it("retains editorial heading during loading, without cards or fake empty state", () => {
    render(<CatalogProvider strategy="engine" initialSnapshot={loading} loadCatalog={never}><Page /></CatalogProvider>);
    expect(screen.getByRole("heading", { level: 1 })).toBeTruthy();
    expect(screen.getAllByText("Carregando catálogo…").length).toBeGreaterThan(0);
    expect(screen.queryByTestId("grid")).toBeNull();
    expect(screen.queryByTestId("phrase-generator")).toBeNull();
    expect(screen.queryByText(/0 produtos/)).toBeNull();
  });

  it("distinguishes a genuinely empty response from error", () => {
    render(<CatalogProvider strategy="engine" initialSnapshot={empty} loadCatalog={never}><Page /></CatalogProvider>);
    expect(screen.getAllByText(/Ainda não há/).length).toBeGreaterThan(0);
    expect(screen.queryByText("Catálogo temporariamente indisponível.")).toBeNull();
    expect(screen.queryByTestId("grid")).toBeNull();
    expect(screen.queryByTestId("phrase-generator")).toBeNull();
  });

  it("shows an actionable error and retries to authoritative products", async () => {
    const loader = vi.fn(async () => data);
    render(<CatalogProvider strategy="engine" initialSnapshot={error} loadCatalog={loader}><Page /></CatalogProvider>);
    expect(screen.getAllByText("Catálogo temporariamente indisponível.").length).toBeGreaterThan(0);
    expect(screen.queryByTestId("grid")).toBeNull();
    fireEvent.click(screen.getAllByRole("button", { name: "Tentar novamente" })[0]!);
    await waitFor(() => expect(screen.getAllByText(product.name).length).toBeGreaterThan(0));
    expect(loader).toHaveBeenCalledTimes(1);
  });

  it("renders engine snapshot without a refetch", () => {
    const loader = vi.fn(never);
    render(<CatalogProvider strategy="engine" initialSnapshot={ready} loadCatalog={loader}><Page /></CatalogProvider>);
    expect(screen.getAllByText(product.name).length).toBeGreaterThan(0);
    expect(loader).not.toHaveBeenCalled();
  });

  it("does not replace the legacy storefront while the fallback is visible", () => {
    render(<CatalogProvider loadCatalog={never}><Page /></CatalogProvider>);
    expect(screen.getByRole("heading", { level: 1 })).toBeTruthy();
    expect(screen.queryByText("Carregando catálogo…")).toBeNull();
    expect(screen.queryByText("Catálogo temporariamente indisponível.")).toBeNull();
  });
});
