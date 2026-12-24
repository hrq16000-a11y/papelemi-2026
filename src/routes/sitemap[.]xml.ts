import { createFileRoute } from "@tanstack/react-router";
import { getCatalog } from "@/lib/shop.functions";

const SITE = "https://www.papelemi.com.br";

async function catalogSlugs() {
  const catalog = await getCatalog();
  const validSlugs = (values: string[]) =>
    [...new Set(values.filter((slug) => /^[a-z0-9-]{1,80}$/.test(slug)))];
  return {
    categories: validSlugs(catalog.categories.map((category) => category.slug)),
    products: validSlugs(catalog.products.filter((product) => product.published).map((product) => product.slug)),
  };
}

const escapeXml = (value: string) => value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll('"', "&quot;").replaceAll("'", "&apos;");

export const Route = createFileRoute("/sitemap.xml")({
  server: {
    handlers: {
      GET: async () => {
        let catalog: Awaited<ReturnType<typeof catalogSlugs>>;
        try {
          catalog = await catalogSlugs();
        } catch {
          return new Response("Sitemap temporariamente indisponível.", {
            status: 503,
            headers: {
              "Content-Type": "text/plain; charset=utf-8",
              "Retry-After": "300",
              "Cache-Control": "no-store",
            },
          });
        }

        const fixed = [
          "/",
          "/loja",
          "/sobre",
          "/contato",
          "/kits",
          "/presentes",
          "/personalizados",
          "/politica-de-privacidade",
          "/termos-de-uso",
        ];
        const urls = [
          ...fixed,
          ...catalog.categories.map((slug) => "/categoria/" + encodeURIComponent(slug)),
          ...catalog.products.map((slug) => "/produto/" + encodeURIComponent(slug)),
        ];
        const entries = urls.map((path) => "  <url><loc>" + escapeXml(SITE + path) + "</loc></url>").join("\n");
        const xml = '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' + entries + "\n</urlset>\n";
        return new Response(xml, {
          headers: {
            "Content-Type": "application/xml; charset=utf-8",
            "Cache-Control": "public, max-age=3600, stale-while-revalidate=86400",
          },
        });
      },
    },
  },
});
