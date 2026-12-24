import type { CartItem } from "@/lib/cart";
import type { Product } from "@/data/catalog";
import { prepareOrderItems } from "@/lib/order-integrity";

export type CartRow = { i: CartItem; p: Product | null; validationError?: string };

export function validateEngineRow(i: CartItem, p: Product | null): CartRow {
  if (!p) return { i, p };
  try {
    const options = Object.entries(i.options);
    // Match the existing checkout request envelope. Product-specific quantity,
    // price and option validation use the same pure order contract as the server.
    if (options.length > 23 || options.reduce((n, [key, value]) => n + key.length + value.length + 3, 0) > 1000) {
      throw new Error("A personalização excede os limites da encomenda.");
    }
    prepareOrderItems([p], [i]);
    return { i, p };
  } catch (error) {
    return { i, p, validationError: error instanceof Error ? error.message : "Revise os detalhes deste produto." };
  }
}

