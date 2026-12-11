# PapeLemi — Contrato Multiloja R14.2 (Backend)

**Código:** PAPELEMI-BE-R14.2-MULTISTORE-CONTRACT-20261201  
**Preparação:** PR #33, branch `docs/db-r3-engine-preparation-20261201`  
**Escopo:** migration versionada + contrato; sem aplicação no Supabase hospedado.

## 1. Identificador canônico

- `public.stores.store_key` permanece a chave legível e estável do cadastro global.
- `public.stores.id UUID` é acrescentado como identificador canônico.
- Todas as 142 tabelas tenant-scoped do schema `papelemi_engine` recebem `store_id UUID NOT NULL`, FK para `public.stores(id)`, índice e política de isolamento.
- As 9 tabelas globais de identidade/governança permanecem sem `store_id`: `profiles`, `user_roles`, `user_preferences`, `internal_function_secrets`, `admin_access_requests`, `access_request_notifications`, `admin_usage_aggregates`, `profile_change_audit`, `role_promotion_audit`.
- Os registros atuais do motor são exclusivamente PapeLemi e são backfilled para o UUID da linha `public.stores.store_key='papelemi'`. Nenhum dado da Empório é importado.
- O default PapeLemi nas colunas `store_id` é uma ponte de compatibilidade para caminhos legados existentes; todo novo caminho multiloja deve enviar `store_id` explicitamente. O trigger de contexto rejeita o default quando a sessão está em outra loja.

## 2. RPCs

### `papelemi_engine.get_user_stores()`

Retorna lojas ativas em que `auth.uid()` possui papel `admin` ou `editor` na tabela `public.user_roles`.

Resposta:
```ts
type UserStore = {
  store_id: string; // UUID
  name: string;
  logo_url: string | null;
  role: "admin" | "staff";
};
```

### `papelemi_engine.set_store_context(_store_id uuid)`

Valida a associação do usuário, grava o contexto ativo por `user_id + session_id` (claim assinado pelo Supabase Auth) e devolve o snapshot da loja. Loja não autorizada gera SQLSTATE `42501`.

### `papelemi_engine.clear_store_context()`

Remove o contexto ativo da sessão autenticada no logout.

## 3. Estratégia RLS

- Não se confia em `store_id` enviado pelo browser como autorização.
- O contexto ativo é guardado em `papelemi_private.user_store_context`, por usuário e sessão JWT.
- `papelemi_private.current_store_id()` resolve o contexto da sessão.
- Política RLS RESTRICTIVE em cada tabela tenant-scoped exige `has_store_access(auth.uid(), store_id)`, que valida contexto ativo e membership `admin/editor` em `public.user_roles`.
- Trigger de guarda em INSERT/UPDATE/DELETE também compara `NEW/OLD.store_id` ao contexto ativo, inclusive para caminhos SECURITY DEFINER.
- `store_id` é enviado pelo frontend nas queries e mutations e também compõe todas as queryKeys.
- `set_store_context` é uma troca de contexto por sessão; não é uma permissão em si.
- `service_role` e sessões SQL administrativas confiáveis continuam sendo caminhos privilegiados de servidor.
- A migration adapta os RPCs críticos de produtos, timeline/perfil de clientes, cooldown de e-mail, peso padrão, segurança de catálogo e retry de mídia para respeitar o contexto. A auditoria integral dos demais caminhos `SECURITY DEFINER` continua sendo gate obrigatório antes de produção e antes de habilitar todos os módulos em lojas adicionais.
- As chaves naturais de catálogo, configurações, SEO, frete e conteúdo passam a ser compostas por `store_id` quando identificadas no contrato, permitindo slugs/códigos iguais em lojas diferentes.

## 4. Diferenciar vazio e permissão

- A lista `get_user_stores()` confirma quais lojas estão autorizadas.
- `set_store_context` falha com `42501` quando o usuário não tem acesso.
- Depois de contexto confirmado, zero linhas em consulta de recurso significa estado vazio daquela loja.
- Erros `42501/403` devem ser tratados como permissão/contexto negado; nunca converter em lista vazia silenciosamente.

## 5. Testes locais previstos

- Replay de migrations no Supabase local, sem seed de negócio.
- Usuário A associado apenas à loja A: consulta explícita da loja B retorna zero linhas.
- Usuário A não consegue ativar loja B (`42501`).
- Usuário B associado à loja B consegue ativá-la e consultar somente seus registros.
- INSERT/UPDATE/DELETE com store_id diferente do contexto falha.
- Testar a view `customer_overview` com RLS do invocador.
- Testar RPCs SECURITY DEFINER que leem/escrevem dados comerciais.

## 6. Compatibilidade de clientes autenticados

Para não interromper as contas de clientes existentes da PapeLemi, sessões autenticadas que não possuem papel administrativo/editor continuam com contexto implícito apenas para a loja legada `papelemi`. As políticas permissivas originais continuam limitando cada recurso (por exemplo, pedidos e chamados ao próprio usuário). Usuários com papel administrativo/editor não recebem esse fallback: precisam de membership em `public.user_roles` e contexto explícito via `set_store_context`.

Esse fallback é deliberadamente restrito ao store_key `papelemi`. Antes de habilitar clientes autenticados da Empório ou de outras lojas, será necessário definir e validar o vínculo cliente↔loja e o contexto público dessas sessões. Ele não autoriza leitura de dados privados de outras lojas.

## 7. Limites desta preparação

- Nenhuma migration foi aplicada ao Supabase hospedado.
- O migration backfill usa a loja PapeLemi existente.
- A unicidade de slugs/códigos globais e a auditoria integral dos 88 RPCs SECURITY DEFINER precisam ser concluídas antes de habilitar novas lojas para todos os módulos. Os endpoints R14.2 principais serão adaptados para usar contexto ativo e store_id.
- A existência do arquivo de migration e o CI local não equivalem a aplicação em produção.

## 8. Checkpoint de execução — 2026-12-11

### Estado Git e CI
- PR #33 permanece **OPEN / DRAFT**, sem merge.
- Branch: `docs/db-r3-engine-preparation-20261201`.
- HEAD de backend avaliado antes deste registro documental: `27123081f5d23433f11cb4878eb7331615436453`.
- Commit documental deste checkpoint: `d68e2af355c9f6858b75b6ad96119fe37a6e98d3`; workflow associado #48705592002 estava em execução no momento do registro.
- Base atual da PR: `feat/catalog-admin-parity-01-20261125`; a PR ainda não está direcionada diretamente à `main`.
- Workflow no HEAD: [CI #46810623680](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/46810623680).
- **PASS:** testes/lint/TypeScript direcionados.
- **PASS:** `supabase db reset --local --no-seed --yes`; o replay aplicou as migrations do branch, inclusive `20261202001800_add_papelemi_engine_multistore_context.sql`.
- **FAIL:** execução dos testes pgTAP de contrato/segurança.
- **SKIPPED:** reconstrução local do schema da origem Empório. Isso não representa acesso nem validação do banco hospedado da Empório.

### Falhas objetivas do último CI
1. `supabase/tests/papelemi_engine_multistore.test.sql`
   - O replay da migration conclui, mas o teste aborta ao executar `set_store_context`.
   - O JWT de teste informa `session_id` com UUID malformado (`00000000-0000-4000-8000-0000000000aa1`; há fixture equivalente para o usuário B).
   - A conversão do identificador de sessão para UUID falha; por isso, somente 18 dos 26 testes planejados são executados e o pgTAP acusa plano incompleto.
   - Corrigir as fixtures de sessão com UUIDs válidos e executar novamente os 26 cenários de isolamento entre lojas.

2. `supabase/tests/db_r3_security_contract.test.sql`
   - Falha no teste 15: `authenticated can execute only reviewed SECURITY DEFINER RPCs`. Há divergência entre os privilégios EXECUTE efetivos e a allowlist de funções aprovadas; identificar a função concedida indevidamente antes de alterar grants.
   - Falha no teste 40: assertion de leitura do catálogo autenticado. Revisar a identidade/contexto usados no cenário e garantir que a consulta valide a loja ativa explicitamente.
   - O job registra 2 falhas nesse arquivo. Não tratar a auditoria de SECURITY DEFINER como concluída.

### Resultado consolidado
- O schema e as migrations conseguem ser recriados localmente sem erro.
- O isolamento multiloja ainda **não está homologado**: os cenários de troca de loja e acesso cruzado não completaram a execução.
- O contrato RLS/RPC está versionado, mas a evidência de testes ainda é insuficiente para liberar produção.
- A PR #35 (frontend) teve CI verde no HEAD de implementação `a2cea6d0af3bef12c57b34f274c9a7016768af7c` (workflow #46810908349); isso não substitui a aprovação independente desta PR de backend.

### Próximas ações obrigatórias
1. Corrigir os dois `session_id` inválidos nas fixtures do teste multiloja e conferir a contagem do plano pgTAP.
2. Identificar e restringir o privilégio SECURITY DEFINER que reprova o teste 15, sem remover RPCs legítimas necessárias ao frontend.
3. Corrigir o cenário de catálogo do teste 40 com contexto/loja explicitamente definidos.
4. Reexecutar replay completo, testes pgTAP, lint e TypeScript; registrar o novo SHA e o run correspondente.
5. Só então reconciliar a cadeia de bases das PRs #33 e #35 e avaliar integração.

### Limites preservados
- Nenhuma migration foi aplicada ao Supabase hospedado.
- Não foi executado `supabase db push`.
- Nenhum dado da Empório Lele Cute foi importado.
- Nenhuma alteração de frontend foi feita nesta PR de backend.
- Nenhuma PR foi integrada à `main` e nenhuma publicação foi realizada.
