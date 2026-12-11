# PapeLemi — checkpoint técnico R14.2

**Atualização:** 2026-12-11  
**Código de continuidade:** PAPELEMI-R14.2B-PGTAP-SECURITY-AND-BOOTSTRAP-FIX-20261211  
**Branch:** backend/r14-1-multistore-foundation

## Estado executivo

A fundação multiloja R14.1 e as correções R14.2 estão versionadas. O CI conseguiu executar o replay das migrations em Supabase local. Testes unitários, lint direcionado e TypeScript passaram. A suíte pgTAP falhou; portanto, a homologação do banco ainda não está concluída.

Não houve aplicação no Supabase hospedado.

## Referências verificadas

- HEAD de código validado no CI #284: 60681bb09a3565c5af8d10175ad2fa889fc97af0
- Commit deste checkpoint documental: 6a01e0e27e1039a0eed472f0459e8a94abee474c
- CI do commit documental: [Run #291](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/48706017913), enfileirado após o registro; sem resultado no momento da atualização.
- Main consultada: 74798fa131360e6ed388f538359e150a1e619578
- Merge-base: f29417de4ead641d0b2b275535a963208b2360a3
- Comparação GitHub: 171 commits à frente e 16 atrás; retorno de arquivos atingiu o limite de 300 entradas.
- Nenhuma PR aberta foi identificada com origem direta nesta branch.
- Último CI encontrado: [PapeLemi quality gates #284](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/46810678701), SHA 60681bb, concluído em 2026-12-02 com falha no job de contratos de banco.
- Não foi encontrada execução posterior para esta branch.

## O que foi implementado

- Registro UUID canônico para lojas.
- Memberships por loja, helpers de autenticação e fronteira RLS.
- Chaves tenant-scoped e FKs compostas.
- Inventário de mídia, aprovações de segurança do catálogo e rate limit de frete com escopo por loja.
- Bootstrap sem identidade sintética: promoção automática somente quando há exatamente um administrador real.
- Backfill de store_id com desativação temporária apenas dos triggers de usuário nas tabelas envolvidas, seguida de reativação.
- Correções de delimitadores SQL e remoção de definição duplicada e sem escopo por loja da função de heartbeat.
- Fixture multiloja mantida em supabase/tests; a migration 20261202120400 é um stub sem seed/teste executável.

Migrations R14.1/R14.2 versionadas:
- 20261202120000_add_store_uuid_registry.sql
- 20261202120100_tenantize_engine_memberships.sql
- 20261202120200_tenant_auth_helpers.sql
- 20261202120300_tenant_rls_boundary.sql
- 20261202120400_tenantize_seed_and_tests.sql
- 20261202120500_tenant_scoped_constraints_and_write_compatibility.sql

## Evidência do CI #284

- Testes, lint direcionado e TypeScript: aprovados.
- Supabase local: iniciado.
- Replay de migrations via db reset local: aprovado; o log confirma aplicação das migrations R14 até 20261202120500.
- Testes pgTAP: reprovados.
- Reconstrução local do schema Empório: ignorada pela condição do workflow.

### Falhas de banco

**db_r3_security_contract.test.sql — 36/41**

Falharam os testes 14, 15, 30, 32 e 35: search_path de funções SECURITY DEFINER, grants de execução dessas RPCs, leitura do próprio support thread, leitura de mensagens do próprio thread e leitura autenticada do catálogo publicado.

**papelemi_engine_schema.test.sql — 37/42**

Falharam os testes 3, 4, 5, 8 e 10: contagens de funções, triggers, políticas RLS, índices explícitos e search_path das funções SECURITY DEFINER.

**papelemi_engine_admin_bootstrap.test.sql**

Execução interrompida na linha 35: não existe constraint ou índice único compatível com o alvo ON CONFLICT. O relatório registra 3/6 subtestes.

**papelemi_engine_multistore.test.sql**

Execução interrompida na linha 194: Administrador A não encontrado. Nenhum teste pgTAP foi contabilizado nessa fixture.

## Pendências

1. Investigar os cinco contratos de segurança, revisando RLS, grants, contexto da loja e search_path. Não abrir permissões globalmente para fazer os testes passarem.
2. Reconciliar o baseline de funções, triggers, políticas e índices com o inventário da candidata. Não alterar contagens esperadas sem classificar cada diferença.
3. Corrigir o alvo ON CONFLICT do teste de bootstrap com uma constraint realmente existente.
4. Corrigir a fixture multiloja para criar uma identidade A válida no ambiente local e comprovar isolamento A/B.
5. Reexecutar replay integral e pgTAP em novo SHA.
6. Revisar rollback e dependências do frontend.
7. Delimitar o delta em relação à main antes de abrir PR. A divergência atual é ampla demais para merge direto. Preservar histórico publicado; não usar force push nem rebase destrutivo.

## Limites de produção

- Nenhuma migration foi aplicada ao Supabase hospedado.
- O replay ocorreu somente no Supabase local do GitHub Actions.
- Nenhum dado comercial, cliente, pedido ou mídia do Empório foi importado.
- Não iniciar operação hospedada até replay e pgTAP aprovados, rollback revisado e gate explícito de aplicação.

## Critério de encerramento

R14.2 só será concluída quando replay, todos os testes pgTAP, isolamento entre lojas, baseline do schema, rollback e diff de integração estiverem aprovados no mesmo SHA candidato.
