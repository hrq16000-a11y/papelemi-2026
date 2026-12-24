import type { ReactNode } from "react";
import type { useCatalog } from "@/lib/catalog-store";

type Props = {
  catalog: Pick<ReturnType<typeof useCatalog>, "strategy" | "status" | "retry">;
  hasItems: boolean;
  emptyMessage: ReactNode;
  children: ReactNode;
};

/** Only engine opt-in changes the visible catalog state; legacy renders exactly as before. */
export function CatalogSection({ catalog, hasItems, emptyMessage, children }: Props) {
  if (catalog.strategy !== "engine") return <>{children}</>;
  if (catalog.status === "loading") {
    return <p role="status" aria-live="polite" className="py-10 text-center text-sm text-muted-foreground">Carregando catálogo…</p>;
  }
  if (catalog.status === "error") {
    return (
      <div role="alert" className="space-y-3 py-10 text-center text-sm text-muted-foreground">
        <p>Catálogo temporariamente indisponível.</p>
        <button type="button" className="min-h-11 border border-primary px-4 py-2 text-primary focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2" onClick={catalog.retry}>
          Tentar novamente
        </button>
      </div>
    );
  }
  if (catalog.status === "empty" || !hasItems) {
    return <p role="status" className="py-10 text-center text-sm text-muted-foreground">{emptyMessage}</p>;
  }
  return <>{children}</>;
}
