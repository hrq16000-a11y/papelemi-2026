import type { QueryClient, QueryKey } from "@tanstack/react-query";
import type { AdminStoreRef } from "@/emp-orio/contexts/AdminStoreContext";

export const adminStoreKeys = {
  root: ["admin", "store"] as const,
  store: (storeId: AdminStoreRef) =>
    [...adminStoreKeys.root, storeId] as const,
  resource: (
    storeId: AdminStoreRef,
    resource: string,
    filters?: Record<string, unknown>,
  ) => [...adminStoreKeys.store(storeId), resource, filters ?? {}] as const,
  products: (storeId: AdminStoreRef, catalogVersion: string) =>
    [...adminStoreKeys.store(storeId), "products", { catalogVersion }] as const,
  product: (storeId: AdminStoreRef, idOrSlug: string) =>
    [...adminStoreKeys.store(storeId), "product", idOrSlug] as const,
  categories: (storeId: AdminStoreRef) =>
    [...adminStoreKeys.store(storeId), "categories"] as const,
  occasions: (storeId: AdminStoreRef) =>
    [...adminStoreKeys.store(storeId), "occasions"] as const,
  orders: (storeId: AdminStoreRef, statusFilter: string) =>
    [...adminStoreKeys.store(storeId), "orders", { statusFilter }] as const,
  customers: (storeId: AdminStoreRef, filters?: Record<string, unknown>) =>
    [...adminStoreKeys.store(storeId), "customers", filters ?? {}] as const,
  dashboard: (storeId: AdminStoreRef, period: string) =>
    [...adminStoreKeys.store(storeId), "dashboard", { period }] as const,
  tags: (storeId: AdminStoreRef) =>
    [...adminStoreKeys.store(storeId), "tags"] as const,
  segments: (storeId: AdminStoreRef) =>
    [...adminStoreKeys.store(storeId), "segments"] as const,
};

const LEGACY_ADMIN_QUERY_KEYS: QueryKey[] = [
  ["admin-store-catalog-version"],
  ["products"],
  ["product-by-id-or-slug"],
  ["categories"],
  ["occasions"],
  ["admin-orders"],
  ["admin-customers-v2"],
  ["admin-visitors"],
  ["admin-visitors-os-options"],
  ["admin-visitors-location-options"],
  ["tags"],
  ["segments"],
  ["kits"],
  ["kit"],
  ["kits-of-product"],
  ["coupons"],
  ["admin-dashboard"],
  ["dashboard-orders"],
  ["product_tags"],
  ["product_segments"],
  ["admin-search"],
  ["admin", "shipping_settings"],
  ["admin", "shipping_providers"],
  ["admin", "shipping_rules"],
  ["admin", "shipping_audit_logs"],
];

export async function clearAdminStoreCache(queryClient: QueryClient) {
  const keys = [adminStoreKeys.root as QueryKey, ...LEGACY_ADMIN_QUERY_KEYS];

  await Promise.all(
    keys.map((queryKey) => queryClient.cancelQueries({ queryKey })),
  );

  keys.forEach((queryKey) => queryClient.removeQueries({ queryKey }));
}
