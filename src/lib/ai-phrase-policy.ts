// This policy uses the published catalog response, never the demo catalog.
import type { Product } from "@/data/catalog";

type PhraseProduct = Pick<Product, "published" | "personalizable" | "personalization">;

export function resolvePhraseField(
  product: PhraseProduct | null | undefined,
  fieldKey: string,
  requestedLimit: number,
) {
  if (
    product?.published !== true ||
    product.personalizable !== true ||
    !Array.isArray(product.personalization) ||
    !Number.isInteger(requestedLimit) ||
    requestedLimit < 1 ||
    requestedLimit > 400
  ) return null;

  const matches = product.personalization.filter((option) => option?.key === fieldKey);
  if (matches.length !== 1) return null;
  const field = matches[0];
  if (
    !field ||
    field.type !== "text" ||
    field.ai !== true ||
    typeof field.label !== "string" ||
    !field.label.trim() ||
    !Number.isInteger(field.maxLength) ||
    field.maxLength < 1 ||
    field.maxLength > 400
  ) return null;
  return { field, limit: Math.min(requestedLimit, field.maxLength) };
}

// The ellipsis counts against the configured limit; don't split surrogate pairs.
export function fit(text: string, limit: number) {
  if (!Number.isInteger(limit) || limit < 1) return "";
  const clean = text.replace(/\s+/g, " ").trim();
  if (clean.length <= limit) return clean;
  const room = limit - 1;
  const cut = clean.slice(0, room).replace(/[\uD800-\uDBFF]$/, "");
  const boundary = cut.lastIndexOf(" ");
  const prefix = boundary > Math.floor(room * 0.6) ? cut.slice(0, boundary) : cut;
  return prefix.replace(/[ ,;:.!?-]+$/g, "") + "…";
}
