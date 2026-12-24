import type { Category, Product } from "@/data/catalog";

export type EngineCatalogData = {
  products: Product[];
  categories: Category[];
};

type EmptyCatalogData = { products: []; categories: [] };
type EmptyCatalogStatus = "loading" | "empty" | "error";

export type CatalogSnapshot =
  | ({ status: EmptyCatalogStatus; revision: number } & EmptyCatalogData)
  | ({ status: "ready"; revision: number } & EngineCatalogData);

export type CatalogLoadResult =
  | { kind: "success"; data: EngineCatalogData | null | undefined }
  | { kind: "error" };

function emptySnapshot(status: EmptyCatalogStatus, revision: number): CatalogSnapshot {
  return { status, revision, products: [], categories: [] };
}

/**
 * Starts a fresh authoritative request. Loading never carries old/demo items.
 * The revision allows the future provider to discard out-of-order completions.
 */
export function startCatalogLoad(previous?: CatalogSnapshot): CatalogSnapshot {
  return emptySnapshot("loading", (previous?.revision ?? 0) + 1);
}

/**
 * A successful, empty engine result differs from an unavailable response.
 * Only a current loading revision may settle; an older or duplicate completion
 * cannot replace the current state. Errors expose no upstream details.
 *
 * This contract is pure and currently not connected to the public provider.
 */
export function finishCatalogLoad(
  current: CatalogSnapshot,
  revision: number,
  result: CatalogLoadResult,
): CatalogSnapshot {
  if (current.status !== "loading" || current.revision !== revision) return current;
  if (result.kind === "error" || !result.data) return emptySnapshot("error", revision);
  const { products, categories } = result.data;
  if (!Array.isArray(products) || !Array.isArray(categories)) {
    return emptySnapshot("error", revision);
  }
  if (products.length === 0 && categories.length === 0) {
    return emptySnapshot("empty", revision);
  }
  return {
    status: "ready",
    revision,
    products: [...products],
    categories: [...categories],
  };
}
