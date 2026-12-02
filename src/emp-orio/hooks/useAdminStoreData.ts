import { useQuery } from "@tanstack/react-query";
import { useAdminStore } from "@/emp-orio/contexts/AdminStoreContext";
import { adminStoreKeys } from "@/emp-orio/lib/adminStoreQueryKeys";
import { supabase } from "@/emp-orio/integrations/supabase/client";
import type { DbCategory, DbOccasion, DbProduct, DbSegment, DbTag } from "@/emp-orio/hooks/useProducts";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function useAdminDbProducts() {
  const { currentStoreId: storeId, status } = useAdminStore();
  const { data: catalogVersion = "0" } = useQuery({
    queryKey: ["admin-store-catalog-version", storeId],
    enabled: status === "ready" && !!storeId,
    queryFn: async () => {
      if (!storeId) throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("store_settings").select("value")
        .eq("store_id", storeId).eq("key", "catalog_version").maybeSingle();
      if (error) throw error;
      return String(data?.value ?? "0");
    },
    staleTime: 30_000,
  });

  return useQuery({
    queryKey: storeId ? adminStoreKeys.products(storeId, catalogVersion) : [...adminStoreKeys.root, "unselected", "products"],
    enabled: status === "ready" && !!storeId,
    queryFn: async () => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("products")
        .select("*, category:categories!products_store_category_fkey(*), occasions:product_occasions(occasion:occasions(*)), tags:product_tags(tag:tags(*)), segments:product_segments(segment:segments(id,name,slug))")
        .eq("store_id", storeId).order("created_at", { ascending: false });
      if (error) throw error;
      return (data ?? []).map((product: any) => ({
        ...product,
        occasions: (product.occasions ?? []).map((row: { occasion: DbOccasion }) => row.occasion).filter(Boolean),
        tags: (product.tags ?? []).map((row: { tag: DbTag }) => row.tag).filter(Boolean),
        segments: (product.segments ?? []).map((row: { segment: DbSegment }) => row.segment).filter(Boolean),
      })) as DbProduct[];
    },
  });
}

export function useAdminDbProductByIdOrSlug(idOrSlug: string | undefined | null) {
  const key = idOrSlug ?? "";
  const isUuid = UUID_RE.test(key);
  const { currentStoreId: storeId, status } = useAdminStore();
  return useQuery({
    queryKey: storeId ? adminStoreKeys.product(storeId, key) : [...adminStoreKeys.root, "unselected", "product", key],
    enabled: !!key && !!storeId && status === "ready",
    queryFn: async () => {
      if (!key || !storeId || status !== "ready") return null;
      const field = isUuid ? "id" : "slug";
      const { data, error } = await (supabase as any).from("products").select("*")
        .eq("store_id", storeId).eq(field, key).maybeSingle();
      if (error) throw error;
      if (data || isUuid) return (data as DbProduct | null) ?? null;
      const { data: alias, error: aliasError } = await (supabase as any).from("product_slugs").select("product_id")
        .eq("store_id", storeId).eq("slug", key).maybeSingle();
      if (aliasError) throw aliasError;
      if (!alias?.product_id) return null;
      const { data: aliasedProduct, error: productError } = await (supabase as any).from("products").select("*")
        .eq("store_id", storeId).eq("id", alias.product_id).maybeSingle();
      if (productError) throw productError;
      return (aliasedProduct as DbProduct | null) ?? null;
    },
  });
}

export function useAdminDbCategories() {
  const { currentStoreId: storeId, status } = useAdminStore();
  return useQuery({
    queryKey: storeId ? adminStoreKeys.categories(storeId) : [...adminStoreKeys.root, "unselected", "categories"],
    enabled: status === "ready" && !!storeId,
    queryFn: async () => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("categories").select("*")
        .eq("store_id", storeId).order("position", { ascending: true, nullsFirst: false }).order("name");
      if (error) throw error;
      return (data ?? []) as DbCategory[];
    },
  });
}

export function useAdminDbOccasions() {
  const { currentStoreId: storeId, status } = useAdminStore();
  return useQuery({
    queryKey: storeId ? adminStoreKeys.occasions(storeId) : [...adminStoreKeys.root, "unselected", "occasions"],
    enabled: status === "ready" && !!storeId,
    queryFn: async () => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("occasions").select("*")
        .eq("store_id", storeId).order("position", { ascending: true, nullsFirst: false }).order("name");
      if (error) throw error;
      return (data ?? []) as DbOccasion[];
    },
  });
}
