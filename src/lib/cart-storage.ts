import { z } from "zod";

export const CART_STORAGE_KEY = "papelemi-cart";
// Existing checkout and persisted-cart limit (not a stock or availability claim).
export const MAX_CART_LINE_QTY = 999;

export const cartItemSchema = z.object({
  id: z.string().trim().min(1).max(80),
  slug: z.string().trim().min(1).max(80),
  qty: z.number().int().min(1).max(MAX_CART_LINE_QTY),
  options: z.record(z.string().max(60), z.string().max(500)),
});

export type StoredCartItem = z.infer<typeof cartItemSchema>;

export type CartStorageResult = { status: "ready"; items: StoredCartItem[] } | { status: "corrupt" };

/** Distinguish genuinely empty storage from malformed storage; never repair by erasing. */
export function decodeCartItems(raw: string | null): CartStorageResult {
  if (raw === null) return { status: "ready", items: [] };
  try {
    const parsed: unknown = JSON.parse(raw);
    const result = z.array(cartItemSchema).safeParse(parsed);
    if (!result.success || new Set(result.data.map((i) => i.id)).size !== result.data.length) return { status: "corrupt" };
    return { status: "ready", items: result.data };
  } catch {
    return { status: "corrupt" };
  }
}

/** Retain the historical parser API for other callers. */
export function parseCartItems(raw: string | null): StoredCartItem[] {
  const result = decodeCartItems(raw);
  return result.status === "ready" ? result.items : [];
}
