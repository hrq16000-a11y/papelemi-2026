/** UI-only readiness for existing catalog records; never authorizes persistence. */
export type CatalogEditorState = "ready" | "loading" | "unavailable" | "error";

export function catalogEditorState(input: {
  editing: boolean;
  loading: boolean;
  error: boolean;
  hasRecord: boolean;
  hydrated: boolean;
  related?: "loading" | "ready" | "error";
}): CatalogEditorState {
  if (input.editing) {
    if (input.error) return "error";
    if (input.loading) return "loading";
    if (!input.hasRecord) return "unavailable";
    if (input.related === "error") return "error";
    if (!input.hydrated || input.related === "loading") return "loading";
  }
  return input.hydrated ? "ready" : "loading";
}

export function normalizeCatalogSearch(value: string): string {
  return value.normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim().toLowerCase();
}

export function isKitQuantity(value: number): boolean {
  return Number.isSafeInteger(value) && value >= 1;
}

/** Keep a single row per product, preserving the existing kit composition contract. */
export function appendKitProduct<T extends { product_id: string; quantity: number }>(
  items: T[], item: T,
): T[] {
  return items.some((row) => row.product_id === item.product_id) ? items : [...items, item];
}
