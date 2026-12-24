import { Check, ChevronDown, Loader2, Store } from "lucide-react-v462";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuLabel,
  DropdownMenuRadioGroup,
  DropdownMenuRadioItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from "@/emp-orio/components/ui/dropdown-menu";
import {
  type AdminStoreRef,
  useAdminStore,
} from "@/emp-orio/contexts/AdminStoreContext";

function safeLogoUrl(value: string | null) {
  if (!value) return null;
  return value.startsWith("https://") || value.startsWith("/") ? value : null;
}

/**
 * O seletor só aparece quando o adaptador oficial entrega lojas autorizadas.
 * Sem contrato Backend configurado, não exibe opções fictícias nem habilita troca.
 */
export default function AdminStoreSwitcher() {
  const {
    stores,
    currentStoreId,
    currentStoreName,
    currentStoreLogo,
    status,
    error,
    switchStore,
  } = useAdminStore();

  if (status === "unavailable" && !error) return null;

  if (status === "loading" && stores.length === 0) {
    return (
      <div
        className="inline-flex h-9 items-center gap-2 rounded-lg border border-border/60 bg-card/70 px-3 text-xs text-muted-foreground"
        role="status"
        aria-live="polite"
      >
        <Loader2 className="h-3.5 w-3.5 animate-spin" aria-hidden="true" />
        <span>Carregando lojas</span>
      </div>
    );
  }

  if (status === "error" && stores.length === 0) {
    return (
      <span className="max-w-48 text-xs text-destructive" role="alert">
        {error ?? "Não foi possível carregar as lojas."}
      </span>
    );
  }

  if (status === "unavailable" && error) {
    return (
      <span className="max-w-48 text-xs text-muted-foreground" role="status">
        {error}
      </span>
    );
  }

  if (stores.length === 0) return null;

  const switching = status === "switching";
  const disabled =
    status !== "ready" ||
    stores.length === 0 ||
    (stores.length === 1 && currentStoreId === stores[0]?.ref);
  const logoUrl = safeLogoUrl(currentStoreLogo);

  return (
    <div className="flex min-w-0 items-center gap-2">
      <DropdownMenu>
        <DropdownMenuTrigger asChild>
          <button
            type="button"
            disabled={disabled}
            aria-label={
              currentStoreName
                ? "Loja ativa: " + currentStoreName + ". Abrir seletor de lojas."
                : "Selecionar loja"
            }
            title={currentStoreName ?? "Selecionar loja"}
            className="inline-flex h-9 min-w-0 max-w-[13rem] items-center gap-2 rounded-lg border border-border/60 bg-card/80 px-2.5 text-sm font-medium text-foreground shadow-sm transition-colors hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-70 sm:px-3"
          >
            <span className="flex h-6 w-6 shrink-0 items-center justify-center overflow-hidden rounded-md bg-muted">
              {logoUrl ? (
                <img src={logoUrl} alt="" className="h-full w-full object-contain" />
              ) : (
                <Store className="h-3.5 w-3.5 text-muted-foreground" aria-hidden="true" />
              )}
            </span>
            <span className="min-w-0 truncate">
              {switching ? "Trocando loja..." : currentStoreName ?? "Selecionar loja"}
            </span>
            {switching ? (
              <Loader2 className="h-3.5 w-3.5 shrink-0 animate-spin" aria-hidden="true" />
            ) : (
              <ChevronDown className="h-3.5 w-3.5 shrink-0 text-muted-foreground" aria-hidden="true" />
            )}
          </button>
        </DropdownMenuTrigger>

        <DropdownMenuContent align="end" className="w-64">
          <DropdownMenuLabel className="text-[10px] uppercase tracking-wider text-muted-foreground">
            Suas lojas
          </DropdownMenuLabel>
          <DropdownMenuSeparator />
          <DropdownMenuRadioGroup
            value={currentStoreId ?? ""}
            onValueChange={(value) => void switchStore(value as AdminStoreRef)}
          >
            {stores.map((store) => (
              <DropdownMenuRadioItem
                key={store.ref}
                value={store.ref}
                disabled={switching || store.ref === currentStoreId}
                className="min-h-11 gap-2 pr-3"
              >
                <span className="flex h-7 w-7 shrink-0 items-center justify-center overflow-hidden rounded-md bg-muted">
                  {safeLogoUrl(store.logoUrl) ? (
                    <img
                      src={safeLogoUrl(store.logoUrl) ?? undefined}
                      alt=""
                      className="h-full w-full object-contain"
                    />
                  ) : (
                    <Store className="h-4 w-4 text-muted-foreground" aria-hidden="true" />
                  )}
                </span>
                <span className="min-w-0 flex-1 truncate">{store.name}</span>
                {store.ref === currentStoreId && (
                  <Check className="h-4 w-4 shrink-0 text-primary" aria-hidden="true" />
                )}
              </DropdownMenuRadioItem>
            ))}
          </DropdownMenuRadioGroup>
        </DropdownMenuContent>
      </DropdownMenu>

      {error && (
        <span className="max-w-40 truncate text-xs text-destructive" role="alert">
          {error}
        </span>
      )}
    </div>
  );
}
