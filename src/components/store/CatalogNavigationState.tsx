import type { useCatalog } from "@/lib/catalog-store";

type Catalog = Pick<ReturnType<typeof useCatalog>, "strategy" | "status" | "categories" | "retry">;

/** Compact status for catalog-dependent navigation; fixed links remain usable. */
export function CatalogNavigationState({ catalog }: { catalog: Catalog }) {
  if (catalog.strategy !== "engine" || (catalog.status === "ready" && catalog.categories.length > 0)) return null;
  if (catalog.status === "loading") return <span role="status">Carregando coleções…</span>;
  if (catalog.status === "error") return <span role="status">Coleções indisponíveis. <button type="button" onClick={catalog.retry} className="underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2">Tentar novamente</button></span>;
  return <span role="status">Ainda não há coleções disponíveis.</span>;
}
