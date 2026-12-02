import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/emp-orio/integrations/supabase/client';
import { useAdminStore } from '@/emp-orio/contexts/AdminStoreContext';
import { adminStoreKeys } from '@/emp-orio/lib/adminStoreQueryKeys';

export interface Tag {
  id: string;
  name: string;
  slug: string;
  created_at: string;
  external_ref?: string | null;
}

export const useTags = () => {
  return useQuery({
    queryKey: ['tags'],
    queryFn: async (): Promise<Tag[]> => {
      const { data, error } = await supabase
        .from('tags')
        .select('*')
        .order('name');

      if (error) throw error;
      return data || [];
    },
  });
};

export const useAdminTags = () => {
  const { currentStoreId: storeId, status } = useAdminStore();
  return useQuery({
    queryKey: storeId ? adminStoreKeys.tags(storeId) : [...adminStoreKeys.root, "unselected", "tags"],
    enabled: status === "ready" && !!storeId,
    queryFn: async (): Promise<Tag[]> => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("tags").select("*").eq("store_id", storeId).order("name");
      if (error) throw error;
      return data || [];
    },
  });
};

export const useProductTags = (productId: string) => {
  const { currentStoreId: storeId, status } = useAdminStore();
  return useQuery({
    queryKey: storeId
      ? adminStoreKeys.resource(storeId, "product-tags", { productId })
      : [...adminStoreKeys.root, "unselected", "product-tags", productId],
    queryFn: async (): Promise<string[]> => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any)
        .from("product_tags")
        .select("tag_id")
        .eq("store_id", storeId)
        .eq("product_id", productId);

      if (error) throw error;
      return data?.map((pt) => pt.tag_id) || [];
    },
    enabled: !!productId && !!storeId && status === "ready",
  });
};

export const useCreateTag = () => {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async (tag: Partial<Tag> & { name: string; slug: string }) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("tags")
        .insert({ ...tag, store_id: storeId, external_ref: tag.external_ref || (storeId + ":tag:" + tag.slug) })
        .select().single();
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.tags(storeId) });
      void qc.invalidateQueries({ queryKey: ["tags"] });
    },
  });
};
export const useDeleteTag = () => {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async (id: string) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { error } = await (supabase as any).from("tags").delete().eq("store_id", storeId).eq("id", id);
      if (error) throw error;
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.tags(storeId) });
      void qc.invalidateQueries({ queryKey: ["tags"] });
    },
  });
};
export const useUpdateTag = () => {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async ({ id, ...tag }: Partial<Tag> & { id: string }) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("tags").update(tag).eq("store_id", storeId).eq("id", id).select().single();
      if (error) throw error;
      return data;
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.tags(storeId) });
      void qc.invalidateQueries({ queryKey: ["tags"] });
    },
  });
};
export const useUpdateProductTags = () => {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async ({ productId, tagIds }: { productId: string; tagIds: string[] }) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { error: deleteError } = await (supabase as any).from("product_tags").delete().eq("store_id", storeId).eq("product_id", productId);
      if (deleteError) throw deleteError;
      if (tagIds.length) {
        const { error } = await (supabase as any).from("product_tags").insert(
          tagIds.map((tagId) => ({ store_id: storeId, product_id: productId, tag_id: tagId })),
        );
        if (error) throw error;
      }
    },
    onSuccess: (_, variables) => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.store(storeId) });
      void qc.invalidateQueries({ queryKey: ["product_tags", variables.productId] });
    },
  });
};
