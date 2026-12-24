import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { supabase } from '@/emp-orio/integrations/supabase/client';
import { useAdminStore } from '@/emp-orio/contexts/AdminStoreContext';
import { adminStoreKeys } from '@/emp-orio/lib/adminStoreQueryKeys';

export interface DbSegment {
  id: string;
  name: string;
  slug: string;
  external_ref?: string | null;
  description: string | null;
  image_url: string | null;
  meta_title: string | null;
  meta_description: string | null;
  h1_override: string | null;
  description_seo: string | null;
  is_indexed: boolean;
  is_draft?: boolean | null;
  position: number;
  created_at: string;
  updated_at: string;
}

// `publicOnly` (default false) aplica trava SAFE Bloco 3 (is_draft=false AND is_indexed=true).
// Componentes públicos DEVEM passar publicOnly:true. Admin consome sem flag.
export function useSegments(opts?: { publicOnly?: boolean }) {
  const publicOnly = opts?.publicOnly === true;
  return useQuery({
    queryKey: ['segments', publicOnly ? 'public' : 'all'],
    queryFn: async () => {
      let q = supabase
        .from('segments')
        .select('*')
        .order('position', { ascending: true })
        .order('name', { ascending: true });
      if (publicOnly) q = q.eq('is_draft', false).eq('is_indexed', true);
      const { data, error } = await q;
      if (error) throw error;
      return (data ?? []) as DbSegment[];
    },
  });
}

export function useAdminSegments() {
  const { currentStoreId: storeId, status } = useAdminStore();
  return useQuery({
    queryKey: storeId ? adminStoreKeys.segments(storeId) : [...adminStoreKeys.root, "unselected", "segments"],
    enabled: status === "ready" && !!storeId,
    queryFn: async () => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("segments").select("*").eq("store_id", storeId)
        .order("position", { ascending: true }).order("name", { ascending: true });
      if (error) throw error;
      return (data ?? []) as DbSegment[];
    },
  });
}

export function useCreateSegment() {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async (seg: Partial<DbSegment> & { name: string; slug: string }) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const payload = { ...seg, store_id: storeId, external_ref: seg.external_ref || (storeId + ":segment:" + seg.slug) };
      const { data, error } = await (supabase as any).from("segments").insert(payload).select().single();
      if (error) throw error;
      return data as DbSegment;
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.segments(storeId) });
      void qc.invalidateQueries({ queryKey: ["segments"] });
    },
  });
}
export function useUpdateSegment() {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async ({ id, ...patch }: Partial<DbSegment> & { id: string }) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { data, error } = await (supabase as any).from("segments").update(patch).eq("store_id", storeId).eq("id", id).select().single();
      if (error) throw error;
      return data as DbSegment;
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.segments(storeId) });
      void qc.invalidateQueries({ queryKey: ["segments"] });
      void qc.invalidateQueries({ queryKey: ["taxonomy", "segments"] });
      void qc.invalidateQueries({ queryKey: ["taxonomy-navigation"] });
      void import("@/emp-orio/lib/taxonomyAutomation").then((m) => m.markPublicTaxonomyDirty("segments"));
    },
  });
}
export function useDeleteSegment() {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async (id: string) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { error } = await (supabase as any).from("segments").delete().eq("store_id", storeId).eq("id", id);
      if (error) throw error;
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.segments(storeId) });
      void qc.invalidateQueries({ queryKey: ["segments"] });
    },
  });
}
export function useUpdateProductSegments() {
  const qc = useQueryClient();
  const { currentStoreId: storeId, status } = useAdminStore();
  return useMutation({
    mutationFn: async ({ productId, segmentIds }: { productId: string; segmentIds: string[] }) => {
      if (!storeId || status !== "ready") throw new Error("Loja ativa indisponível.");
      const { error: delErr } = await (supabase as any).from("product_segments").delete().eq("store_id", storeId).eq("product_id", productId);
      if (delErr) throw delErr;
      if (segmentIds.length) {
        const { error: insErr } = await (supabase as any).from("product_segments").insert(
          segmentIds.map((segment_id) => ({ store_id: storeId, product_id: productId, segment_id })),
        );
        if (insErr) throw insErr;
      }
    },
    onSuccess: () => {
      if (storeId) void qc.invalidateQueries({ queryKey: adminStoreKeys.store(storeId) });
      void qc.invalidateQueries({ queryKey: ["products"] });
    },
  });
}
