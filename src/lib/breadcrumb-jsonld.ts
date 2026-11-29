import { publicCanonical } from "./social-preview.ts";

export type BreadcrumbEntry = { name: string; path: string };

function isSafePath(path: string): path is `/${string}` {
  return path.startsWith("/") && !path.startsWith("//") && !/[?#\\\\]/.test(path);
}

export function breadcrumbJsonLd(items: readonly BreadcrumbEntry[] | null | undefined) {
  if (!items || items.length < 2) return null;
  const entries = items.map((entry) => {
    const name = typeof entry.name === "string" ? entry.name.trim() : "";
    if (!name || !isSafePath(entry.path)) return null;
    return { name, item: publicCanonical(entry.path).href };
  });
  if (entries.some((entry) => entry === null)) return null;
  const safeEntries = entries as Array<{ name: string; item: string }>;
  if (new Set(safeEntries.map((entry) => entry.item)).size !== safeEntries.length) return null;
  const current = safeEntries[safeEntries.length - 1];
  return {
    "@context": "https://schema.org",
    "@type": "BreadcrumbList",
    "@id": current.item + "#breadcrumb",
    itemListElement: safeEntries.map((entry, index) => ({
      "@type": "ListItem",
      position: index + 1,
      name: entry.name,
      item: entry.item,
    })),
  };
}

export function breadcrumbJsonLdScript(items: readonly BreadcrumbEntry[] | null | undefined) {
  const schema = breadcrumbJsonLd(items);
  return schema ? JSON.stringify(schema).replace(/</g, "\\\\u003c") : null;
}
