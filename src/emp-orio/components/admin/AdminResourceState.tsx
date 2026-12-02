import type { ReactNode } from "react";
import { AlertCircle, Loader2, RefreshCw, ShieldAlert } from "lucide-react-v462";
import { Button } from "@/emp-orio/components/ui/button";

interface AdminResourceStateProps {
  loading?: boolean;
  error?: unknown;
  isEmpty?: boolean;
  emptyMessage?: string;
  permissionMessage?: string;
  onRetry?: () => void;
  children: ReactNode;
}

function isForbidden(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const value = error as { status?: number | string; code?: string };
  return (
    Number(value.status) === 403 ||
    value.code === "42501" ||
    value.code === "FORBIDDEN"
  );
}

export function AdminResourceState({
  loading = false,
  error,
  isEmpty = false,
  emptyMessage = "Nenhum dado encontrado para esta loja.",
  permissionMessage = "Você não tem permissão para visualizar os dados desta loja.",
  onRetry,
  children,
}: AdminResourceStateProps) {
  if (loading) {
    return (
      <div className="flex min-h-32 items-center justify-center gap-2 text-sm text-muted-foreground" role="status" aria-live="polite">
        <Loader2 className="h-4 w-4 animate-spin" aria-hidden="true" />
        Carregando informações...
      </div>
    );
  }

  if (isForbidden(error)) {
    return (
      <div className="flex min-h-32 flex-col items-center justify-center gap-2 rounded-xl border border-destructive/20 bg-destructive/5 p-6 text-center" role="alert">
        <ShieldAlert className="h-5 w-5 text-destructive" aria-hidden="true" />
        <p className="text-sm font-medium text-foreground">{permissionMessage}</p>
      </div>
    );
  }

  if (error) {
    return (
      <div className="flex min-h-32 flex-col items-center justify-center gap-3 rounded-xl border border-border p-6 text-center" role="alert">
        <AlertCircle className="h-5 w-5 text-muted-foreground" aria-hidden="true" />
        <p className="text-sm text-muted-foreground">Não foi possível carregar os dados desta loja.</p>
        {onRetry && (
          <Button type="button" size="sm" variant="outline" onClick={onRetry}>
            <RefreshCw className="mr-2 h-3.5 w-3.5" aria-hidden="true" />
            Tentar novamente
          </Button>
        )}
      </div>
    );
  }

  if (isEmpty) {
    return (
      <div className="flex min-h-32 items-center justify-center rounded-xl border border-dashed border-border p-6 text-center text-sm text-muted-foreground" role="status">
        {emptyMessage}
      </div>
    );
  }

  return <>{children}</>;
}
