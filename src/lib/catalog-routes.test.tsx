import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Category, Product } from "@/data/catalog";

const api = vi.hoisted(() => ({
  getCatalog: vi.fn(),
  getCatalogProduct: vi.fn(),
  getCatalogCategorySummary: vi.fn(),
  getCatalogCategoryWithProducts: vi.fn(),
  notFound: vi.fn(() => Object.assign(new Error("ROUTE_NOT_FOUND"), { status: 404 })),
}));

vi.mock("@tanstack/react-start", () => ({
  createMiddleware: () => ({ server: (handler: unknown) => handler }),
}));
vi.mock("@tanstack/react-router", () => ({
  createFileRoute: () => (options: unknown) => options,
  Link: () => null,
  notFound: api.notFound,
  useNavigate: vi.fn(),
}));
vi.mock("@/lib/shop.functions", () => ({
  getCatalog: api.getCatalog,
  getCatalogProduct: api.getCatalogProduct,
  getCatalogCategorySummary: api.getCatalogCategorySummary,
  getCatalogCategoryWithProducts: api.getCatalogCategoryWithProducts,
}));
vi.mock("@/lib/catalog-store", () => ({ useCatalog: () => ({ products: [] }) }));
vi.mock("@/lib/cart", () => ({ useCart: () => ({ items: [], addItem: vi.fn(), updateItem: vi.fn(), removeItem: vi.fn() }) }));
vi.mock("@/components/store/ProductCard", () => ({ ProductGrid: () => null }));
vi.mock("@/components/ui/dialog", () => ({
  Dialog: () => null,
  DialogContent: () => null,
  DialogDescription: () => null,
  DialogTitle: () => null,
}));

import { Route as ProductRoute } from "../routes/produto.$slug";
import { Route as CategoryRoute } from "../routes/categoria.$slug";
import { Route as SitemapRoute } from "../routes/sitemap[.]xml";
import { applyCatalogUnavailableStatus } from "./catalog-unavailable";

type ProductData = { product: Product; category: Pick<Category, "slug" | "name"> | null };
type CategoryData = { category: Category; products: Product[] };
type PublicHead = {
  links: Array<{ rel: string; href: string }>;
  meta: Array<Record<string, unknown>>;
  scripts?: Array<{ type: string; children: string }>;
};
type LoaderRoute<T> = {
  loader: (input: { params: { slug: string } }) => Promise<T>;
  head: (input: { loaderData?: T }) => PublicHead;
  headers: (input: { loaderData?: T }) => HeadersInit | undefined;
};

const productRoute = ProductRoute as unknown as LoaderRoute<ProductData>;
const categoryRoute = CategoryRoute as unknown as LoaderRoute<CategoryData>;
const sitemapRoute = SitemapRoute as unknown as { server: { handlers: { GET: () => Promise<Response> } } };

const product = {
  slug: "produto-vivo-fixture",
  name: "Produto do catálogo",
  category: "categoria-viva-fixture",
  description: "Descrição cadastrada",
  images: ["/images/papelemi/produto-fixture.jpg"],
  price: 59.9,
  promo_price: null,
  colors: [],
  sizes: [],
  finishes: [],
  production_days: "10 dias",
  stock: 0,
  published: true,
  best_seller: false,
  personalizable: false,
  personalization: [],
  min_qty: null,
} as unknown as Product;

const category = {
  slug: product.category,
  name: "Categoria cadastrada",
  description: "Descrição da categoria",
  image: "/images/papelemi/categoria-fixture.jpg",
} as Category;

const input = (slug: string) => ({ params: { slug } });

beforeEach(() => {
  vi.clearAllMocks();
  api.getCatalogProduct.mockResolvedValue(product);
  api.getCatalogCategorySummary.mockResolvedValue({ slug: category.slug, name: category.name });
  api.getCatalogCategoryWithProducts.mockResolvedValue({ category, products: [product] });
  api.getCatalog.mockResolvedValue({ categories: [category], products: [product] });
});

describe("rotas públicas sobre o motor PapeLemi — R1.1", () => {
  it("renderiza canonical, OG, Product JSON-LD e BreadcrumbList a partir do produto publicado", async () => {
    const data = await productRoute.loader(input(product.slug));
    expect(data.product.name).toBe(product.name);
    expect(data.category).toEqual({ slug: category.slug, name: category.name });
    const head = productRoute.head({ loaderData: data });
    const canonical = "https://www.papelemi.com.br/produto/" + product.slug;
    expect(head.links).toEqual([{ rel: "canonical", href: canonical }]);
    expect(head.meta).toContainEqual({ property: "og:url", content: canonical });
    const schemas = head.scripts?.map((script) => JSON.parse(script.children)) ?? [];
    expect(schemas).toContainEqual(expect.objectContaining({ "@type": "Product", name: product.name, url: canonical }));
    expect(schemas).toContainEqual(expect.objectContaining({
      "@type": "BreadcrumbList",
      itemListElement: expect.arrayContaining([
        expect.objectContaining({ position: 1, name: "Início" }),
        expect.objectContaining({ position: 2, name: "Loja" }),
        expect.objectContaining({ position: 3, name: category.name }),
        expect.objectContaining({ position: 4, name: product.name }),
      ]),
    }));
    expect(schemas[0]).not.toHaveProperty("offers");
  });

  it("retorna 404 para slug inválido, produto ausente ou não publicado", async () => {
    await expect(productRoute.loader(input("../produto"))).rejects.toMatchObject({ status: 404 });
    api.getCatalogProduct.mockResolvedValueOnce(null);
    await expect(productRoute.loader(input(product.slug))).rejects.toMatchObject({ status: 404 });
    api.getCatalogProduct.mockResolvedValueOnce({ ...product, published: false });
    await expect(productRoute.loader(input(product.slug))).rejects.toMatchObject({ status: 404 });
    expect(api.notFound).toHaveBeenCalledTimes(3);
  });

  it("marca a falha temporária do produto para 503 e não emite SEO de produto", async () => {
    api.getCatalogProduct.mockRejectedValueOnce(new Error("engine internal fixture error"));
    const data = await productRoute.loader(input(product.slug));
    expect(data).toEqual({ product: null, category: null, unavailable: true });
    expect(api.notFound).not.toHaveBeenCalled();
    const head = productRoute.head({ loaderData: data });
    expect(head.links).toEqual([]);
    expect(head.scripts).toEqual([]);
    expect(head.meta).toContainEqual({ name: "robots", content: "noindex" });
    const rendered = new Response("Catálogo temporariamente indisponível.", {
      headers: productRoute.headers({ loaderData: data }) ?? {},
    });
    type RouteMiddleware = (options: { next: () => Promise<{ response: Response }> }) => Promise<{ response: Response }>;
    const middleware = (ProductRoute as unknown as { server: { middleware: [RouteMiddleware] } }).server.middleware[0];
    const next = vi.fn().mockResolvedValue({ response: rendered });
    const { response } = await middleware({ next });
    expect(next).toHaveBeenCalledTimes(1);
    expect(response.status).toBe(503);
    expect(response.headers.get("Cache-Control")).toBe("no-store");
    expect(response.headers.get("Retry-After")).toBe("300");
    expect(response.headers.get("X-Robots-Tag")).toBe("noindex");
    expect(response.headers.get("x-papelemi-catalog-unavailable")).toBeNull();
    expect(await response.text()).not.toContain("engine internal fixture error");
  });

  it("não usa dados de produto quando a categoria não pode ser consultada", async () => {
    api.getCatalogCategorySummary.mockRejectedValueOnce(new Error("engine unavailable"));
    const data = await productRoute.loader(input(product.slug));
    expect(data).toEqual({ product: null, category: null, unavailable: true });
    expect(productRoute.head({ loaderData: data }).links).toEqual([]);
  });

  it("preserva respostas 200 e 404 sem marcador de indisponibilidade", async () => {
    const data = await productRoute.loader(input(product.slug));
    const ok = new Response("Produto publicado", { headers: productRoute.headers({ loaderData: data }) ?? {} });
    expect(applyCatalogUnavailableStatus(ok)).toBe(ok);
    expect(ok.status).toBe(200);
    const missing = new Response("Produto não encontrado", { status: 404 });
    expect(applyCatalogUnavailableStatus(missing)).toBe(missing);
  });

  it("carrega categoria e produtos pelo motor e gera breadcrumb da hierarquia visível", async () => {
    const data = await categoryRoute.loader(input(category.slug));
    expect(data.category).toEqual(category);
    expect(data.products).toEqual([product]);
    const head = categoryRoute.head({ loaderData: data });
    const canonical = "https://www.papelemi.com.br/categoria/" + category.slug;
    expect(head.links).toEqual([{ rel: "canonical", href: canonical }]);
    const breadcrumb = JSON.parse(head.scripts?.[0]?.children ?? "{}");
    expect(breadcrumb).toMatchObject({
      "@type": "BreadcrumbList",
      itemListElement: [
        { position: 1, name: "Início" },
        { position: 2, name: "Loja" },
        { position: 3, name: category.name },
      ],
    });
  });

  it("retorna 404 para categoria inexistente sem recuperar catálogo de demonstração", async () => {
    api.getCatalogCategoryWithProducts.mockResolvedValueOnce(null);
    await expect(categoryRoute.loader(input(category.slug))).rejects.toMatchObject({ status: 404 });
  });

  it("marca a indisponibilidade da categoria para 503 sem canonical nem JSON-LD", async () => {
    api.getCatalogCategoryWithProducts.mockRejectedValueOnce(new Error("engine unavailable"));
    const data = await categoryRoute.loader(input(category.slug));
    expect(data).toEqual({ category: null, products: [], unavailable: true });
    expect(api.notFound).not.toHaveBeenCalled();
    const head = categoryRoute.head({ loaderData: data });
    expect(head.links).toEqual([]);
    expect(head.scripts).toEqual([]);
    expect(head.meta).toContainEqual({ name: "robots", content: "noindex" });
    const response = applyCatalogUnavailableStatus(new Response("Categoria temporariamente indisponível.", {
      headers: categoryRoute.headers({ loaderData: data }) ?? {},
    }));
    expect(response.status).toBe(503);
    expect(response.headers.get("Cache-Control")).toBe("no-store");
    expect(response.headers.get("X-Robots-Tag")).toBe("noindex");
  });

  it("gera sitemap somente com rotas fixas e slugs válidos do motor, sem duplicatas", async () => {
    api.getCatalog.mockResolvedValueOnce({
      categories: [category, category, { ...category, slug: "../invalida" }],
      products: [product, { ...product, published: false }, { ...product, slug: "../invalido" }],
    });
    const response = await sitemapRoute.server.handlers.GET();
    const xml = await response.text();
    expect(response.status).toBe(200);
    expect(xml).toContain("<loc>https://www.papelemi.com.br/</loc>");
    expect(xml).toContain("<loc>https://www.papelemi.com.br/categoria/" + category.slug + "</loc>");
    expect(xml).toContain("<loc>https://www.papelemi.com.br/produto/" + product.slug + "</loc>");
    expect(xml.match(new RegExp("/categoria/" + category.slug, "g"))).toHaveLength(1);
    expect(xml).not.toContain("../invalida");
    expect(xml).not.toContain("../invalido");
  });

  it("responde 503 sem cache quando o catálogo do motor está indisponível", async () => {
    api.getCatalog.mockRejectedValueOnce(new Error("engine unavailable"));
    const response = await sitemapRoute.server.handlers.GET();
    expect(response.status).toBe(503);
    expect(response.headers.get("Cache-Control")).toBe("no-store");
    expect(await response.text()).toContain("temporariamente indisponível");
  });
});
