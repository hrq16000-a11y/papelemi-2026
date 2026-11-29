import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Product } from "@/data/catalog";

const db = vi.hoisted(() => ({ from: vi.fn(), createClient: vi.fn(), notFound: vi.fn(() => Object.assign(new Error("ROUTE_NOT_FOUND"), { status: 404 })) }));

vi.mock("@tanstack/react-start", () => ({
  createServerFn: () => {
    const builder = {
      middleware: () => builder,
      validator: () => builder,
      handler: (handler: (input: unknown) => unknown) => (input = {}) => handler(input),
    };
    return builder;
  },
}));
vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: unknown) => options,
  Link: () => null,
  notFound: db.notFound,
  useNavigate: vi.fn(),
}));
vi.mock("@supabase/supabase-js", () => ({ createClient: db.createClient }));
vi.mock("@/integrations/supabase/auth-middleware", () => ({ requireSupabaseAuth: vi.fn() }));
vi.mock("@/lib/mp", () => ({ confirmOrderByReference: vi.fn(), mpConfigured: vi.fn(), mpRequest: vi.fn() }));
vi.mock("@/lib/catalog-store", () => ({ useCatalog: vi.fn() }));
vi.mock("@/lib/cart", () => ({ useCart: vi.fn() }));
vi.mock("@/components/store/ProductCard", () => ({ ProductGrid: () => null }));
vi.mock("@/components/ui/dialog", () => ({ Dialog: () => null, DialogContent: () => null, DialogDescription: () => null, DialogTitle: () => null }));

import { Route as ProductRoute } from "../routes/produto.$slug";
import { Route as CategoryRoute } from "../routes/categoria.$slug";
import { getCatalog } from "./shop.functions";
import { Route as SitemapRoute } from "../routes/sitemap[.]xml";

type Result = { data: unknown; error: { message: string } | null };
function query(result: Result) {
  const promise = Promise.resolve(result);
  const chain = {
    select: vi.fn(), filter: vi.fn(), eq: vi.fn(), order: vi.fn(),
    maybeSingle: vi.fn().mockResolvedValue(result),
    then: promise.then.bind(promise),
  };
  for (const method of [chain.select, chain.filter, chain.eq, chain.order]) method.mockReturnValue(chain);
  return chain;
}

type TestRoute<T> = {
  loader: (input: { params: { slug: string } }) => Promise<T>;
  head: (input: { loaderData?: T }) => { links: Array<{ rel: string; href: string }>; meta: Array<Record<string, unknown>>; scripts?: Array<{ type: string; children: string }> };
};
type CategoryData = { category: { slug: string; name: string; description: string; image: string }; products: Product[] };
type ProductData = { product: Product; category: { slug: string; name: string } | null };
const productRoute = ProductRoute as unknown as TestRoute<ProductData>;
const categoryRoute = CategoryRoute as unknown as TestRoute<CategoryData>;
const row = {
  slug: "produto-vivo-fixture", name: "Produto do catálogo", category_slug: "categoria-viva-fixture",
  description: "Descrição cadastrada", images: ["/images/produto.jpg"],
  price: 59.9, promo_price: null, colors: [], sizes: [], finishes: [],
  production_days: "10 dias", stock: 0, published: true, best_seller: false,
  personalizable: false, personalization: [], min_qty: null,
};
const category = { slug: row.category_slug, name: "Categoria cadastrada", description: "Descrição", image: "/images/categoria.jpg" };
const input = (slug: string) => ({ params: { slug } });

beforeEach(() => {
  vi.clearAllMocks();
  db.from.mockReset();
  db.createClient.mockReturnValue({ from: db.from });
  vi.stubEnv("SUPABASE_URL", "https://local-fixture.invalid");
  vi.stubEnv("SUPABASE_PUBLISHABLE_KEY", "fixture-not-a-real-key");
});

describe("R23 public catalog SSR boundaries", () => {
  it("loads a published database-only product and preserves canonical, OG and safe Product schema", async () => {
    const q = query({ data: row, error: null });
    const categoryQuery = query({ data: { slug: category.slug, name: category.name }, error: null });
    db.from.mockReturnValueOnce(q).mockReturnValueOnce(categoryQuery);
    const data = await productRoute.loader(input(row.slug));
    expect(data.product.name).toBe(row.name);
    expect(data.category).toEqual({ slug: category.slug, name: category.name });
    expect(db.from).toHaveBeenNthCalledWith(1, "products");
    expect(db.from).toHaveBeenNthCalledWith(2, "categories");
    expect(q.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(q.eq).toHaveBeenCalledWith("published", true);
    expect(q.eq).toHaveBeenCalledWith("slug", row.slug);
    expect(categoryQuery.select).toHaveBeenCalledWith("slug,name");
    expect(categoryQuery.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(categoryQuery.eq).toHaveBeenCalledWith("slug", row.category_slug);
    const head = productRoute.head({ loaderData: data });
    const canonical = "https://www.papelemi.com.br/produto/" + row.slug;
    expect(head.links).toEqual([{ rel: "canonical", href: canonical }]);
    expect(head.meta).toContainEqual({ property: "og:url", content: canonical });
    const schema = JSON.parse(head.scripts?.[0]?.children ?? "");
    expect(schema).toMatchObject({ "@type": "Product", name: row.name, url: canonical });
    expect(schema).not.toHaveProperty("offers");
    const breadcrumb = JSON.parse(head.scripts?.[1]?.children ?? "");
    expect(breadcrumb).toMatchObject({
      "@type": "BreadcrumbList",
      itemListElement: [
        { position: 1, name: "Início", item: "https://www.papelemi.com.br/" },
        { position: 2, name: "Loja", item: "https://www.papelemi.com.br/loja" },
        { position: 3, name: category.name, item: "https://www.papelemi.com.br/categoria/" + category.slug },
        { position: 4, name: row.name, item: canonical },
      ],
    });
  });

  it("returns 404 for an absent or unpublished product without restoring local data", async () => {
    db.from.mockReturnValueOnce(query({ data: null, error: null }));
    await expect(productRoute.loader(input("caderneta-saude-ursinho-clean"))).rejects.toMatchObject({ status: 404 });
    db.from.mockReturnValueOnce(query({ data: { ...row, published: false }, error: null }));
    await expect(productRoute.loader(input(row.slug))).rejects.toMatchObject({ status: 404 });
    expect(productRoute.head({}).scripts).toEqual([]);
    expect(productRoute.head({}).links).toEqual([]);
    expect(productRoute.head({}).meta).toContainEqual({ name: "robots", content: "noindex" });
  });

  it("does not misclassify database failures as a missing product", async () => {
    db.from.mockReturnValueOnce(query({ data: null, error: { message: "fixture timeout" } }));
    await expect(productRoute.loader(input(row.slug))).rejects.toThrow("Catálogo temporariamente indisponível.");
    expect(db.notFound).not.toHaveBeenCalled();
  });

  it("keeps a published product available when its category record is absent", async () => {
    db.from.mockReturnValueOnce(query({ data: row, error: null })).mockReturnValueOnce(query({ data: null, error: null }));
    const data = await productRoute.loader(input(row.slug));
    expect(data.category).toBeNull();
    const head = productRoute.head({ loaderData: data });
    const breadcrumb = JSON.parse(head.scripts?.[1]?.children ?? "");
    expect(breadcrumb.itemListElement.map((item: { name: string }) => item.name)).toEqual(["Início", "Loja", row.name]);
  });

  it("propagates category lookup failures instead of hiding them as a missing product", async () => {
    db.from.mockReturnValueOnce(query({ data: row, error: null })).mockReturnValueOnce(query({ data: null, error: { message: "fixture timeout" } }));
    await expect(productRoute.loader(input(row.slug))).rejects.toThrow("Catálogo temporariamente indisponível.");
    expect(db.notFound).not.toHaveBeenCalled();
  });

  it("rejects a malformed slug before querying the catalog", async () => {
    await expect(productRoute.loader(input("../admin"))).rejects.toMatchObject({ status: 404 });
    expect(db.from).not.toHaveBeenCalled();
  });

  it("loads a real category and only its published database products, including an empty category", async () => {
    const cats = query({ data: category, error: null });
    const prods = query({ data: [row], error: null });
    db.from.mockReturnValueOnce(cats).mockReturnValueOnce(prods);
    const result = await categoryRoute.loader(input(category.slug));
    expect(result.category.name).toBe(category.name);
    expect(result.products.map((p) => p.slug)).toEqual([row.slug]);
    expect(cats.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(prods.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(prods.eq).toHaveBeenCalledWith("category_slug", category.slug);
    expect(prods.eq).toHaveBeenCalledWith("published", true);
    const categoryHead = categoryRoute.head({ loaderData: result });
    expect(categoryHead.links).toEqual([{ rel: "canonical", href: "https://www.papelemi.com.br/categoria/" + category.slug }]);
    expect(JSON.parse(categoryHead.scripts?.[0]?.children ?? "")).toMatchObject({
      "@type": "BreadcrumbList",
      itemListElement: [
        { position: 1, name: "Início", item: "https://www.papelemi.com.br/" },
        { position: 2, name: "Loja", item: "https://www.papelemi.com.br/loja" },
        { position: 3, name: category.name, item: "https://www.papelemi.com.br/categoria/" + category.slug },
      ],
    });
    db.from.mockReturnValueOnce(query({ data: category, error: null })).mockReturnValueOnce(query({ data: [], error: null }));
    expect((await categoryRoute.loader(input(category.slug))).products).toEqual([]);
  });

  it("returns 404 only for a missing category, not a failed lookup or failed product read", async () => {
    db.from.mockReturnValueOnce(query({ data: null, error: null }));
    await expect(categoryRoute.loader(input(category.slug))).rejects.toMatchObject({ status: 404 });
    expect(db.from).toHaveBeenCalledTimes(1);
    expect(categoryRoute.head({}).meta).toContainEqual({ name: "robots", content: "noindex" });
    db.notFound.mockClear();
    db.from.mockReturnValueOnce(query({ data: null, error: { message: "fixture timeout" } }));
    await expect(categoryRoute.loader(input(category.slug))).rejects.toThrow("Catálogo temporariamente indisponível.");
    db.from.mockReturnValueOnce(query({ data: category, error: null })).mockReturnValueOnce(query({ data: null, error: { message: "fixture timeout" } }));
    await expect(categoryRoute.loader(input(category.slug))).rejects.toThrow("Catálogo temporariamente indisponível.");
    expect(db.notFound).not.toHaveBeenCalled();
  });

  it("accepts an authoritative empty public catalog and applies store and publication boundaries", async () => {
    const cats = query({ data: [], error: null });
    const prods = query({ data: [], error: null });
    db.from.mockReturnValueOnce(cats).mockReturnValueOnce(prods);
    await expect(getCatalog()).resolves.toEqual({ categories: [], products: [] });
    expect(cats.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(prods.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(prods.eq).toHaveBeenCalledWith("published", true);
  });
});

const sitemapGET = (SitemapRoute as unknown as {
  server: { handlers: { GET: () => Promise<Response> } };
}).server.handlers.GET;

describe("R23 sitemap public catalog boundaries", () => {
  it("lists only real, public store slugs, excluding duplicates and malformed URLs", async () => {
    const cats = query({ data: [{ slug: category.slug }, { slug: category.slug }, { slug: "../admin" }], error: null });
    const prods = query({ data: [{ slug: row.slug }, { slug: row.slug }, { slug: "invalid slug" }], error: null });
    db.from.mockReturnValueOnce(cats).mockReturnValueOnce(prods);
    const response = await sitemapGET();
    const xml = await response.text();
    expect(response.status).toBe(200);
    expect(response.headers.get("Content-Type")).toMatch(/application\/xml/);
    const urls = [...xml.matchAll(/<loc>(.*?)<\/loc>/g)].map((match) => match[1]);
    expect(urls.filter((url) => url?.includes("/categoria/"))).toEqual(["https://www.papelemi.com.br/categoria/" + category.slug]);
    expect(urls.filter((url) => url?.includes("/produto/"))).toEqual(["https://www.papelemi.com.br/produto/" + row.slug]);
    expect(cats.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(prods.filter).toHaveBeenCalledWith("store_key", "eq", "papelemi");
    expect(prods.eq).toHaveBeenCalledWith("published", true);
  });

  it("keeps the authoritative empty catalog empty instead of publishing demo links", async () => {
    db.from.mockReturnValueOnce(query({ data: [], error: null })).mockReturnValueOnce(query({ data: [], error: null }));
    const response = await sitemapGET();
    const xml = await response.text();
    expect(response.status).toBe(200);
    expect(xml).toContain("<loc>https://www.papelemi.com.br/loja</loc>");
    expect(xml).not.toContain("/produto/");
    expect(xml).not.toContain("/categoria/");
  });

  it("returns retryable 503 instead of partial or demo results on catalog failure", async () => {
    db.from.mockReturnValueOnce(query({ data: null, error: { message: "fixture timeout" } })).mockReturnValueOnce(query({ data: [{ slug: row.slug }], error: null }));
    const response = await sitemapGET();
    expect(response.status).toBe(503);
    expect(response.headers.get("Retry-After")).toBe("300");
    expect(response.headers.get("Cache-Control")).toBe("no-store");
    expect(await response.text()).not.toContain(row.slug);
  });

  it("returns retryable 503 when no database is configured", async () => {
    vi.stubEnv("SUPABASE_URL", "");
    const response = await sitemapGET();
    expect(response.status).toBe(503);
    expect(db.from).not.toHaveBeenCalled();
  });
});
