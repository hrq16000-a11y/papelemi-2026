import type { Product } from "@/data/catalog";
import { useCatalog } from "@/lib/catalog-store";
import { CatalogSection } from "@/components/store/CatalogSection";
import { ProductGrid } from "@/components/store/ProductCard";

export function RelatedProducts({ p }: { p: Product }) {
  const catalog = useCatalog();
  const { publishedProducts } = catalog;
  const items = publishedProducts.filter((x) => x.category === p.category && x.slug !== p.slug).concat(publishedProducts.filter((x) => x.bestSeller && x.slug !== p.slug)).filter((x, i, a) => a.indexOf(x) === i).slice(0, 4);
  return (
    <section className="mt-24">
      <h2 className="mb-8 text-4xl">Você também pode gostar</h2>
      <CatalogSection catalog={catalog} hasItems={items.length > 0} emptyMessage="Ainda não há produtos relacionados disponíveis.">
        <ProductGrid items={items} />
      </CatalogSection>
    </section>
  );
}
