import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import { CART_STORAGE_KEY, MAX_CART_LINE_QTY, decodeCartItems, type StoredCartItem } from "@/lib/cart-storage";

export type CartItem = StoredCartItem;
export type CartStorageStatus = "loading" | "ready" | "unavailable";
type Ctx = {
  items: CartItem[];
  add: (i: Omit<CartItem, "id">) => boolean;
  setQty: (id: string, q: number) => boolean;
  remove: (id: string) => boolean;
  clear: (expected?: readonly CartItem[]) => boolean;
  count: number;
  storageStatus: CartStorageStatus;
  retryStorage: () => void;
  verifySnapshot: (expected: readonly CartItem[]) => boolean;
};
const CartCtx = createContext<Ctx | null>(null);
function sameCartSnapshot(left: readonly CartItem[], right: readonly CartItem[]): boolean {
  return left.length === right.length && left.every((item, index) => {
    const other = right[index];
    return Boolean(other && item.id === other.id && item.slug === other.slug && item.qty === other.qty &&
      Object.keys(item.options).length === Object.keys(other.options).length && Object.entries(item.options).every(([key, value]) => other.options[key] === value));
  });
}
const clampQty = (q: number) => Number.isFinite(q) ? Math.max(1, Math.min(MAX_CART_LINE_QTY, Math.trunc(q))) : null;

export function CartProvider({ children }: { children: ReactNode }) {
  const [items, setItems] = useState<CartItem[]>([]);
  const [storageStatus, setStorageStatus] = useState<CartStorageStatus>("loading");
  const currentItems = useRef<CartItem[]>([]);
  const currentStatus = useRef<CartStorageStatus>("loading");

  const updateStatus = useCallback((status: CartStorageStatus) => {
    currentStatus.current = status;
    setStorageStatus(status);
  }, []);

  const readStorage = useCallback(() => {
    try {
      const decoded = decodeCartItems(localStorage.getItem(CART_STORAGE_KEY));
      if (decoded.status !== "ready") {
        updateStatus("unavailable");
        return false;
      }
      currentItems.current = decoded.items;
      setItems(decoded.items);
      updateStatus("ready");
      return true;
    } catch {
      updateStatus("unavailable");
      return false;
    }
  }, [updateStatus]);

  useEffect(() => {
    if (currentStatus.current === "loading") readStorage();
  }, [readStorage]);

  // An early click must hydrate the same storage before any write. An invalid or
  // inaccessible raw cart is never replaced with an invented empty cart.
  const mutate = (change: (previous: CartItem[]) => CartItem[] | null) => {
    if (currentStatus.current === "unavailable" || !readStorage()) return false;
    // Read the latest storage on each deliberate mutation, retaining both its
    // raw corruption protection and updates made before the next React render.
    try {
      const next = change(currentItems.current);
      if (next === null) return false;
      const raw = JSON.stringify(next);
      if (decodeCartItems(raw).status !== "ready") return false;
      localStorage.setItem(CART_STORAGE_KEY, raw);
      currentItems.current = next;
      setItems(next);
      return true;
    } catch {
      updateStatus("unavailable");
      return false;
    }
  };

  return (
    <CartCtx.Provider value={{
      items,
      storageStatus,
      retryStorage: () => { readStorage(); },
      verifySnapshot: (expected) => {
        try {
          const decoded = decodeCartItems(localStorage.getItem(CART_STORAGE_KEY));
          if (decoded.status !== "ready") { updateStatus("unavailable"); return false; }
          if (sameCartSnapshot(decoded.items, expected)) return true;
          // Refresh from the actual storage without rewriting anything.
          currentItems.current = decoded.items;
          setItems(decoded.items);
          updateStatus("ready");
          return false;
        } catch {
          updateStatus("unavailable");
          return false;
        }
      },
      count: items.reduce((s, i) => s + i.qty, 0),
      add: (i) => {
        const qty = clampQty(i.qty);
        if (qty === null) return false;
        const added = mutate((previous) => [...previous, { ...i, qty, id: crypto.randomUUID() }]);
        if (added) window.__lovableEvents?.track?.("project.add_to_cart", { product_slug: i.slug, qty, has_dedication: Object.keys(i.options).some((k) => /frase|dedicat|mensagem/i.test(k) && !!i.options[k]) });
        return added;
      },
      setQty: (id, q) => {
        const qty = clampQty(q);
        return qty !== null && mutate((previous) => previous.map((i) => i.id === id ? { ...i, qty } : i));
      },
      remove: (id) => mutate((previous) => previous.filter((i) => i.id !== id)),
      clear: (expected) => mutate((previous) => expected && !sameCartSnapshot(previous, expected) ? null : []),
    }}>{children}</CartCtx.Provider>
  );
}

export function useCart() {
  const c = useContext(CartCtx);
  if (!c) throw new Error("CartProvider ausente");
  return c;
}
