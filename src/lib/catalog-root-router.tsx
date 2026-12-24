import { type ReactNode } from "react";
import { CatalogProvider } from "@/lib/catalog-store";
import { isPublicCatalogPath, isRootCatalogEnabled, loadProjectedPublicCatalog, resolveRootCatalog, type RootCatalogResult } from "@/lib/catalog-root-snapshot";
import type { CatalogSnapshot } from "@/lib/catalog-state";

type RootLoaderInput = { location: { pathname: string }; preload: boolean };

/** Keep the root's loader out of speculative lanes. Blocking revalidation means
 * a newly navigated storefront never commits a stale, ready root catalog. */
export function rootCatalogLoaderOptions(flag: unknown, load: () => Promise<unknown>) {
  return {
    preload: false as const,
    shouldReload: ({ preload }: RootLoaderInput) => isRootCatalogEnabled(flag) && !preload,
    loader: {
      staleReloadMode: "blocking" as const,
      handler: ({ location, preload }: RootLoaderInput): Promise<RootCatalogResult> =>
        resolveRootCatalog(location.pathname, preload ? undefined : flag, load),
    },
  };
}

const unavailable: CatalogSnapshot = { status: "error", revision: 0, products: [], categories: [] };

/** Unknown or mismatched loader data must never select the legacy demo fallback
 * in an opt-in build. The root skips this boundary altogether on excluded paths. */
export function RootCatalogProvider({ children, flag, pathname, data, load }: {
  children: ReactNode;
  flag: unknown;
  pathname: string;
  data: RootCatalogResult | undefined;
  load: () => Promise<unknown>;
}) {
  if (!isRootCatalogEnabled(flag)) return <CatalogProvider>{children}</CatalogProvider>;
  const snapshot = isPublicCatalogPath(pathname) && data?.kind === "engine" ? data.snapshot : unavailable;
  return <CatalogProvider strategy="engine" initialSnapshot={snapshot} loadCatalog={() => loadProjectedPublicCatalog(load)}>
    {children}
  </CatalogProvider>;
}
