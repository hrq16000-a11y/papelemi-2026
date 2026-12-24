import { publicCanonical, publicSocialMeta } from "@/lib/social-preview";
import { breadcrumbJsonLdScript } from "@/lib/breadcrumb-jsonld";
import { createFileRoute, Link, notFound } from "@tanstack/react-router";
import { getCatalogCategoryWithProducts } from "@/lib/shop.functions";
import { catalogUnavailableHeaders, catalogUnavailableMiddleware } from "@/lib/catalog-unavailable";
import { ProductGrid } from "@/components/store/ProductCard";

export const Route = createFileRoute("/categoria/$slug")({
  loader: async ({ params }) => {
    if (!/^[a-z0-9-]{1,80}$/.test(params.slug)) throw notFound();
    let result: Awaited<ReturnType<typeof getCatalogCategoryWithProducts>>;
    try {
      result = await getCatalogCategoryWithProducts({ data: { slug: params.slug } });
    } catch {
      return { category: null, products: [], unavailable: true as const };
    }
    if (!result) throw notFound();
    return { ...result, unavailable: false as const };
  },
  headers: ({ loaderData }) => loaderData?.unavailable ? catalogUnavailableHeaders() : undefined,
  server: { middleware: [catalogUnavailableMiddleware] },
  head: ({ loaderData: result }) => {
    const loaderData = result?.category;
    const breadcrumb = loaderData ? breadcrumbJsonLdScript([
      { name: "Início", path: "/" },
      { name: "Loja", path: "/loja" },
      { name: loaderData.name, path: `/categoria/${encodeURIComponent(loaderData.slug)}` },
    ]) : null;
    return {
      links: loaderData ? [publicCanonical(`/categoria/${encodeURIComponent(loaderData.slug)}`)] : [],
      meta: loaderData ? [
        { title: `${loaderData.name} — PapeLemi` }, { name: "description", content: loaderData.description },
        { property: "og:title", content: `${loaderData.name} — PapeLemi` }, { property: "og:description", content: loaderData.description },
        ...publicSocialMeta(`/categoria/${encodeURIComponent(loaderData.slug)}`, `${loaderData.name} — PapeLemi`, loaderData.description, loaderData.image),
      ] : [{ title: "Categoria — PapeLemi" }, { name: "robots", content: "noindex" }],
      scripts: breadcrumb ? [{ type: "application/ld+json", children: breadcrumb }] : [],
    };
  },
  component: CategoryPage,
  notFoundComponent: CategoryNotFound,
});

function CategoryNotFound() {
  return (
    <div className="mx-auto max-w-xl px-4 py-24 text-center">
      <h1 className="text-4xl">Categoria não encontrada</h1>
      <Link to="/loja" className="mt-8 inline-block rounded-full bg-primary px-7 py-3 text-sm text-primary-foreground">Ver toda a loja</Link>
    </div>
  );
}

function CategoryPage() {
  const { category: c, products } = Route.useLoaderData();
  if (!c) return (
    <div className="mx-auto max-w-xl px-4 py-24 text-center">
      <h1 className="text-4xl">Categoria temporariamente indisponível</h1>
      <p className="mt-4 text-sm text-muted-foreground">Não foi possível consultar o catálogo agora. Tente novamente em alguns instantes.</p>
      <Link to="/loja" className="mt-8 inline-block rounded-full bg-primary px-7 py-3 text-sm text-primary-foreground">Voltar à loja</Link>
    </div>
  );
  return (
    <div>
      <div className="mx-auto max-w-7xl px-4 pt-5 md:px-8">
        <nav aria-label="Breadcrumb" className="text-xs text-muted-foreground">
          <ol className="flex flex-wrap items-center gap-2">
            <li><Link to="/" className="hover:text-primary">Início</Link></li>
            <li aria-hidden="true">/</li>
            <li><Link to="/loja" className="hover:text-primary">Loja</Link></li>
            <li aria-hidden="true">/</li>
            <li aria-current="page" className="text-foreground">{c.name}</li>
          </ol>
        </nav>
      </div>
      <div className="relative h-64 md:h-80"><img src={c.image} alt="" className="size-full object-cover" />
        <div className="absolute inset-0 flex items-end bg-gradient-to-t from-foreground/60 to-transparent"><div className="mx-auto w-full max-w-7xl px-4 pb-8 text-background md:px-8"><h1 className="text-5xl md:text-6xl">{c.name}</h1><p className="mt-2">{c.description}</p></div></div>
      </div>
      <div className="mx-auto max-w-7xl px-4 py-12 md:px-8"><ProductGrid items={products} /></div>
    </div>
  );
}
