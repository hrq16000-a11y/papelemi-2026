import { afterEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import type { Category, Product } from "@/data/catalog";
import { finishCatalogLoad, startCatalogLoad, type EngineCatalogData } from "@/lib/catalog-state";

// The provider imports getCatalog from a server-only module; mock it so the test
// never reaches hosted Supabase. Every case injects its own synthetic loader.
vi.mock("@/lib/shop.functions", () => ({
  getCatalog: vi.fn(async () => ({ products: [], categories: [] })),
}));

import { CatalogProvider, useCatalog } from "@/lib/catalog-store";

const category: Category = {
  slug: "colecao-qa",
  name: "Coleção sintética",
  description: "Fixture para teste do provider.",
  image: "/images/fixture.webp",
};
const product: Product = {
  slug: "produto-qa",
  name: "Produto sintético",
  category: category.slug,
  description: "Fixture.",
  images: [],
  price: 1,
  colors: [],
  sizes: [],
  finishes: [],
  productionDays: "",
  published: true,
  personalizable: false,
  personalization: [],
};
const engineData = (): EngineCatalogData => ({ products: [product], categories: [category] });

type Deferred = {
  promise: Promise<EngineCatalogData | null | undefined>;
  resolve: (value: EngineCatalogData | null | undefined) => void;
  reject: (reason?: unknown) => void;
};
function makeDeferred(): Deferred {
  let resolve!: Deferred["resolve"];
  let reject!: Deferred["reject"];
  const promise = new Promise<EngineCatalogData | null | undefined>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

function Probe() {
  const catalog = useCatalog();
  return (
    <div>
      <span data-testid="status">{catalog.status}</span>
      <span data-testid="products">{catalog.products.length}</span>
      <span data-testid="categories">{catalog.categories.length}</span>
      <span data-testid="published">{catalog.publishedProducts.length}</span>
      <span data-testid="revision">{catalog.revision}</span>
      <span data-testid="product">{catalog.getProduct("produto-qa")?.name ?? "none"}</span>
      <span data-testid="category">{catalog.getCategory("colecao-qa")?.name ?? "none"}</span>
      <button data-testid="retry" onClick={() => catalog.retry()}>
        retry
      </button>
    </div>
  );
}

const text = (id: string) => screen.getByTestId(id).textContent ?? "";
const count = (id: string) => Number.parseInt(text(id), 10);
const status = () => text("status");

function renderEngine(
  loader: () => Promise<EngineCatalogData | null | undefined>,
  initialSnapshot?: ReturnType<typeof startCatalogLoad>,
) {
  return render(
    <CatalogProvider strategy="engine" loadCatalog={loader} {...(initialSnapshot === undefined ? {} : { initialSnapshot })}>
      <Probe />
    </CatalogProvider>,
  );
}

afterEach(cleanup);

describe("catalog provider — engine strategy (opt-in, isolated)", () => {
  it.each([null, undefined])("treats a %s engine response as error with no projected data", async (value) => {
    renderEngine(async () => value);
    await waitFor(() => expect(status()).toBe("error"));
    expect(count("products")).toBe(0);
    expect(count("categories")).toBe(0);
    expect(text("product")).toBe("none");
  });

  it("distinguishes a successful empty catalog from an unavailable response", async () => {
    renderEngine(async () => ({ products: [], categories: [] }));
    await waitFor(() => expect(status()).toBe("empty"));
    expect(count("products")).toBe(0);
    expect(count("categories")).toBe(0);
  });

  it("fails closed on a rejected load without leaking the demo catalog", async () => {
    renderEngine(async () => {
      throw new Error("offline");
    });
    await waitFor(() => expect(status()).toBe("error"));
    expect(count("products")).toBe(0);
    expect(count("published")).toBe(0);
    expect(text("product")).toBe("none");
    expect(text("category")).toBe("none");
  });

  it("projects a ready engine catalog through the compatible consumer API", async () => {
    renderEngine(async () => engineData());
    await waitFor(() => expect(status()).toBe("ready"));
    expect(count("products")).toBe(1);
    expect(count("published")).toBe(1);
    expect(text("product")).toBe("Produto sintético");
    expect(text("category")).toBe("Coleção sintética");
  });

  it("ignores an out-of-order completion instead of overwriting the newest result", async () => {
    const deferreds: Deferred[] = [];
    const loader = vi.fn(() => {
      const deferred = makeDeferred();
      deferreds.push(deferred);
      return deferred.promise;
    });
    renderEngine(loader);
    await waitFor(() => expect(status()).toBe("loading"));
    expect(loader).toHaveBeenCalledTimes(1);

    // Start a second attempt while the first is still in flight.
    fireEvent.click(screen.getByTestId("retry"));
    expect(loader).toHaveBeenCalledTimes(2);
    const newestRevision = count("revision");
    const [olderRequest, newerRequest] = deferreds;
    if (!olderRequest || !newerRequest) throw new Error("Expected two deferred requests");

    // The newer request settles first.
    await act(async () => {
      newerRequest.resolve(engineData());
    });
    await waitFor(() => expect(status()).toBe("ready"));
    expect(count("products")).toBe(1);
    expect(text("product")).toBe("Produto sintético");

    // The stale request completes later with different data and must be ignored.
    await act(async () => {
      olderRequest.resolve({
        products: [{ ...product, slug: "stale", name: "Produto obsoleto" }],
        categories: [{ ...category, slug: "stale", name: "Coleção obsoleta" }],
      });
    });
    expect(status()).toBe("ready");
    expect(count("revision")).toBe(newestRevision);
    expect(count("products")).toBe(1);
    expect(text("product")).toBe("Produto sintético");
  });

  it("clears projected data on retry and recovers when the next attempt succeeds", async () => {
    const loader = vi
      .fn()
      .mockRejectedValueOnce(new Error("offline"))
      .mockResolvedValueOnce(engineData());
    renderEngine(loader);
    await waitFor(() => expect(status()).toBe("error"));
    expect(count("products")).toBe(0);

    fireEvent.click(screen.getByTestId("retry"));
    await waitFor(() => expect(status()).toBe("ready"));
    expect(count("products")).toBe(1);
    expect(text("product")).toBe("Produto sintético");
    expect(loader).toHaveBeenCalledTimes(2);
  });

  it("accepts an SSR ready snapshot without refetching on mount", async () => {
    const loader = vi.fn(async () => engineData());
    const ssr = finishCatalogLoad(startCatalogLoad(), 1, { kind: "success", data: engineData() });
    renderEngine(loader, ssr);
    expect(status()).toBe("ready");
    expect(count("products")).toBe(1);
    expect(loader).not.toHaveBeenCalled();

    fireEvent.click(screen.getByTestId("retry"));
    await waitFor(() => expect(loader).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(status()).toBe("ready"));
  });

  it("accepts an SSR empty snapshot without refetching on mount", () => {
    const loader = vi.fn(async () => engineData());
    const ssr = finishCatalogLoad(startCatalogLoad(), 1, {
      kind: "success",
      data: { products: [], categories: [] },
    });
    renderEngine(loader, ssr);
    expect(status()).toBe("empty");
    expect(count("products")).toBe(0);
    expect(loader).not.toHaveBeenCalled();
  });
});

describe("catalog provider — legacy default compatibility", () => {
  it("keeps the demo fallback until the load resolves and preserves the consumer API", async () => {
    const deferred = makeDeferred();
    const loader = vi.fn(() => deferred.promise);
    render(
      <CatalogProvider loadCatalog={loader}>
        <Probe />
      </CatalogProvider>,
    );
    // Default strategy is legacy: demo catalog is projected immediately.
    expect(count("categories")).toBeGreaterThan(0);
    expect(text("category")).toBe("none");

    await act(async () => {
      deferred.resolve(engineData());
    });
    await waitFor(() => expect(text("product")).toBe("Produto sintético"));
    expect(text("category")).toBe("Coleção sintética");
    expect(count("published")).toBe(1);
  });

  it("silently keeps the local catalog on failure while still exposing the error state", async () => {
    const loader = vi.fn(async () => {
      throw new Error("offline");
    });
    render(
      <CatalogProvider loadCatalog={loader}>
        <Probe />
      </CatalogProvider>,
    );
    await waitFor(() => expect(status()).toBe("error"));
    // Projection is unchanged: the demo fallback is retained (no fail-closed yet).
    expect(count("categories")).toBeGreaterThan(0);
    expect(count("products")).toBeGreaterThan(0);
    expect(text("product")).toBe("none");
  });

  it("never lets a stale legacy completion overwrite the newer catalog", async () => {
    const first = makeDeferred();
    const second = makeDeferred();
    const loader = vi.fn().mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise);
    render(<CatalogProvider loadCatalog={loader}><Probe /></CatalogProvider>);
    fireEvent.click(screen.getByTestId("retry"));
    await act(async () => { second.resolve(engineData()); });
    await waitFor(() => expect(text("product")).toBe("Produto sintético"));
    await act(async () => {
      first.resolve({ products: [], categories: [] });
    });
    expect(status()).toBe("ready");
    expect(text("product")).toBe("Produto sintético");
    expect(count("products")).toBe(1);
  });

  it("handles synchronous loader exceptions without surfacing an unhandled error", async () => {
    const loader = vi.fn(() => { throw new Error("offline before promise"); });
    renderEngine(loader);
    await waitFor(() => expect(status()).toBe("error"));
    expect(count("products")).toBe(0);
    expect(count("categories")).toBe(0);
  });

  it("remains usable outside a provider with a ready demo fallback and a no-op retry", () => {
    render(<Probe />);
    expect(status()).toBe("ready");
    expect(count("categories")).toBeGreaterThan(0);
    expect(() => fireEvent.click(screen.getByTestId("retry"))).not.toThrow();
  });
});
