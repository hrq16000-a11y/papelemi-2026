import { publicCanonical } from "./social-preview.ts";

type PublicProduct = {
  slug: string;
  name: string;
  description: string;
  images: readonly string[];
  published: boolean;
};

function publicProductImage(image: string): string | undefined {
  if (!(/^https:\/\//i.test(image) || (image.startsWith("/") && !image.startsWith("//")))) return undefined;
  try {
    const url = new URL(image, publicCanonical("/").href);
    if (url.protocol === "https:" && !url.username && !url.password) return url.href;
  } catch {
    // Never substitute a generic brand image for an unknown product photograph.
  }
  return undefined;
}

/** Describe only the public product, not an offer: visible prices and conditions are references. */
export function productJsonLd(p: PublicProduct | null | undefined) {
  if (!p?.published || !p.slug.trim() || !p.name.trim()) return null;
  const url = publicCanonical(`/produto/${encodeURIComponent(p.slug)}`).href;
  const images = [...new Set(p.images.map(publicProductImage).filter((image): image is string => !!image))];
  return {
    "@context": "https://schema.org",
    "@type": "Product",
    "@id": url + "#product",
    url,
    name: p.name,
    ...(p.description.trim() ? { description: p.description } : {}),
    ...(images.length ? { image: images } : {}),
  };
}

/** Escape "<" for the HTML script-data context without altering JSON values. */
export function productJsonLdScript(p: PublicProduct | null | undefined) {
  const schema = productJsonLd(p);
  return schema ? JSON.stringify(schema).replace(/</g, "\\u003c") : null;
}
