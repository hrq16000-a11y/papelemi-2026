import { Link } from "react-router-dom";
import { Loader2 } from "lucide-react-v462";
import { Button } from "@/emp-orio/components/ui/button";
import type { CatalogEditorState } from "@/emp-orio/lib/catalogEditor";

export default function CatalogEditorStatus({ state, noun, backTo, retry }: {
  state: Exclude<CatalogEditorState, "ready">;
  noun: "produto" | "kit";
  backTo: "/admin/produtos" | "/admin/kits";
  retry: () => void;
}) {
  if (state === "loading") {
    return (
      <div role="status" aria-busy="true" className="flex min-h-[40vh] flex-col items-center justify-center gap-3 p-4">
        <Loader2 className="h-8 w-8 motion-safe:animate-spin text-primary" aria-hidden="true" />
        <p className="text-sm text-muted-foreground">Carregando {noun}…</p>
      </div>
    );
  }
  return (
    <div className="mx-auto max-w-lg space-y-4 p-6 text-center">
      <div role="alert" className="space-y-2">
        <h1 className="text-xl font-semibold">
          {state === "unavailable" ? "Registro indisponível" : "Não foi possível carregar o registro"}
        </h1>
        <p className="text-sm text-muted-foreground">
          A edição de {noun} está bloqueada até que os dados existentes possam ser carregados.
          Novos salvamentos permanecem bloqueados.
        </p>
      </div>
      <div className="flex flex-wrap justify-center gap-2">
        <Button asChild variant="outline"><Link to={backTo}>Voltar à lista</Link></Button>
        <Button type="button" onClick={retry}>Tentar novamente</Button>
      </div>
    </div>
  );
}
