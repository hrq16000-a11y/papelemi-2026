# PapeLemi — STATUS_EXECUCAO

Atualização: 2026-12-11  
Frente: R14.2 — hardening multiloja e homologação local.  
Estado: **replay local aprovado; pgTAP reprovado; sem aplicação hospedada.**

## Checkpoint atual — 2026-12-11

- Branch: `backend/r14-1-multistore-foundation`.
- HEAD de código validado no CI #284: `60681bb09a3565c5af8d10175ad2fa889fc97af0`.
- Commit documental atual: `6a01e0e27e1039a0eed472f0459e8a94abee474c`.
- Main consultada: `74798fa131360e6ed388f538359e150a1e619578`.
- GitHub compare: 171 commits à frente e 16 atrás; merge-base `f29417de4ead641d0b2b275535a963208b2360a3`. O retorno atingiu o limite de 300 entradas de arquivos.
- Nenhuma PR aberta foi identificada com origem direta nesta branch.
- CI de código: [#284](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/46810678701), SHA `60681bb`, concluído em 2026-12-02 com falha nos contratos pgTAP.
- CI do commit documental: [#291](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/48706017913), SHA `6a01e0e`, estava na fila no momento deste registro; ainda sem resultado.

### Gates comprovados

| Gate | Resultado |
|---|---|
| Unit tests, lint direcionado e TypeScript | Aprovado |
| Supabase local | Iniciado |
| Replay integral das migrations | Aprovado |
| Contratos pgTAP | Reprovado |
| Reconstrução local do schema Empório | Ignorada pela condição do workflow |

O log do CI confirma a aplicação das migrations até `20261202120500` e o término do `supabase db reset`. A falha ocorreu no passo de testes de banco.

### Falhas pgTAP

- Segurança DB-R3: **36/41**; falhas 14, 15, 30, 32 e 35 (search_path/grants de SECURITY DEFINER, support thread, mensagens e catálogo publicado).
- Schema do engine: **37/42**; falhas 3, 4, 5, 8 e 10 (contagens de funções, triggers, políticas RLS, índices e search_path).
- Bootstrap: interrompido na linha 35 por alvo `ON CONFLICT` sem constraint/índice único compatível; relatório 3/6 subtestes.
- Multiloja: interrompido na linha 194 porque o Administrador A não foi encontrado.

### Correções versionadas na R14.2

Chaves e FKs tenant-scoped; escopo por loja no inventário de mídia, aprovações do catálogo e rate limit de frete; bootstrap sem identidade sintética; backfill com desativação temporária apenas dos triggers de usuário; correções de delimitadores SQL; remoção de função duplicada de heartbeat sem escopo por loja. A migration `20261202120400` é um stub; a fixture executável está em `supabase/tests`.

### Bloqueios e próxima ação

1. Corrigir os contratos de segurança sem ampliar permissões globalmente.
2. Reconciliar o baseline do schema com inventário explícito, sem atualizar contagens às cegas.
3. Corrigir o `ON CONFLICT` do bootstrap e a fixture do Administrador A.
4. Reexecutar replay integral e todos os pgTAP no mesmo SHA candidato.
5. Delimitar o diff com a main antes de abrir PR: a divergência atual impede merge direto. Preservar histórico; sem force push ou rebase destrutivo.
6. Revisar rollback antes de qualquer aplicação hospedada.

**Produção:** nenhuma migration foi aplicada ao Supabase hospedado. Nenhum dado comercial do Empório foi importado.  
**Continuidade:** `PAPELEMI-R14.2B-PGTAP-SECURITY-AND-BOOTSTRAP-FIX-20261211`.

---

## Registro histórico — 2026-12-02


Frente: R14.1 — Fundação Multiloja  
Escopo: backend e banco de dados exclusivamente.

## Identificação Git

- Repositório: `hrq16000-a11y/papelemi-2026`
- Branch: `backend/r14-1-multistore-foundation`
- Base explicitamente solicitada: `f0ee8c3c8867213f92d0c1bbfa1b6bbf7111eed2`
- Commit de implementação R14.1: `e438c1e801da096ab99deb82db1c7fc27307439e`
- Mensagem: `R14.1: foundation multistore - UUID registry, memberships, auth helpers, RLS boundary, tests`

### Reconciliação da base

Na consulta ao GitHub em 2026-12-02, a PR #33 estava aberta e seu HEAD atual era `900e8d168e15f762b477707f70640ecdf88c4d67`, um commit à frente da base indicada. A base solicitada `f0ee8c3c8867213f92d0c1bbfa1b6bbf7111eed2` é o merge-base e foi usada literalmente para criar a branch. O commit posterior da PR #33 não foi incorporado. PR #33, PR #34 e `main` não foram modificadas.

## Feito

Cinco arquivos SQL foram versionados em `supabase/migrations/`, com conteúdo transcrito do artefato aprovado nesta conversa:

1. `20261202120000_add_store_uuid_registry.sql`
2. `20261202120100_tenantize_engine_memberships.sql`
3. `20261202120200_tenant_auth_helpers.sql`
4. `20261202120300_tenant_rls_boundary.sql`
5. `20261202120400_tenantize_seed_and_tests.sql`

O inventário estático da base contém 151 tabelas no schema `papelemi_engine`. A lista do arquivo RLS contém 140 nomes distintos presentes no inventário; 11 tabelas ficaram fora da lista e precisam permanecer explicitamente classificadas como globais.

## Em andamento

- Revisão estática de compatibilidade das migrations com o schema existente.
- Preparação do replay local e da homologação pgTAP.

## Pendente

- Replay integral em Supabase local.
- Execução e evidência dos testes pgTAP.
- Relatório pós-replay com contagem de tabelas, políticas, funções e triggers.
- Revisão de rollback por migration.
- Aplicação no Supabase hospedado: não autorizada nesta rodada e não executada.

## Bloqueios e riscos identificados antes do replay

1. **Arquivo 5 é fixture de teste, não migration operacional.** Está no diretório de migrations, exige a configuração de sessão `app.r14_test_mode=on`, cria dados sintéticos e termina com `ROLLBACK`. O fluxo normal de replay não define esse GUC. Não executar o replay nem aplicar migrations enquanto esse arquivo não for separado do fluxo de migrations ou convertido em artefato de teste seguro.
2. **Reutilização de slug ainda não está implementada no contrato do engine.** O schema de origem possui unicidade global em `products.slug`, `categories.slug`, `tags.slug`, `occasions.slug` e `segments.slug`; a matriz exige permitir slug igual em lojas diferentes. A migration R14.1 atual não converte essas chaves para unicidade composta com `store_id`.
3. **O teste de slug não comprova reutilização.** A asserção atual apenas verifica que o Admin B não lê o produto da Loja A por slug; não tenta criar/consultar um produto da Loja B com o mesmo slug.
4. **O teste de pedidos pode ser vacuoso.** O seed sintético só clona pedido se existir pedido de origem na Loja A. O estado DB-R3 documentado para a PapeLemi registra zero pedidos; nesse cenário, nenhum pedido B é criado e a asserção de isolamento não comprova o caso.
5. **Escritas existentes precisam ser auditadas.** A migration 4 torna `store_id` obrigatório em 140 tabelas. Funções e triggers que inserem nessas tabelas sem preencher `store_id` podem falhar após a aplicação. A revisão de todos os callsites ainda não foi concluída.
6. **Compatibilidade de `public.user_roles`.** A migration 2 revoga DML inclusive de `service_role`. Dependências legadas precisam ser verificadas antes do replay.
7. **Replay local não foi possível neste ambiente.** Não há `psql`, Supabase CLI ou Docker disponíveis no runtime utilizado nesta execução. Nenhum resultado de replay ou pgTAP é declarado.

## Preservação

- Nenhum DDL foi aplicado ao Supabase hospedado.
- Nenhum dado comercial foi alterado.
- Nenhuma alteração frontend foi realizada.
- PR #33, PR #34 e `main` permanecem intocadas.
- O conteúdo SQL foi versionado sem afirmar homologação ou prontidão para produção.

## Próxima ação executável — R14.2

1. Separar fixture/pgTAP do fluxo de migrations.
2. Corrigir a fixture para criar pedido B independentemente da existência de pedido real A.
3. Converter chaves naturais globais relevantes em chaves tenant-scoped, incluindo o caso de slug.
4. Auditar funções e triggers que escrevem nas 140 tabelas e garantir preenchimento de `store_id`.
5. Validar os privilégios e dependências de `public.user_roles`.
6. Executar replay local integral e pgTAP; registrar evidências antes de qualquer aplicação hospedada.

Código de continuidade: `PAPELEMI-R14.2-STORE-SCOPED-CONSTRAINTS-AND-LOCAL-REPLAY-20261202`.
