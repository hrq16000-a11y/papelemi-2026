import type { CartItem } from "@/lib/cart";

export const ORDER_REQUEST_KEY = "papelemi-order-request-v1";
const ORDER_REQUEST_TTL_MS = 24 * 60 * 60 * 1000;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const digestPattern = /^[0-9a-f]{64}$/;

type LegacyRecord = { id: string; createdAt: number };
export type OrderRequestAttempt = LegacyRecord & { cartDigest: string; submittedLineIds: string[]; confirmed: boolean };
export type OrderRequestRecord = LegacyRecord | OrderRequestAttempt;
export type DecodedOrderRequest = { status: "ready"; record: OrderRequestRecord | null } | { status: "unavailable" };

export function decodeOrderRequest(raw: string | null): DecodedOrderRequest {
  if (raw === null) return { status: "ready", record: null };
  try {
    const saved = JSON.parse(raw) as { id?: unknown; createdAt?: unknown; cartDigest?: unknown; submittedLineIds?: unknown; confirmed?: unknown } | null;
    if (!saved || typeof saved.id !== "string" || !uuid.test(saved.id) || typeof saved.createdAt !== "number" || !Number.isFinite(saved.createdAt) || saved.createdAt < 0 || saved.createdAt > Date.now()) return { status: "unavailable" };
    const base = { id: saved.id, createdAt: saved.createdAt };
    if (!("cartDigest" in saved) && !("submittedLineIds" in saved) && !("confirmed" in saved)) return { status: "ready", record: base };
    if (typeof saved.cartDigest !== "string" || !digestPattern.test(saved.cartDigest) || typeof saved.confirmed !== "boolean" ||
        !Array.isArray(saved.submittedLineIds) || !saved.submittedLineIds.length ||
        !saved.submittedLineIds.every((id): id is string => typeof id === "string" && id.length > 0 && id.length <= 80) ||
        new Set(saved.submittedLineIds).size !== saved.submittedLineIds.length) return { status: "unavailable" };
    return { status: "ready", record: { ...base, cartDigest: saved.cartDigest, submittedLineIds: saved.submittedLineIds, confirmed: saved.confirmed } };
  } catch {
    return { status: "unavailable" };
  }
}

export function readOrderRequest(): DecodedOrderRequest {
  try { return decodeOrderRequest(localStorage.getItem(ORDER_REQUEST_KEY)); }
  catch { return { status: "unavailable" }; }
}

export function persistOrderRequest(record: OrderRequestRecord): boolean {
  try { localStorage.setItem(ORDER_REQUEST_KEY, JSON.stringify(record)); return true; }
  catch { return false; }
}

function matchesConfirmation(record: OrderRequestRecord | null, expected: OrderRequestAttempt): boolean {
  return Boolean(record && "confirmed" in record && record.confirmed && record.id === expected.id && record.cartDigest === expected.cartDigest &&
    record.submittedLineIds.length === expected.submittedLineIds.length &&
    record.submittedLineIds.every((id, index) => id === expected.submittedLineIds[index]));
}

/** Best-effort compare-before-write. localStorage is not an atomic multi-tab lock. */
export function persistConfirmation(attempt: OrderRequestAttempt, expected: OrderRequestAttempt): boolean {
  const saved = readOrderRequest();
  if (saved.status !== "ready" || !saved.record || saved.record.id !== attempt.id) return false;
  if (matchesConfirmation(saved.record, expected)) return true;
  const current = saved.record;
  if (!("confirmed" in current) || current.confirmed || current.createdAt !== attempt.createdAt || current.cartDigest !== attempt.cartDigest ||
      current.submittedLineIds.length !== attempt.submittedLineIds.length || !current.submittedLineIds.every((id, index) => id === attempt.submittedLineIds[index])) return false;
  return persistOrderRequest(expected);
}

/** Never remove another tab's request marker, or our original unconfirmed id. */
export function forgetOrderRequestIfConfirmed(expected: OrderRequestAttempt): boolean {
  try {
    const saved = readOrderRequest();
    if (saved.status !== "ready" || !matchesConfirmation(saved.record, expected)) return false;
    localStorage.removeItem(ORDER_REQUEST_KEY);
    return true;
  } catch { return false; }
}

export function intersectsSubmittedLines(record: OrderRequestRecord | null, items: readonly CartItem[]): boolean {
  return Boolean(record && "confirmed" in record && record.submittedLineIds.some((id) => items.some((item) => item.id === id)));
}

export function confirmedCartOverlap(record: OrderRequestRecord | null, items: readonly CartItem[]): boolean {
  return Boolean(record && "confirmed" in record && record.confirmed && intersectsSubmittedLines(record, items));
}

export async function hashCart(items: readonly CartItem[]): Promise<string> {
  // Only the hash is persisted. The options may contain personal wording, so
  // never log, return or persist the canonical input outside existing cart storage.
  const canonical = JSON.stringify(items.map((item) => ({
    id: item.id, slug: item.slug, qty: item.qty,
    options: Object.entries(item.options).sort(([left], [right]) => left < right ? -1 : left > right ? 1 : 0),
  })));
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(canonical));
  return Array.from(new Uint8Array(hash), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

/** Keep the original request for overlapping unconfirmed attempts. No implicit retry on conflict. */
export function selectOrderRequest(record: OrderRequestRecord | null, items: readonly CartItem[], digest: string, newId: () => string): OrderRequestAttempt | null {
  if (confirmedCartOverlap(record, items)) return null;
  if (record && "confirmed" in record && !record.confirmed && intersectsSubmittedLines(record, items)) return record;
  const now = Date.now();
  const legacy = record && !("confirmed" in record) && now - record.createdAt < ORDER_REQUEST_TTL_MS ? record : null;
  return {
    id: legacy?.id ?? newId(),
    createdAt: legacy?.createdAt ?? now,
    cartDigest: digest,
    submittedLineIds: items.map((item) => item.id),
    confirmed: false,
  };
}

export function confirmOrderRequest(attempt: OrderRequestAttempt, items: readonly CartItem[], digest: string): OrderRequestAttempt {
  return { id: attempt.id, createdAt: attempt.createdAt, cartDigest: digest, submittedLineIds: items.map((item) => item.id), confirmed: true };
}
