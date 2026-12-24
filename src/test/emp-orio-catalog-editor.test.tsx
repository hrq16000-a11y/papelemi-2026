import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { MemoryRouter, Route, Routes, Link } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { appendKitProduct, catalogEditorState, isKitQuantity, normalizeCatalogSearch } from "@/emp-orio/lib/catalogEditor";
import AdminKitRoute from "@/emp-orio/pages/admin/AdminKitForm";
import AdminProductRoute from "@/emp-orio/pages/admin/AdminProductForm";

const fixture = vi.hoisted(() => ({
  kit: null as Record<string, unknown> | null,
  kitError: false,
  productsError: false,
  product: null as Record<string, unknown> | null,
  productError: false,
  relationshipError: false,
  mutate: vi.fn(),
  from: vi.fn(),
  products: [
    { id: "c1", name: "Caderno de oração", slug: "caderno-oracao", images: [], min_quantity: 3 },
    { id: "c2", name: "Álbum de bebê", slug: "album-bebe", images: [], min_quantity: 1 },
  ],
}));

vi.mock("@/emp-orio/integrations/supabase/client", () => ({
  supabase: {
    from: fixture.from,
  },
}));
vi.mock("@/emp-orio/hooks/useProducts", () => ({
  useDbProducts: () => ({ data: fixture.productsError ? undefined : fixture.products, isLoading: false, isError: fixture.productsError }),
  useDbProductByIdOrSlug: (id: string | undefined) => ({ data: id ? fixture.product : null, isLoading: false, isError: fixture.productError }),
  useDbCategories: () => ({ data: [] }),
  useDbOccasions: () => ({ data: [] }),
  useSaveProductFull: () => ({ mutateAsync: fixture.mutate }),
}));
vi.mock("@/emp-orio/hooks/useAdminStoreData", () => ({
  useAdminDbProductByIdOrSlug: (id?: string) => ({
    data: id ? fixture.product : null,
    isLoading: false,
    isError: fixture.productError,
  }),
  useAdminDbCategories: () => ({ data: [], isLoading: false, isError: false }),
  useAdminDbOccasions: () => ({ data: [], isLoading: false, isError: false }),
}));
vi.mock("@/emp-orio/hooks/useTags", () => ({
  useTags: () => ({ data: [] }),
  useAdminTags: () => ({ data: [], isLoading: false, isError: false }),
  useProductTags: () => ({ data: [] }),
}));
vi.mock("@/emp-orio/hooks/useSegments", () => ({
  useSegments: () => ({ data: [] }),
  useAdminSegments: () => ({ data: [], isLoading: false, isError: false }),
}));
vi.mock("@/emp-orio/hooks/useSlugAvailability", () => ({ useSlugAvailability: () => ({ status: "idle", message: "" }) }));
vi.mock("@/emp-orio/hooks/useFormUsageTracking", () => ({ useFormUsageTracking: () => ({ markSubmitted: vi.fn() }) }));
vi.mock("@/emp-orio/lib/adminUsage", () => ({ trackAdminEvent: vi.fn() }));
vi.mock("@/emp-orio/hooks/useFormDraft", () => ({
  useFormDraft: () => ({ hydrate: () => undefined, clear: vi.fn(), hasDraft: () => false }),
}));
vi.mock("@/emp-orio/components/admin/DraftStatusBadge", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/admin/ProductLivePreview", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/admin/ImageUploader", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/admin/ProductVersionHistory", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/admin/ProductFaqEditor", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/admin/EditorialTemplatesPicker", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/admin/TaxonomySuggestionsHints", () => ({ default: () => null }));
vi.mock("@/emp-orio/components/PdpBadge", () => ({ PdpBadge: () => null }));

function mount(pathname: string) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false }, mutations: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <MemoryRouter initialEntries={[pathname]}>
        <Link to="/admin/kits/novo">Criar outro kit</Link>
        <Routes>
          <Route path="/admin/kits/novo" element={<AdminKitRoute />} />
          <Route path="/admin/kits/:id" element={<AdminKitRoute />} />
          <Route path="/admin/produtos/novo" element={<AdminProductRoute />} />
          <Route path="/admin/produtos/:id" element={<AdminProductRoute />} />
        </Routes>
      </MemoryRouter>
    </QueryClientProvider>,
  );
}

beforeEach(() => {
  // jsdom has no ResizeObserver; Radix Switch uses it for its native input.
  vi.stubGlobal("ResizeObserver", class { observe() {} unobserve() {} disconnect() {} });
  fixture.kit = null;
  fixture.kitError = false;
  fixture.productsError = false;
  fixture.product = null;
  fixture.productError = false;
  fixture.relationshipError = false;
  fixture.mutate.mockReset();
  fixture.from.mockReset();
  fixture.from.mockImplementation((table: string) => ({
    select: () => ({
      eq: () => table === "kits"
        ? { maybeSingle: async () => ({ data: fixture.kit, error: fixture.kitError ? new Error("network") : null }) }
        : table === "after_sales_rules"
          ? { maybeSingle: async () => ({ data: null, error: null }) }
          : Promise.resolve({ data: [], error: fixture.relationshipError ? new Error("network") : null }),
    }),
    insert: fixture.mutate,
    update: fixture.mutate,
    delete: fixture.mutate,
    upsert: fixture.mutate,
  }));
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

describe("consolidação dos editores administrativos", () => {
  it("só permite a edição após hidratar o registro e suas relações", () => {
    const base = { editing: true, loading: false, error: false, hasRecord: true, hydrated: true };
    expect(catalogEditorState(base)).toBe("ready");
    expect(catalogEditorState({ ...base, loading: true })).toBe("loading");
    expect(catalogEditorState({ ...base, error: true })).toBe("error");
    expect(catalogEditorState({ ...base, hasRecord: false })).toBe("unavailable");
    expect(catalogEditorState({ ...base, hydrated: false })).toBe("loading");
    expect(catalogEditorState({ ...base, related: "loading" })).toBe("loading");
    expect(catalogEditorState({ ...base, related: "error" })).toBe("error");
    expect(catalogEditorState({ ...base, editing: false, hasRecord: false })).toBe("ready");
  });

  it("não abre edição de produto inexistente como criação", () => {
    mount("/admin/produtos/ausente");
    expect(screen.getByRole("alert")).toHaveTextContent("Registro indisponível");
    expect(screen.queryByRole("button", { name: "Criar" })).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("identifica falha ao carregar produto sem permitir salvamento", () => {
    fixture.productError = true;
    mount("/admin/produtos/ausente");
    expect(screen.getByRole("alert")).toHaveTextContent("Não foi possível carregar");
    expect(screen.queryByRole("button", { name: "Salvar" })).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("bloqueia edição do produto quando relações originais não carregam", async () => {
    fixture.product = {
      id: "p1", slug: "produto", name: "Produto", price: 15,
      min_quantity: 1, pix_discount: 7, production_days: 7, rating: 5,
      images: [], features: [], keywords: [], is_active: true,
    };
    fixture.relationshipError = true;
    mount("/admin/produtos/produto");
    await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent("Não foi possível carregar"));
    expect(screen.queryByRole("button", { name: "Salvar" })).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("abre o formulário original para um produto válido após carregar relações", async () => {
    fixture.product = {
      id: "p1", slug: "produto", name: "Produto de teste", price: 15,
      min_quantity: 1, pix_discount: 7, production_days: 7, rating: 5,
      images: [], features: [], keywords: [], is_active: true,
    };
    mount("/admin/produtos/produto");
    await screen.findByRole("heading", { name: "Editar Produto" });
    expect(screen.getByLabelText("Nome *")).toHaveValue("Produto de teste");
    expect(screen.getByRole("button", { name: "Salvar", exact: true })).toBeEnabled();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("não abre editor de kit inexistente ou com falha", async () => {
    mount("/admin/kits/ausente");
    await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent("Registro indisponível"));
    expect(screen.queryByRole("button", { name: "Salvar kit" })).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("sinaliza falha de leitura do kit", async () => {
    fixture.kitError = true;
    mount("/admin/kits/ausente");
    await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent("Não foi possível carregar"));
    expect(screen.queryByRole("button", { name: "Salvar kit" })).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("pesquisa sem acentos e preserva a quantidade mínima sugerida no kit", async () => {
    mount("/admin/kits/novo");
    const search = await screen.findByLabelText("Adicionar produto");
    fireEvent.change(search, { target: { value: "ORACAO" } });
    expect(screen.queryByRole("button", { name: /Álbum de bebê/ })).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: /Caderno de oração/ }));
    expect(screen.getByLabelText("Qtd")).toHaveValue(3);
    expect(screen.queryByRole("button", { name: /Caderno de oração/ })).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("não reutiliza o estado hidratado ao navegar de edição para criação", async () => {
    fixture.kit = { id: "k1", name: "Kit anterior", slug: "kit-anterior", kit_products: [{ product_id: "c1", quantity: 8, position: 0 }] };
    mount("/admin/kits/k1");
    await screen.findByDisplayValue("Kit anterior");
    expect(screen.getByLabelText("Qtd")).toHaveValue(8);
    expect(screen.queryByRole("link", { name: "Preview" })).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("link", { name: "Criar outro kit" }));
    await screen.findByRole("heading", { name: "Novo kit" });
    expect(screen.queryByDisplayValue("Kit anterior")).not.toBeInTheDocument();
    expect(screen.queryByLabelText("Qtd")).not.toBeInTheDocument();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("bloqueia botões de salvar quando o catálogo do kit falha", async () => {
    fixture.productsError = true;
    mount("/admin/kits/novo");
    await screen.findByRole("heading", { name: "Novo kit" });
    expect(screen.getByRole("alert")).toHaveTextContent("Não foi possível carregar o catálogo");
    expect(screen.getByRole("button", { name: "Salvar", exact: true })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Salvar kit" })).toBeDisabled();
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("completa o slug enquanto o nome muda e preserva edição manual", async () => {
    mount("/admin/kits/novo");
    const name = await screen.findByLabelText("Nome *");
    const slug = screen.getByLabelText("Slug");
    fireEvent.change(name, { target: { value: "K" } });
    fireEvent.change(name, { target: { value: "Kit de oração" } });
    expect(slug).toHaveValue("kit-de-oracao");
    fireEvent.change(slug, { target: { value: "kit-especial" } });
    fireEvent.change(name, { target: { value: "Kit de oração especial" } });
    expect(slug).toHaveValue("kit-especial");
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("barra fixa usa a validação nativa do formulário e não dispara duas submissões", async () => {
    mount("/admin/kits/novo");
    await screen.findByLabelText("Nome *");
    const form = screen.getByLabelText("Nome *").closest("form")!;
    const onSubmit = vi.fn();
    form.addEventListener("submit", onSubmit);
    fireEvent.click(screen.getByRole("button", { name: "Salvar kit" }));
    expect(onSubmit).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText("Nome *"), { target: { value: "Kit sem itens" } });
    fireEvent.click(screen.getByRole("button", { name: "Salvar kit" }));
    expect(onSubmit).toHaveBeenCalledTimes(1);
    expect(fixture.mutate).not.toHaveBeenCalled();
  });

  it("não permite duplicatas e valida quantidades inteiras", () => {
    const items = [{ product_id: "c1", quantity: 3 }];
    expect(appendKitProduct(items, { product_id: "c1", quantity: 1 })).toBe(items);
    expect(appendKitProduct(items, { product_id: "c2", quantity: 1 })).toHaveLength(2);
    expect(normalizeCatalogSearch("  ÁLBUM  ")).toBe("album");
    for (const value of [0, -1, 1.5, NaN, Infinity, Number.MAX_SAFE_INTEGER + 1]) expect(isKitQuantity(value)).toBe(false);
    expect(isKitQuantity(1)).toBe(true);
  });
});
