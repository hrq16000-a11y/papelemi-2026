import { createFileRoute } from "@tanstack/react-router";
import { createClient } from "@supabase/supabase-js";
import type { Database } from "@/integrations/supabase/types";

const SITE = "https://www.papelemi.com.br";

async function catalogSlugs() {
  const url = process.env["SUPABASE_URL"];
  const key = process.env["SUPABASE_PUBLISHABLE_KEY"];
  if (!url || !key) throw new Error("Catálogo temporariamente indisponível.");

  const supabase = createClient<Database>(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      fetch: (input, init) => {
        const headers = new Headers(init?.headers);
        if (headers.get("Authorization") === "Bearer " + key) headers.delete("Authorization");
        headers.set("apikey", key);
        return fetch(input, { ...init, headers });
      },
    },
  });
  const [categoryResult, productResult] = await Promise.all([
    supabase.from("categories").select("slug").filter("store_key", "eq", "papelemi").order("sort"),
    supabase.from("products").select("slug").filter("store_key", "eq", "papelemi").eq("published", true).order("name"),
  ]);
  if (categoryResult.error || productResult.error) {
    throw new Error("Catálogo temporariamente indisponível.");
  }
  // Match the public detail routes: empty means empty; demo/other-store slugs
  // must never become indexable URLs. Exclude malformed slugs and duplicates.
  const slugs = (rows: { slug: string }[] | null) =>
    [...new Set((rows ?? []).map((row) => row.slug).filter((slug) => /^[a-z0-9-]{1,80}$/.test(slug)))];
  return { categories: slugs(categoryResult.data), products: slugs(productResult.data) };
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
          // A temporary catalog outage must not publish demo URLs or cache a partial sitemap.
          return new Response("Sitemap temporariamente indisponível.", {
            status: 503,
            headers: { "Content-Type": "text/plain; charset=utf-8", "Retry-After": "300", "Cache-Control": "no-store" },
          });
        }
        const { categories, products } = catalog;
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
          ...categories.map((slug) => "/categoria/" + encodeURIComponent(slug)),
          ...products.map((slug) => "/produto/" + encodeURIComponent(slug)),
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
