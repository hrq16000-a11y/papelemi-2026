import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, render, screen } from "@testing-library/react";
import type { ComponentType, ReactNode } from "react";
import type { Category } from "@/data/catalog";

const state = vi.hoisted(() => ({ catalog: vi.fn() }));
vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: object) => ({ ...options, useSearch: () => ({}) }),
  Link: ({ children }: { children: ReactNode }) => <a href="#">{children}</a>,
  useNavigate: () => vi.fn(),
}));
vi.mock("@/lib/catalog-store", () => ({ useCatalog: state.catalog }));
vi.mock("@/components/store/ProductCard", () => ({ ProductGrid: () => null }));

import { Route } from "@/routes/loja";
const Shop = (Route as unknown as { component: ComponentType }).component;
const category: Category = {
  slug: "colecao-qa",
  name: "Coleção confirmada do motor",
  description: "Fixture sintética.",
  image: "/images/fixture.webp",
};

describe("shop category filter follows the provided catalog", () => {
  beforeEach(() => { state.catalog.mockReset(); });
  afterEach(cleanup);

  it("does not invent category filters when the catalog provides an empty category list", () => {
    state.catalog.mockReturnValue({ publishedProducts: [], categories: [] });
    render(<Shop />);
    expect(screen.getByRole("heading", { name: "Todos os produtos" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Todos", exact: true })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Cadernetas" })).toBeNull();
    expect(screen.queryByRole("link", { name: "Planners & blocos" })).toBeNull();
    expect(screen.getByText(/Nenhum produto encontrado/)).toBeTruthy();
  });

  it("preserves real category names and navigation when a category is provided", () => {
    state.catalog.mockReturnValue({ publishedProducts: [], categories: [category] });
    render(<Shop />);
    expect(screen.getByRole("link", { name: "Coleção confirmada do motor" })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Cadernetas" })).toBeNull();
  });
});
