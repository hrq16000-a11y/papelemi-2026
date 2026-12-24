import { z } from "zod";
import type { Product } from "@/data/catalog";
import { personalizationSchema } from "@/lib/catalog-validation";
import { finishCatalogLoad, startCatalogLoad, type CatalogSnapshot, type EngineCatalogData } from "@/lib/catalog-state";

/** Explicit allowlist: no API, admin, sitemap, robots or unknown path fetch. */
const PUBLIC_PAGES = new Set([
  "/", "/loja", "/kits", "/presentes", "/personalizados", "/sobre", "/contato",
  "/politica-de-privacidade", "/termos-de-uso", "/carrinho", "/checkout",
]);
export function isPublicCatalogPath(pathname: string): boolean {
  let path: string;
  try { path = decodeURIComponent(pathname); } catch { return false; }
  if (!path.startsWith("/") || path.includes("//") || path.includes("\\") || path.includes("?") || path.includes("#")) return false;
  path = path.replace(/\/+$/, "") || "/";
  return PUBLIC_PAGES.has(path) ||
    /^\/(?:produto|categoria)\/[a-z0-9-]{1,80}$/.test(path) ||
    /^\/pedido\/[a-zA-Z0-9-]{1,80}$/.test(path);
}

/** A deployment opt-in, not a route query parameter or a permissive truthy flag. */
export function isRootCatalogEnabled(value: unknown): boolean {
  return value === "true";
}

const slug = z.string().regex(/^[a-z0-9-]{1,80}$/);
const productSchema = z.object({
  slug, name: z.string(), category: slug, description: z.string(), images: z.array(z.string()),
  price: z.number().positive(), promoPrice: z.number().positive().optional(), colors: z.array(z.string()),
  sizes: z.array(z.string()), finishes: z.array(z.string()), productionDays: z.string(),
  stock: z.number().int().nonnegative().optional(), published: z.boolean(), bestSeller: z.boolean().optional(),
  personalizable: z.boolean(), personalization: personalizationSchema,
  minQty: z.number().int().min(1).max(999).optional(), weightKg: z.number().nonnegative().optional(), lengthCm: z.number().nonnegative().optional(),
  widthCm: z.number().nonnegative().optional(), heightCm: z.number().nonnegative().optional(), requiresShipping: z.boolean().optional(),
}).refine((product) => product.promoPrice === undefined || product.promoPrice < product.price);
const catalogSchema = z.object({
  products: z.array(productSchema),
  categories: z.array(z.object({ slug, name: z.string(), description: z.string(), image: z.string() })),
});

function publicProduct(p: z.infer<typeof productSchema>): Product {
  // Serialize only the public Product contract. No raw row, owner, tenant, auth,
  // credentials, internal notes or fields unknown to the storefront are spread.
  return {
    slug: p.slug, name: p.name, category: p.category, description: p.description,
    images: p.images, price: p.price, colors: p.colors, sizes: p.sizes,
    finishes: p.finishes, productionDays: p.productionDays, published: p.published,
    personalizable: p.personalizable, personalization: p.personalization,
    ...(p.promoPrice === undefined ? {} : { promoPrice: p.promoPrice }),
    ...(p.stock === undefined ? {} : { stock: p.stock }),
    ...(p.bestSeller === undefined ? {} : { bestSeller: p.bestSeller }),
    ...(p.minQty === undefined ? {} : { minQty: p.minQty }),
    ...(p.weightKg === undefined ? {} : { weightKg: p.weightKg }),
    ...(p.lengthCm === undefined ? {} : { lengthCm: p.lengthCm }),
    ...(p.widthCm === undefined ? {} : { widthCm: p.widthCm }),
    ...(p.heightCm === undefined ? {} : { heightCm: p.heightCm }),
    ...(p.requiresShipping === undefined ? {} : { requiresShipping: p.requiresShipping }),
  };
}

export function projectPublicCatalog(value: unknown): EngineCatalogData | null {
  const parsed = catalogSchema.safeParse(value);
  if (!parsed.success) return null;
  const categories = parsed.data.categories;
  const categorySlugs = new Set(categories.map((c) => c.slug));
  if (categorySlugs.size !== categories.length) return null;
  const products = parsed.data.products.filter((p) => p.published);
  if (new Set(products.map((p) => p.slug)).size !== products.length || products.some((p) => !categorySlugs.has(p.category))) return null;
  return { products: products.map(publicProduct), categories };
}

/** Both root resolution and injected engine retry call this identical projection. */
export async function loadProjectedPublicCatalog(load: () => Promise<unknown>): Promise<EngineCatalogData | null> {
  return projectPublicCatalog(await load());
}

export type RootCatalogResult = { kind: "legacy" } | { kind: "skip" } | { kind: "engine"; snapshot: CatalogSnapshot };

/** Pure/injected adapter for SSR and future router loader integration. */
export async function resolveRootCatalog(pathname: string, flag: unknown, load: () => Promise<unknown>): Promise<RootCatalogResult> {
  if (!isRootCatalogEnabled(flag)) return { kind: "legacy" };
  if (!isPublicCatalogPath(pathname)) return { kind: "skip" };
  const pending = startCatalogLoad();
  try {
    const data = await loadProjectedPublicCatalog(load);
    return { kind: "engine", snapshot: finishCatalogLoad(pending, pending.revision, { kind: "success", data }) };
  } catch {
    return { kind: "engine", snapshot: finishCatalogLoad(pending, pending.revision, { kind: "error" }) };
  }
}
