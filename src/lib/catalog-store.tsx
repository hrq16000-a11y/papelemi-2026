import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from "react";
import {
  categories as staticCategories,
  products as staticProducts,
  type Category,
  type Product,
} from "@/data/catalog";
import { getCatalog } from "@/lib/shop.functions";
import {
  finishCatalogLoad,
  startCatalogLoad,
  type CatalogSnapshot,
  type EngineCatalogData,
} from "@/lib/catalog-state";

type CatalogData = { products: Product[]; categories: Category[] };
const fallback: CatalogData = { products: staticProducts, categories: staticCategories };

/**
 * "legacy" (default) keeps the current public composition: demo fallback plus a
 * getCatalog load on mount that silently keeps the local catalog on failure.
 * "engine" is the opt-in authoritative strategy (fail-closed, no demo fallback)
 * driven by the pure snapshot contract. It is prepared here but NOT activated
 * globally — the root provider still mounts without props and stays on "legacy".
 */
export type CatalogStrategy = "legacy" | "engine";

/** Injectable loader so tests can exercise the provider without hosted Supabase. */
export type CatalogLoader = () => Promise<EngineCatalogData | null | undefined>;

type CatalogContextValue = {
  strategy: CatalogStrategy;
  data: CatalogData;
  snapshot: CatalogSnapshot;
  retry: () => void;
};

const CatalogCtx = createContext<CatalogContextValue | null>(null);

export function CatalogProvider({
  children,
  strategy = "legacy",
  initialSnapshot,
  loadCatalog = getCatalog,
}: {
  children: ReactNode;
  strategy?: CatalogStrategy;
  initialSnapshot?: CatalogSnapshot;
  loadCatalog?: CatalogLoader;
}) {
  const isEngine = strategy === "engine";
  const [catalogState, setCatalogState] = useState(() => ({
    rootSnapshot: initialSnapshot,
    snapshot: initialSnapshot ?? startCatalogLoad(),
  }));
  const { snapshot, rootSnapshot } = catalogState;
  const [legacyData, setLegacyData] = useState<CatalogData>(fallback);
  const revisionRef = useRef(snapshot.revision);
  const isEngineRef = useRef(isEngine);
  isEngineRef.current = isEngine;
  const loadCatalogRef = useRef(loadCatalog);
  loadCatalogRef.current = loadCatalog;

  // React discards this render and retries before committing its children. No
  // remount/reset of a cart or checkout form is needed when router loader data
  // changes. The source identity also invalidates old asynchronous retries.
  if (isEngine && initialSnapshot && initialSnapshot !== rootSnapshot) {
    const revision = Math.max(snapshot.revision, initialSnapshot.revision) + 1;
    setCatalogState({ rootSnapshot: initialSnapshot, snapshot: { ...initialSnapshot, revision } });
  }

  // Single authoritative request per attempt. The revision ref lets the pure
  // contract discard late/duplicate completions (out-of-order responses).
  const runLoad = useCallback(() => {
    const revision = Math.max(revisionRef.current, snapshot.revision) + 1;
    revisionRef.current = revision;
    const pending: CatalogSnapshot = { status: "loading", revision, products: [], categories: [] };
    setCatalogState((cur) => cur.rootSnapshot === rootSnapshot ? { ...cur, snapshot: pending } : cur);
    void (async () => {
      try {
        const data = await loadCatalogRef.current();
        if (revisionRef.current !== revision) return;
        setCatalogState((cur) => {
          if (cur.rootSnapshot !== rootSnapshot) return cur;
          const next = finishCatalogLoad(cur.snapshot, revision, { kind: "success", data });
          return next === cur.snapshot ? cur : { ...cur, snapshot: next };
        });
        if (!isEngineRef.current && data && Array.isArray(data.products) && Array.isArray(data.categories)) {
          setLegacyData(data);
        }
      } catch {
        if (revisionRef.current !== revision) return;
        setCatalogState((cur) => {
          if (cur.rootSnapshot !== rootSnapshot) return cur;
          const next = finishCatalogLoad(cur.snapshot, revision, { kind: "error" });
          return next === cur.snapshot ? cur : { ...cur, snapshot: next };
        });
      }
    })();
  }, [rootSnapshot, snapshot.revision]);

  useEffect(() => {
    // An SSR-resolved engine snapshot is authoritative; only fetch when loading.
    if (isEngineRef.current && snapshot.status !== "loading") return;
    runLoad();
    // Mount-only, mirroring the original provider; refs carry the latest values.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const data = useMemo<CatalogData>(() => {
    if (!isEngine) return legacyData;
    return snapshot.status === "ready"
      ? { products: snapshot.products, categories: snapshot.categories }
      : { products: [], categories: [] };
  }, [isEngine, legacyData, snapshot]);

  const value = useMemo<CatalogContextValue>(
    () => ({ strategy, data, snapshot, retry: runLoad }),
    [strategy, data, snapshot, runLoad],
  );

  return <CatalogCtx.Provider value={value}>{children}</CatalogCtx.Provider>;
}

export function useCatalog() {
  const ctx = useContext(CatalogCtx);
  const { products, categories } = ctx?.data ?? fallback;
  const publishedProducts = products.filter((p) => p.published);
  return {
    strategy: ctx?.strategy ?? "legacy",
    products,
    categories,
    publishedProducts,
    getProduct: (slug: string) => publishedProducts.find((p) => p.slug === slug),
    getCategory: (slug: string) => categories.find((c) => c.slug === slug),
    status: ctx?.snapshot.status ?? "ready",
    revision: ctx?.snapshot.revision ?? 0,
    snapshot: ctx?.snapshot ?? { status: "ready" as const, revision: 0, ...fallback },
    retry: ctx?.retry ?? (() => {}),
  };
}
