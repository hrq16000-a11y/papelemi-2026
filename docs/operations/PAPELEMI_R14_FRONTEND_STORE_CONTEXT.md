# PapeLemi R14.2 — integração real do contexto administrativo multiloja

**Código:** `PAPELEMI-FE-R14.2-EXECUTION-20261201`  
**Continuidade:** `PAPELEMI-FE-R14.2-BLUEPRINT-READY-20261201`  
**PR:** #35 — `feat/papelemi-r14-store-context-ui-20261201`  
**Estado:** implementação integrada; CI integral verde; PR permanece aberta e não foi integrada.

## 1. Contrato consumido do backend

- Identificador canônico: `store_id UUID`.
- `papelemi_engine.get_user_stores()` retorna `{ store_id, name, logo_url, role }`.
- `papelemi_engine.set_store_context(_store_id uuid)` valida a associação e devolve o snapshot confirmado da loja.
- `papelemi_engine.clear_store_context()` limpa o contexto da sessão.
- Papéis de frontend: `admin` e `staff`; a associação efetiva é validada pelo backend/RLS.
- O frontend não usa `store_key` como identificador de isolamento nem confia em preferência local como autorização.

## 2. Implementação

### Adaptador e estado

- `adminStoreAdapter` consome as três RPCs com os nomes e parâmetros exatos.
- `AdminStoreContext` mantém a loja ativa, valida a resposta do adaptador e impede troca sem confirmação do servidor.
- `AdminStoreSwitcher` só apresenta lojas retornadas pelo backend; não há lojas ou produtos fictícios.
- A preferência de loja é armazenada por usuário em `sessionStorage` e é sempre revalidada pelo servidor.
- No logout, a UI muda imediatamente para estado sem loja, remove a preferência e limpa o cache antes de aguardar a limpeza remota.

### QueryKeys e cache

- `adminStoreQueryKeys.ts` cria namespaces por `store_id` para produtos, produto individual, categorias, ocasiões, pedidos, clientes, dashboard, tags e segmentos.
- `resource(storeId, resource, filters)` cobre consultas adicionais, incluindo visitantes, perfil unificado e timeline.
- `clearAdminStoreCache(queryClient)` cancela e remove o namespace multiloja e os caches legados, incluindo `['products']`, `['admin-orders']`, `['admin-customers-v2']`, `['admin-dashboard']`, tags, segmentos, kits, cupons e configurações de frete.
- `switchStore()` limpa o cache antes da chamada ao backend e novamente após a confirmação, impedindo reaproveitamento de dados entre lojas.

### Consultas e mutations cobertas

- Produtos, produto por ID/slug, categorias, ocasiões, tags, segmentos e disponibilidade de slug.
- Dashboard e indicadores administrativos.
- Pedidos e itens: listagem, detalhe, atualização de status e auditoria de e-mail.
- Clientes: listagem, cadastro, edição e exclusão.
- Visitantes: listagem, filtros, opções de SO/localização e deep link.
- Perfil unificado e timeline: queryKeys incluem a loja ativa; as RPCs usam o contexto confirmado pelo backend.
- `send-order-email`: recebe `storeId`, valida o acesso com o JWT do usuário por `get_user_stores()` e localiza o pedido por `store_id + order_code`.

Todas as queries tenant-scoped ficam `enabled: false` sem loja ativa confirmada. As funções de consulta também rejeitam execução sem contexto e enviam `store_id` nos filtros. As mutations de cliente e pedido também restringem a escrita à loja ativa.

### Estados de recurso

`AdminResourceState` padroniza:
- loading;
- permissão negada (`403/42501`);
- estado vazio após consulta autorizada;
- erro recuperável com ação de retry.

Erro de autorização não é convertido silenciosamente em lista vazia.

## 3. Arquivos centrais da R14.2

- `src/emp-orio/contexts/AdminStoreContext.tsx`
- `src/emp-orio/lib/adminStoreAdapter.ts`
- `src/emp-orio/lib/adminStoreQueryKeys.ts`
- `src/emp-orio/components/admin/AdminStoreSwitcher.tsx`
- `src/emp-orio/components/admin/AdminResourceState.tsx`
- `src/emp-orio/hooks/useAdminStoreData.ts`
- `src/emp-orio/hooks/useProducts.ts`
- `src/emp-orio/hooks/useTags.ts`
- `src/emp-orio/hooks/useSegments.ts`
- `src/emp-orio/pages/admin/AdminOrders.tsx`
- `src/emp-orio/pages/admin/AdminCustomers.tsx`
- `src/emp-orio/pages/admin/AdminDashboard.tsx`
- `src/emp-orio/pages/admin/AdminCategories.tsx`
- `src/emp-orio/components/admin/UnifiedProfileDrawer.tsx`
- `supabase/functions/send-order-email/index.ts`
- `src/test/admin-store-context.test.tsx`
- `src/test/emp-orio-catalog-editor.test.tsx`

## 4. Exemplo do padrão aplicado

Antes, uma consulta legada podia compartilhar a mesma chave entre lojas:

```ts
useQuery({
  queryKey: ["admin-orders", statusFilter],
  queryFn: () => supabase.from("orders").select("*"),
});
```

Depois, a chave e a consulta ficam vinculadas ao UUID ativo:

```ts
useQuery({
  queryKey: adminStoreKeys.orders(storeId, statusFilter),
  enabled: status === "ready" && !!storeId,
  queryFn: async () => {
    if (!storeId || status !== "ready") {
      throw new Error("Loja ativa indisponível.");
    }

    const { data, error } = await storeDb
      .from("orders")
      .select("*")
      .eq("store_id", storeId);

    if (error) throw error;
    return data;
  },
});
```

O RLS continua sendo a barreira de segurança definitiva; o filtro e a queryKey são também aplicados no frontend para reduzir consultas indevidas e impedir cache cruzado.

## 5. Validação

- Commit funcional validado: `2f0bbe57dd982728ad132df50e4213a80b51266e`.
- HEAD documental atual: `a2cea6d0af3bef12c57b34f274c9a7016768af7c`.
- Workflow no HEAD atual: [CI #46810908349](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/46810908349).
- Resultado: **SUCCESS** — testes, lint direcionado, TypeScript e replay/validação local do schema passaram. A reconstrução local do schema de origem Empório foi marcada como *skipped* e não deve ser interpretada como homologação dessa origem.
- A PR #35 permanece aberta; não houve merge nem publicação.
- Esta frente não alterou migrations, SQL, schema, configuração do Supabase ou banco hospedado. O ajuste de `send-order-email` é código de Edge Function e não foi publicado.

## 6. Dependência de backend

O contrato definitivo e a migration multiloja estão versionados separadamente na PR #33, branch `docs/db-r3-engine-preparation-20261201`. A implementação frontend não autoriza aplicação remota. A migration deve concluir replay e testes locais no branch de backend antes de qualquer gate de aplicação hospedada.

## 7. Checkpoint executivo — 2026-12-11

### Estado Git e CI
- PR #35 permanece **OPEN / DRAFT**, sem merge.
- Branch: `feat/papelemi-r14-store-context-ui-20261201`.
- HEAD de implementação verificado antes deste registro documental: `a2cea6d0af3bef12c57b34f274c9a7016768af7c`.
- Commit documental deste checkpoint: `530571da729082a94e16564584ef5e62da8d72b7`; workflow associado #48705592230 estava em execução no momento do registro.
- Base atual da PR: `feat/multistore-r1-consolidation-20261201`; portanto, esta PR ainda não está direcionada diretamente à `main`.
- CI no HEAD: workflow #46810908349, **SUCCESS**. Os jobs de testes/lint/TypeScript e replay/validação local passaram; a reconstrução local da origem Empório foi *skipped*.
- A implementação frontend R14.2 está registrada nesta PR. Não foi criada uma PR adicional.

### Dependência backend — situação independente
- PR #33 permanece **OPEN / DRAFT**, branch `docs/db-r3-engine-preparation-20261201`; HEAD de backend avaliado: `27123081f5d23433f11cb4878eb7331615436453`. O checkpoint documental da PR #33 foi registrado no commit `d68e2af355c9f6858b75b6ad96119fe37a6e98d3`.
- Base atual da PR #33: `feat/catalog-admin-parity-01-20261125`; também não está direcionada diretamente à `main`.
- O workflow #46810623680 do HEAD atual concluiu com falha no job de testes de contrato do banco. O replay local das migrations passou; o job de testes/lint/TypeScript passou; a reconstrução local da origem Empório foi *skipped*.
- O CI da PR #35 não substitui nem aprova o CI independente da PR #33.

### Limites e segurança operacional
- Nenhuma PR foi integrada à `main`.
- Nenhuma publicação foi realizada.
- Nenhuma migration foi aplicada ao Supabase hospedado; não houve `supabase db push`.
- A PR #35 não altera migrations, SQL, schema ou configuração do Supabase. O ajuste da Edge Function `send-order-email` está versionado, mas não foi publicado.
- O uso de `store_id` nas queryKeys, guards `enabled`, filtros de leitura/escrita e limpeza do cache na troca/logout permanece parte do contrato da implementação.

### Gate para fechamento
A R14.2 frontend está aprovada pelo CI do seu branch, mas o fechamento integrado depende da correção e aprovação da PR #33, da reconciliação das bases das duas PRs e de uma decisão explícita de integração/publicação. Não considerar o motor multiloja pronto para produção enquanto os testes de isolamento e a auditoria dos caminhos privilegiados do backend não estiverem verdes.
