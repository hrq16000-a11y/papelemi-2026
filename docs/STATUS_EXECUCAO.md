# PapeLemi — Status de execução e reconciliação do banco

**Data:** 01/12/2026  
**Repositório:** hrq16000-a11y/papelemi-2026  
**Frente independente:** banco de dados / motor Empório  
**Base desta documentação:** main em 74798fa131360e6ed388f538359e150a1e619578  
**Supabase dedicado:** gpdpfoxpbferjwbppcmb (sa-east-1, PostgreSQL 17.12)

> Esta frente é independente da implementação visual e do checkout em andamento na PR #13. O trabalho desta rodada foi somente leitura, comparação de fontes e documentação. Nenhuma escrita foi feita no Supabase hospedado; nenhum dado, segredo ou arquivo comercial do Empório foi importado.

## 1. Estado real do Supabase PapeLemi

Consulta direta e read-only ao projeto gpdpfoxpbferjwbppcmb:

| Item | Estado observado |
|---|---|
| Projeto | ACTIVE_HEALTHY |
| PostgreSQL | 17.12 |
| Schemas de aplicação | somente public |
| papelemi_engine | ainda não existe |
| Tabelas em public | 15 |
| RLS | habilitado nas 15 tabelas |
| Políticas RLS | 30 |
| Tabela public | Linhas atuais |
|---|---:|
| categories | 4 |
| products | 8 |
| curated_phrases | 10 |
| shipping_providers | 1 |
| shipping_settings | 1 |
| stores | 1 |
| user_roles | 1 |
| coupons | 0 |
| customers | 0 |
| order_items | 0 |
| orders | 0 |
| shipping_audit_logs | 0 |
| shipping_quote_cache | 0 |
| shipping_quote_rate_limits | 0 |
| shipping_rules | 0 |
| Buckets Storage | 0 |
| Edge Functions implantadas | 0 |
| Migrations remotas | 10 |

### 1.1 Tabelas privadas

As tabelas abaixo têm RLS habilitado, nenhuma policy e privilégios concedidos somente a service_role:

- customers
- order_items
- orders
- shipping_providers
- shipping_quote_cache
- shipping_quote_rate_limits
- stores

Este é um bloqueio por padrão para dados privados do servidor. Não abrir essas tabelas a anon ou authenticated para eliminar o aviso INFO do advisor.

As demais tabelas têm policies específicas para catálogo público ou administração. O projeto também apresenta o aviso WARN de proteção contra senhas vazadas desabilitada. Nenhuma configuração foi alterada nesta auditoria.

### 1.2 Contrato atual de pedidos

public.orders ainda utiliza snapshots JSONB para endereço e itens, com status textual e mp_payment_id legado. Não foram encontradas colunas order_code, payment_status, payment_method, paid_at ou shipping_snapshot nesse schema hospedado.

A migration de Order 360 e o motor operacional importado ainda não estão aplicados no projeto hospedado.

### 1.3 Extensões e Storage

pg_cron, pg_net, pg_trgm e unaccent estão disponíveis no PostgreSQL, mas ainda não instaladas. O bucket product-images também não existe.

A migration candidata do motor solicita essas extensões e prevê criar o bucket vazio, preservando a configuração existente caso já exista.

### 1.4 Schema hospedado versus contrato do código candidato

A introspecção de information_schema confirmou:
- public.categories tem somente slug, name, description, image, sort e store_key. Não possui active nem archived_at.
- public.products possui published, mas não possui archived_at.
- public.orders não possui order_code, payment_status, payment_method, paid_at, tracking_code ou tracking_url.

As migrations 20261125220000 e 20261125223000 da branch candidata adicionam esses campos e tabelas de operações Order 360 e ciclo de vida do catálogo. Elas ainda não constam no histórico remoto.

Consequência: não publicar o código candidato que dependa desses contratos antes de reconciliar e aplicar, de forma controlada, as migrations correspondentes. O CI local da PR #13 não substitui essa implantação hospedada.

## 2. Divergência entre histórico remoto e Git

### 2.1 Histórico efetivamente aplicado no Supabase

As dez versões observadas são:

1. 20261125075644 — create_papelemi_order_request_tables
2. 20261125080520 — create_papelemi_shop_schema
3. 20261125080558 — seed_papelemi_original_catalog
4. 20261125080624 — add_store_order_privacy_and_store_scope
5. 20261125081940 — tighten_storefront_rls_and_role_checks
6. 20261125082207 — restrict_order_table_to_server_role
7. 20261125213419 — add_store_scoped_crm_and_order_items
8. 20261125214907 — add_store_scoped_shipping_engine
9. 20261125215858 — add_store_lookup_indexes
10. 20261125215901 — lock_shipping_provider_credentials

### 2.2 Divergência encontrada

O histórico remoto contém 20261125082207, mas os trees atuais de main e das branches PR #8, #12, #13 e #15 não contêm esse arquivo.

O Git contém 20261125082500_restrict_order_table_to_server_role.sql no lugar daquela versão.

O conteúdo conhecido da versão 082500 revoga privilégios de anon/authenticated em public.orders, concede acesso ao service_role e remove policies antigas. Não foi possível comparar o SQL histórico remoto 082207 com o arquivo Git porque o arquivo 082207 não está versionado nos trees examinados.

**Bloqueio:** reconciliar a origem e o conteúdo da versão 082207 antes de executar qualquer sincronização de migrations. Não assumir que versões diferentes são equivalentes apenas pelo nome.

### 2.3 Migrations candidatas ainda ausentes do histórico remoto

A branch da PR #13 contém, além das dez versões-base, as seguintes migrations ainda não aplicadas ao projeto hospedado:

- 20261125220000 — operações Order 360
- 20261125223000 — ciclo de vida do catálogo
- 20261126000000 — criação do schema papelemi_engine
- 20261126001000 — replay do schema operacional Empório
- 20261126010000 — bootstrap do administrador PapeLemi
- 20261126015000 — extensão do contrato de storefront e rate limit
- 20261126020000 — cópia dos dados próprios PapeLemi para o motor

A main consultada possui apenas seis arquivos de migration. A branch PR #13 possui 17. Não aplicar migrations cegamente nem corrigir o histórico remoto por tentativa.

## 3. Reconstrução do schema Empório

**Origem:** hrq16000-a11y/emporiolelecute-2026  
**Commit-fonte fixado:** d01d843c266b5a32d03af22eeaac6eda4a7fcf0f

A reconstrução versionada usa:

- 199 migrations SQL Supabase;
- 15 migrations SQL Drizzle;
- 144 tabelas do replay Supabase;
- 6 tabelas complementares Drizzle;
- 150 tabelas no total;
- 88 funções;
- 95 triggers;
- 246 policies RLS;
- 309 índices explícitos;
- 4 views convencionais e 1 materialized view.

A contagem de 150 tabelas foi conferida contra o arquivo types.ts do commit-fonte. O inventário antigo que registra 155 tabelas está desatualizado e precisa ser corrigido na próxima revisão documental.

O types.ts lista cinco views. A diferença em relação às quatro views convencionais da documentação é a materialized view admin_audit_timeline.

O motor importado também possui 54 Edge Functions em 75 arquivos. Elas estão versionadas no projeto, mas o projeto Supabase PapeLemi consultado não possui Edge Functions implantadas.

### 3.1 Limite da evidência de origem

O Supabase hospedado do Empório, referência xfqffqxqiuqauefrrcxn, não está disponível nas conexões atuais. O schema foi reconstruído a partir das migrations versionadas, e não por introspecção do banco hospedado.

O backup mencionado na documentação anterior não teve seus bytes liberados para inspeção/restauração.

Portanto:
- a estrutura de código e migrations foi reproduzida localmente;
- a equivalência com o banco hospedado original ainda não foi comprovada;
- não houve leitura ou escrita no banco do Empório;
- nenhum dado comercial, usuário, pagamento, mídia ou segredo do Empório foi importado.

## 4. Integração atual: motor Empório e extensão PapeLemi

O banco hospedado continua com o schema public. A migration candidata cria papelemi_engine como cópia isolada do schema operacional Empório e copia para lá os dados próprios da PapeLemi.

A cópia inicial não equivale a sincronização contínua: não há trigger/outbox que mantenha public e papelemi_engine sincronizados após o seed. Portanto, public não deve continuar sendo fonte de verdade para os módulos que já foram cortados para o engine.

### 4.1 Caminho principal ativo

A rota src/routes/admin.tsx carrega EmporioAdminApp. O cliente src/emp-orio/integrations/supabase/client.ts intercepta .from() e .rpc() e direciona essas operações para papelemi_engine.

As páginas administrativas principais usam esse proxy:
- AdminProducts / useProducts;
- AdminOrders;
- AdminCustomers;
- AdminCoupons / useCoupons;
- AdminShipping / useShippingAdmin.

O storefront getCatalogFromDatabase/getPublishedProductFromDatabase, a cotação buildOrderQuote, a validação de cupom, createOrder, getOrderStatus e shippingQuote também consultam papelemi_engine.

**Resultado:** o caminho principal do clone Empório já está desenhado para usar uma única fonte operacional, o engine. O bloqueio atual é que esse schema ainda não existe no Supabase hospedado.

### 4.2 Extensões PapeLemi e endpoints legados

O schema public permanece necessário para dados próprios da PapeLemi, como curated_phrases, que não faz parte do snapshot Empório. getCuratedPhrases/listAdminPhrases ainda consultam public. Isso pode permanecer como extensão específica, desde que documentado.

Também permanecem em src/lib/shop.functions.ts endpoints legados que consultam public para produtos, categorias, pedidos, clientes, cupons e configurações de frete. Componentes como src/components/admin/EmporioOrdersPanel.tsx e ShippingAdminPanel.tsx chamam parte desses endpoints.

Esses componentes não fazem parte da rota principal /admin, que carrega o EmporioAdminApp. Ainda assim, antes de declarar a migração concluída, confirmar que nenhum fluxo ativo, rota secundária ou fallback usa os endpoints legados. Se forem utilizados após o corte, poderão gravar em public enquanto o storefront/checkout lê papelemi_engine.

### 4.3 Cutover e seed

A migration 20261126020000 copia dados existentes de public para papelemi_engine com operações de seed. Não cria sincronização bidirecional ou contínua.

O seed contempla dez grupos/tabelas: categories, products, customers, coupons, shipping_settings, shipping_providers, shipping_rules, shipping_audit_logs, orders e order_items. A migration usa ON CONFLICT DO NOTHING, portanto é uma cópia inicial idempotente, não uma atualização posterior dos registros já existentes.

Com os counts exatos consultados no banco hospedado, o conjunto atual a preservar é: 4 categorias, 8 produtos, 1 provedor de frete, 1 configuração de frete, 1 registro de loja, 1 papel administrativo e 10 frases curadas. Não há clientes, pedidos, itens, cupons, regras ou logs de frete.

curated_phrases e stores não são copiados para papelemi_engine. As frases permanecem como extensão public da PapeLemi. O papel administrativo é copiado separadamente pela migration-base usando a identidade Auth já existente; não cria usuário Auth novo. Nenhum objeto binário de Storage é copiado.

Após o cutover:
- os módulos operacionais ativos devem gravar e ler papelemi_engine;
- dados PapeLemi-only, como curated_phrases, podem permanecer em public por decisão explícita;
- endpoints legados que gravam em public devem ser removidos, adaptados ao engine ou formalmente mantidos fora do fluxo principal;
- não manter duas fontes de verdade para preço, estoque, cupons, frete, pedidos ou clientes.

## 5. Isolamento futuro Empório + PapeLemi

O schema público atual da PapeLemi possui store_key. A cópia papelemi_engine, entretanto, é uma reprodução isolada do schema original Empório e ainda não está integralmente reconciliada com o modelo multi-tenant.

A documentação de replicação já registra que cada módulo importado precisa receber store_key, RLS e consultas server-side antes de ser considerado integrado a um banco compartilhado.

Consequência: o estado atual pode ser preparado como motor isolado da PapeLemi, mas ainda não autoriza mover o Empório para o mesmo projeto e afirmar isolamento completo.

Antes de o Empório usar o banco dedicado PapeLemi, definir e validar uma estratégia explícita:
- schema isolado por loja; ou
- tabelas compartilhadas com store_key, chaves compostas, RLS e funções com escopo obrigatório.

Catálogo, clientes, pedidos, pagamentos, cupons, estoque, arquivos, auditoria e credenciais devem permanecer separados. A decisão precisa cobrir tabelas, views, RPCs, triggers, Storage, Edge Functions, cron e segredos.

## 6. Evidências da PR #13 — sem alteração no banco hospedado

PR #13: feat(engine): replicate Emporio operational system in PapeLemi  
Branch: feat/catalog-admin-parity-01-20261125  
HEAD observado: a2917faf54ff2c39d2f2dc2e84dd70e152614283  
Base: feat/papelemi-consolidated-admin-checkout-01-20261125

CI 45768416997 concluído com sucesso:
- replay local das 17 migrations candidatas;
- 42 verificações SQL do contrato do motor;
- 28 verificações estruturais do validador;
- 39 testes unitários em 9 arquivos;
- TypeScript aprovado;
- lint sem erros e com um aviso de Fast Refresh.

A etapa de reconstrução do Empório local foi marcada como skipped nesse workflow. O CI comprova o replay do conjunto candidato da PapeLemi, não o estado do banco hospedado do Empório nem a aplicação das migrations em Production.

A PR #13 permanece Draft. Ela depende da cadeia PR #8 → PR #12 → PR #13. PR #15 depende da PR #13 e PR #16 depende da PR #15. PR #14 foi encerrada como superseded.

Esta frente documental não altera nem substitui essas branches.

## 7. Governança desta frente

- Branch independente: docs/db-parity-audit-20261201.
- Base: main 74798fa131360e6ed388f538359e150a1e619578.
- Escopo: somente inventário, reconciliação, documentação e planejamento do banco.
- Nenhum DDL, DML, migration, seed ou alteração de RLS executado no Supabase hospedado.
- Nenhum merge em main, deploy, alteração de DNS, secret ou credencial.
- Não modificar branches/PRs #8, #12, #13, #15 ou #16.
- Respeitar AGENTS.md: não editar manualmente supabase/migrations/ ou drizzle/; o projeto orienta alterações de schema pelo fluxo Lovable gerenciado.
- Não provisionar branch Supabase paga sem confirmação de custo.
- Não copiar dados comerciais da Empório.

## 8. Próximas micro-rodadas

### DB-R2 — Reconciliar o contrato e o histórico
1. Recuperar a origem do migration version 082207 e comparar com 082500.
2. Confirmar o conjunto de migrations aplicado e pendente.
3. Revisar o contrato de public.orders, Order 360 e catálogo lifecycle.
4. Confirmar os grants, RLS e funções do motor importado.

### DB-R3 — Homologar a integração isolada
1. Reproduzir o schema completo em ambiente local isolado.
2. Validar contagens de tabelas, funções, triggers, policies, índices e views.
3. Executar seed sintético da PapeLemi e comparar contagens.
4. Verificar catálogo, pedidos, itens, personalizações, frete, cupons, pagamentos e auditoria.
5. Confirmar o Exposed schemas e os grants da Data API antes de qualquer ativação hospedada.

### DB-R4 — Preparar a implantação hospedada
Somente após backup verificável, plano de rollback, revisão final das migrations e autorização explícita:
1. Aplicar o schema ao projeto Supabase PapeLemi.
2. Validar objetos e dados por consultas read-only.
3. Homologar Storage, Edge Functions, Auth, RLS e operações administrativas.
4. Confirmar que a vitrine e o painel usam a mesma fonte de verdade.

### DB-R5 — Preparar a entrada futura do Empório
Desenhar e homologar a estratégia multi-tenant completa antes de mover o Empório para o banco dedicado. Não considerar concluído apenas porque os dois projetos usam o mesmo PostgreSQL.

## 9. Critério de conclusão

O banco só será considerado operacionalmente integrado quando:
- o schema hospedado estiver presente e compatível com o contrato do código;
- catálogo e painel tiverem fonte de verdade única;
- pedidos, itens, clientes, cupons, frete e pagamentos estiverem persistidos no mesmo motor;
- RLS, grants, RPCs, Auth, Storage e Edge Functions estiverem homologados;
- a operação administrativa estiver autorizada no servidor;
- dados da PapeLemi permanecerem isolados;
- a paridade com o banco hospedado Empório estiver comprovada ou suas diferenças estiverem formalmente documentadas;
- backup e rollback forem verificáveis.

**Estado final desta rodada:** auditoria read-only concluída e documentada. O Supabase hospedado permanece intacto. A PR #13 continua sendo a implementação candidata, ainda sem aplicação das migrations no projeto hospedado.


## 10. Revisão estática de RPCs SECURITY DEFINER e telemetria

Foi feita uma leitura estática da migration candidata 20261126000000 e do complemento Drizzle 20261126001000. Nenhuma alteração foi executada.

### 10.1 RPCs com grants que precisam de revisão

O snapshot contém 66 funções SECURITY DEFINER. A maioria possui verificações de administrador, é trigger ou tem execução restrita ao service_role. A revisão encontrou funções não-trigger com execução concedida a authenticated sem uma verificação explícita de auth.uid()/JWT no corpo:

- cleanup_pdp_badge_events(): apaga eventos antigos de badge; não recebe parâmetros e não verifica administrador. Deve ser restrita a service_role ou protegida por autorização explícita.
- mark_visitor_as_lead(uuid,text): promove um visitante informado pelo identificador; não verifica administrador. O chamador encontrado é a Edge Function track-visit, que usa service_role. O grant a authenticated é desnecessário para esse caminho e deve ser revisado.
- has_role(uuid,app_role): revela se qualquer user_id informado possui determinado papel. É usada por policies RLS, mas também tem grant direto a authenticated. Avaliar limitação de consulta ao próprio usuário/admin sem quebrar a avaliação das policies.
- log_search, track_heartbeat, track_pageview e track_pdp_funnel_batch: funções de telemetria sem auth.uid() no corpo. Possuem validações/circuit breakers próprios, mas os chamadores, limites, consentimento e rate limit devem ser homologados.

As funções de trigger foram excluídas da lista acima porque não são RPCs comuns invocáveis diretamente. A lista é uma revisão estática de privilégios, não uma exploração ou confirmação de acesso indevido no ambiente hospedado.

### 10.2 Divergência funcional confirmada: funil público

O arquivo src/emp-orio/lib/analytics.ts envia track_pdp_funnel_batch diretamente do navegador para /rest/v1/rpc/track_pdp_funnel_batch, usando VITE_SUPABASE_PUBLISHABLE_KEY.

Sem sessão autenticada, esse request usa o papel anon. A migration candidata revoga o acesso PUBLIC/anon e concede EXECUTE somente a authenticated e service_role.

Resultado esperado: o envio do funil para visitantes anônimos será negado pela Data API. Não corrigir concedendo anon sem proteção. A solução recomendada é encaminhar o batch por Edge Function server-side, com consentimento, validação de payload e rate limit por IP/sessão, ou desenhar uma RPC anon estritamente limitada e testada.

A Edge Function track-visit já usa createEngineClient e SUPABASE_SERVICE_ROLE_KEY para chamar mark_visitor_as_lead, track_pageview e track_heartbeat. Ela valida a posse do visitor_id antes de executar as operações. Entretanto, o projeto Supabase hospedado PapeLemi continua sem Edge Functions implantadas.

### 10.3 Privilégios padrão para objetos futuros

A migration-base define:

- GRANT ALL ON FUNCTIONS para authenticated;
- GRANT ALL ON TABLES para authenticated;
- GRANT ALL ON SEQUENCES para authenticated.

No final, os privilégios padrão são revogados de anon, mas não de authenticated. Isso significa que objetos futuros criados por postgres nesse schema podem herdar privilégios amplos para authenticated.

As tabelas atuais têm RLS e grants explícitos, e as funções complementares da migration Drizzle tratam seus privilégios individualmente. Ainda assim, a política de privilégios padrão é permissiva para um motor administrativo e deve ser revisada antes de Production.

O teste pgTAP atual verifica a ausência de default privileges para anon, mas não verifica a ausência de privilégios padrão amplos para authenticated. Incluir teste específico e definir allowlist de grants antes da aplicação hospedada.

### 10.4 Hardening já presente na candidata

- claim_support_thread: revoga PUBLIC, anon e authenticated; concede somente service_role.
- admin_search_preview_rank e preview_search_boost: verificam has_role(auth.uid(),'admin').
- create_order_with_items: o complemento Drizzle substitui a versão SECURITY DEFINER do snapshot por SECURITY INVOKER, com EXECUTE somente para service_role.
- consume_shipping_quote_rate_limit: SECURITY INVOKER, com EXECUTE somente para service_role.

Esses pontos foram validados no replay local da PR #13. O próximo gate precisa ampliar a cobertura para todas as RPCs relevantes e para os privilégios padrão.

### 10.5 Prioridade para DB-R2

1. Restringir cleanup_pdp_badge_events e mark_visitor_as_lead a service_role ou autorização administrativa explícita.
2. Resolver o caminho anônimo de track_pdp_funnel_batch sem abrir escrita direta nas tabelas de telemetria.
3. Rever has_role e os endpoints de telemetria.
4. Revisar ALTER DEFAULT PRIVILEGES para authenticated e adicionar assertions pgTAP.
5. Reexecutar replay local, contratos SQL e smoke de Edge Functions antes de qualquer escrita no Supabase hospedado.


## 11. Reconciliação aditiva do drift 082207 × 082500

**Código:** PAPELEMI-DB-R2-ORDERS-DRIFT-20261201  
**Escopo:** somente normalização dos privilégios de public.orders e public.order_items.  
**Migration proposta:** 20261201120000_reconcile_orders_service_role_only.sql  
**Estado desta etapa:** diagnóstico read-only concluído; migration gerenciada pelo Lovable pendente.

### 11.1 Evidência do histórico

Consulta atual ao histórico remoto Supabase retorna a versão:

- 20261125082207 — restrict_order_table_to_server_role

O arquivo 20261125082207_restrict_order_table_to_server_role.sql não existe na main nem possui histórico de commits encontrado no GitHub para esse caminho. O histórico de migrations do Supabase armazena versão e nome, não o SQL original; portanto, o conteúdo exato do SQL remoto 082207 não foi recuperado.

A main contém 20261125082500_restrict_order_table_to_server_role.sql. Seu histórico Git aponta para o commit 1193ce22ad1a1b2765fc2d8a95163db35b4487f0, de 25/11/2026 08:23:38Z. O arquivo:
- revoga privilégios de anon e authenticated em public.orders;
- concede SELECT, INSERT, UPDATE e DELETE a service_role;
- remove duas policies conhecidas: "Admins veem pedidos" e "Admins atualizam pedidos";
- não trata public.order_items;
- não concede explicitamente TRUNCATE, REFERENCES e TRIGGER.

Não reescrever, renomear ou apagar nenhum dos dois registros históricos. Não criar uma migration retroativa com o mesmo timestamp.

### 11.2 Estado real do banco hospedado — consulta read-only

Projeto: gpdpfoxpbferjwbppcmb.

Resultado para public.orders e public.order_items:

| Verificação | orders | order_items |
|---|---|---|
| Tabela existe | Sim | Sim |
| Proprietário | postgres | postgres |
| RLS habilitado | Sim | Sim |
| FORCE ROW LEVEL SECURITY | Não | Não |
| Policies RLS | Nenhuma | Nenhuma |
| ACL grantees | postgres, service_role | postgres, service_role |
| anon tem privilégios | Não | Não |
| authenticated tem privilégios | Não | Não |
| service_role tem privilégios | Sim | Sim |

A introspecção de information_schema.role_table_grants encontrou para service_role as sete permissões de tabela: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES e TRIGGER. Nenhuma permissão de tabela foi encontrada para anon ou authenticated.

has_table_privilege confirmou:
- anon: sem SELECT/INSERT em orders e sem SELECT em order_items;
- authenticated: sem SELECT/INSERT em orders e sem SELECT em order_items;
- service_role: SELECT/INSERT em orders e SELECT em order_items permitidos.

Não existem sequences pertencentes às colunas de orders/order_items; as chaves usam UUID com gen_random_uuid(). Não há grant de sequence a acrescentar nesta normalização.

**Conclusão:** o estado remoto atual já satisfaz o objetivo de acesso restrito às roles de API anon/authenticated, tanto em orders como em order_items. A nova migration é uma normalização aditiva e idempotente para codificar esse contrato explicitamente, não uma correção de uma exposição atualmente detectada.

### 11.3 Contrato exigido para a nova migration

A migration deve ser gerada pelo fluxo gerenciado de schema do Lovable, conforme AGENTS.md. Não criar ou editar manualmente arquivos em supabase/migrations/ ou drizzle/.

Nome proposto: 20261201120000_reconcile_orders_service_role_only.

Estado final obrigatório:
1. Confirmar explicitamente que public.orders e public.order_items existem; se alguma faltar, falhar com mensagem clara.
2. Revogar ALL de PUBLIC, anon e authenticated nas duas tabelas. Incluir PUBLIC é necessário para impedir privilégios herdados por anon/authenticated.
3. Conceder ALL PRIVILEGES a service_role nas duas tabelas.
4. Garantir ENABLE ROW LEVEL SECURITY nas duas tabelas. Não usar FORCE ROW LEVEL SECURITY nesta tarefa.
5. Remover dinamicamente somente policies de orders/order_items destinadas a PUBLIC, anon ou authenticated, usando pg_policies e identificadores escapados com format('%I'). Não inventar nomes e não remover policies destinadas exclusivamente a service_role.
6. Ser idempotente e não alterar registros, constraints, dados, owners, colunas ou outras tabelas.
7. Não usar DROP TABLE, TRUNCATE, DELETE, UPDATE ou INSERT.
8. Acrescentar assertions/testes que confirmem: anon=false, authenticated=false, service_role=true para os privilégios relevantes; RLS habilitado; nenhuma policy para PUBLIC/anon/authenticated.
9. Manter o proprietário postgres e os privilégios administrativos inerentes ao owner. O contrato "somente service_role" refere-se às roles de API da aplicação, não à remoção do proprietário ou superuser.

A migração não deve assumir que o SQL 082207 e o 082500 são idênticos. O estado final será garantido novamente, sem inferir o conteúdo histórico ausente.

### 11.4 Limites de execução e segurança

- Nenhuma escrita foi executada no Supabase hospedado nesta etapa.
- Nenhuma migration foi aplicada.
- Nenhum arquivo em supabase/migrations/ ou drizzle/ foi editado manualmente.
- Nenhuma branch, PR ou histórico publicado foi reescrito.
- Nenhuma policy foi removida no banco hospedado.
- A conexão de automação Lovable não respondeu nesta sessão; não foi possível solicitar ao agente a geração gerenciada da migration.
- O projeto Lovable identificado no histórico do usuário é 823eb0e0-f279-48fa-bea8-45a106062765; a tentativa de leitura do projeto e de envio da tarefa falhou antes de qualquer edição.

### 11.5 Próxima ação — Lovable gerenciado

Enviar ao projeto Lovable identificado a tarefa unitária descrita em 11.3. O Lovable deve:
- ler AGENTS.md;
- verificar o schema local e as migrations existentes;
- gerar a nova migration por seu fluxo gerenciado;
- apresentar diff e commit;
- não aplicar a migration no Supabase hospedado;
- não fazer merge, deploy ou publicação.

Após a geração, revisar o diff e validar a migration em ambiente local isolado. Somente então decidir sobre a aplicação no Supabase hospedado.

**Estado final desta reconciliação:** drift histórico documentado; estado de segurança atual do banco confirmado como correto; normalização aditiva especificada; geração da migration permanece pendente do fluxo gerenciado Lovable.


### 11.6 Tentativa após aprovação explícita — 01/12/2026

A aprovação explícita do responsável foi recebida para gerar a migration pelo fluxo gerenciado Lovable, mantendo as restrições de não aplicar no Supabase hospedado, não fazer merge e não publicar.

Tentativa de execução:
- O projeto correto foi confirmado como PapeLemi, Lovable ID 823eb0e0-f279-48fa-bea8-45a106062765, conectado ao repositório PapeLemi.
- As chamadas de leitura do projeto e de envio da tarefa ao agente Lovable retornaram falha interna da integração antes de iniciar a edição.
- A aba do editor Lovable consta no navegador conectado, mas a leitura dessa página foi bloqueada pela política de segurança do navegador; nenhuma tentativa de contornar o bloqueio foi realizada.
- Não há message_id, edit_id, commit_sha, diff ou migration gerada que possa ser atribuída ao Lovable nesta tentativa.

**Resultado:** execução aprovada, mas bloqueada tecnicamente pela indisponibilidade da integração Lovable. Nenhum crédito/Max Mode foi solicitado por esta tentativa; nenhuma alteração de schema ou de banco foi realizada. A migration continua pendente. Retomar diretamente no envio da tarefa ao projeto Lovable quando a integração estiver disponível, sem repetir a auditoria read-only já documentada.


## 12. DB-R3 — clone estrutural, replay e gate hospedado

**Código:** PAPELEMI-DB-R3-ENGINE-CLONE-20261201  
**Continuidade:** PAPELEMI-DB-R2-LOVABLE-BLOCKED-4D2FA38-20261201  
**Escopo desta micro-rodada:** reconciliar e validar os artefatos versionados do clone, inspecionar a segurança e preparar o gate hospedado. Nenhuma migration foi editada ou criada manualmente; nenhuma escrita foi executada no Supabase hospedado.

### 12.1 Fonte autorizada e proveniência

Fonte única do schema Empório:
- Repositório: hrq16000-a11y/emporiolelecute-2026
- Commit fixado: d01d843c266b5a32d03af22eeaac6eda4a7fcf0f
- Árvore verificada: 199 migrations Supabase e 15 migrations Drizzle.
- EMPORIO_SCHEMA_SNAPSHOT_README.md declara replay local das migrations versionadas, sem consulta ao banco hospedado, com seed.sql desativado.
- Nenhuma introspecção, dump ou conexão ao Supabase Empório foi tentada.
- Nenhum dado comercial, usuário Auth, pagamento, mídia, credencial ou segredo do Empório foi importado.

A fonte não comprova o estado de qualquer banco hospedado Empório. A paridade demonstrável é com o commit e as migrations versionadas.

### 12.2 Estado Git e isolamento das frentes

- main PapeLemi permanece em 74798fa131360e6ed388f538359e150a1e619578.
- PR #13 permanece aberta e Draft, HEAD a2917faf54ff2c39d2f2dc2e84dd70e152614283, base feat/papelemi-consolidated-admin-checkout-01-20261125. Não foi modificada.
- A comparação da branch da PR #13 com main retorna divergência: 142 commits à frente e 16 atrás. Não integrar essa PR diretamente em main sem conciliar sua base.
- PR #30 permanece aberta e Draft, base main, somente documentação.
- Branch desta orquestra: docs/db-parity-audit-20261201.
- A branch candidata da PR #13 contém 17 arquivos de migration SQL: as 10 versões-base do Git mais as 7 migrations candidatas do motor.
- **Não existe** 20261201120000_reconcile_orders_service_role_only.sql na branch candidata nem na branch documental. A migration foi discutida em chat, mas não foi gerada/registrada como artefato versionado. Não declarar DB-R2 concluída.

### 12.3 Replay isolado — evidência existente

Execução GitHub Actions #198:
- Run ID: 45768416997
- URL: https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/45768416997
- Commit testado: a2917faf54ff2c39d2f2dc2e84dd70e152614283
- Data: 26/11/2026
- Workflow: papelemi-quality.yml

O job Replay PapeLemi migrations and verify tenant schema iniciou Supabase local em Docker e executou supabase db reset --local --no-seed --yes. O log confirma aplicação das 17 migrations, incluindo:
- 20261125220000 — Order 360;
- 20261125223000 — ciclo de vida do catálogo;
- 20261126000000 — schema papelemi_engine;
- 20261126001000 — replay Drizzle;
- 20261126010000 — bootstrap admin;
- 20261126015000 — contrato storefront/rate limit;
- 20261126020000 — seed PapeLemi.

supabase test db passou:
- 7 arquivos pgTAP;
- 185 testes;
- resultado PASS;
- nenhum acesso ao Supabase hospedado.

O job de validação estática passou 28/28 verificações:
- 150 tabelas-fonte;
- 88 funções-fonte;
- 95 triggers;
- 309 índices explícitos;
- 4 views convencionais;
- 5 enums;
- search_path fixo nas funções;
- sem grants anônimos no schema do motor;
- sem DML destrutivo ou DROP nas migrations candidatas;
- cliente administrativo e Edge Functions direcionados ao schema isolado.

A suíte de aplicação também passou: 39 testes unitários em 9 arquivos, TypeScript nos dois projetos de configuração, build e lint direcionado sem erros (um aviso de Fast Refresh).

**Limite da evidência:** este replay ocorreu em 26/11/2026, antes da migration de drift de 01/12 e antes de qualquer hardening adicional DB-R2. Não é um replay novo da cadeia já reconciliada. O job reconstruct-emporio-schema do mesmo workflow foi skipped; a evidência de reconstrução local das 199 migrations Empório está no EMPORIO_SCHEMA_SNAPSHOT_README.md, não nesse job #198. O ambiente desta sessão não possui Docker/Supabase CLI nem acesso de rede para repetir o replay local; por isso, a evidência existente foi reutilizada sem criar uma rodada de testes redundante.

### 12.4 Contagem estrutural reconciliada

O teste pgTAP papelemi_engine_schema.test.sql confirma:
- 150 tabelas-fonte = 144 do replay Supabase + 6 Drizzle;
- 88 funções-fonte;
- 95 triggers;
- 246 policies RLS dentro de papelemi_engine;
- 151 tabelas com RLS habilitado: 150 tabelas-fonte + shipping_quote_rate_limits, tabela auxiliar específica PapeLemi;
- 309 índices explícitos-fonte;
- 4 views convencionais;
- 1 materialized view admin_audit_timeline;
- 5 tipos enum.

A validação estática encontra 250 declarações CREATE POLICY nas migrations: 246 policies do schema engine e 4 policies de Storage. Não confundir as 250 declarações totais com as 246 policies do engine.

A contagem de 150 é a paridade do schema-fonte; o total operacional dentro do engine inclui a tabela auxiliar PapeLemi de rate limit, resultando em 151 tabelas e 151 tabelas com RLS.

### 12.5 Seed — apenas dados próprios da PapeLemi

Consulta read-only atual ao Supabase dedicado PapeLemi, projeto gpdpfoxpbferjwbppcmb:

| Origem public | Linhas |
|---|---:|
| categories | 4 |
| products | 8 |
| shipping_providers | 1 |
| shipping_settings | 1 |
| stores | 1 |
| user_roles | 1 |
| curated_phrases | 10 |
| customers | 0 |
| orders | 0 |
| order_items | 0 |
| coupons | 0 |
| shipping_rules | 0 |
| shipping_audit_logs | 0 |
| shipping_quote_cache | 0 |
| shipping_quote_rate_limits | 0 |

A migration 20261126020000 copia somente linhas com store_key='papelemi' de public para papelemi_engine. Ela contém destinos para categories, products, customers, coupons, shipping_settings, shipping_providers, shipping_rules, shipping_audit_logs, orders e order_items. Usa ON CONFLICT DO NOTHING; é um seed inicial idempotente, não uma sincronização contínua.

Com os counts atuais, o resultado esperado é 4 categorias, 8 produtos, 1 provedor e 1 configuração de frete; customers, coupons, rules, logs, orders e items permanecem em zero. A migration não copia stores nem curated_phrases; ambos permanecem como extensões PapeLemi-only em public.

A migration 20261126010000 reutiliza a identidade Auth PapeLemi já existente para criar o perfil e papel administrativo no engine. Não cria novo usuário Auth. No replay local, o teste de bootstrap usa uma identidade sintética em transação revertida; não representa importação da identidade hospedada real. A cópia do papel real será confirmada somente após aplicação controlada no alvo.

Não foi extraída do log CI uma tabela de counts pós-seed para todos os destinos; a migration contém verificações de consistência de produtos, categorias e pedidos. Os counts acima são do public hospedado e foram usados para calcular o seed esperado, não são apresentados como consulta pós-replay local.

### 12.6 Fonte única de verdade — caminho ativo e endpoints legados

Caminho ativo do candidato:
- src/routes/admin.tsx monta src/emp-orio/EmporioAdminApp.jsx.
- O EmporioAdminApp carrega as páginas administrativas originais.
- src/emp-orio/integrations/supabase/client.ts direciona .from() e .rpc() para .schema('papelemi_engine'); Auth e Storage continuam no projeto PapeLemi.
- src/lib/engine.server.ts cria o cliente server-side com service_role e schema papelemi_engine.
- src/lib/catalog.repository.server.ts lê catálogo pelo engine.
- getCatalog, validateCoupon, getOrderQuote, createOrder e getOrderStatus usam o engine no caminho de vitrine/checkout.
- As páginas ativas de pedidos, produtos, clientes e cupons importam o cliente proxy do engine; frete usa os módulos administrativos originais.

Portanto, o caminho principal candidato foi arquitetado para usar o mesmo motor. Isso ainda não equivale a homologação ponta a ponta no hosted, pois o schema ainda não existe no Supabase PapeLemi.

Endpoints antigos de src/lib/shop.functions.ts que ainda consultam public:
- getCuratedPhrases, listAdminPhrases, savePhrase, deletePhrase: **manter em public**, pois curated_phrases é extensão exclusiva da PapeLemi e não pertence ao snapshot Empório.
- getMyRole/requireAdmin: **remover se sem consumidores ativos; caso permaneça, adaptar ao contrato de identidade do engine**.
- listOrders, listCustomers, saveCustomer, getOrderDetails, setOrderStatus: **legado; adaptar ao engine se reativado ou remover após prova de ausência de consumidores**.
- listAdminProducts, saveProduct, setProductPublished, archiveProduct, restoreProduct, deleteProduct: **legado; adaptar ao engine se reativado ou remover após prova de ausência de consumidores**.
- listAdminCategories, saveCategory, setCategoryActive, archiveCategory, restoreCategory, deleteCategory: **legado; adaptar ao engine se reativado ou remover após prova de ausência de consumidores**.
- listAdminCoupons, saveCoupon, deleteCoupon: **legado; adaptar ao engine ou remover**. Não manter uma segunda fonte de cupons em public.
- listShippingSettings, updateShippingSettings, listShippingProviders, updateShippingProvider, listShippingRules, saveShippingRule, deleteShippingRule, listShippingAuditLogs: **legado; adaptar ao engine ou remover**.

src/components/admin/EmporioOrdersPanel.tsx e ShippingAdminPanel.tsx chamam parte desses endpoints antigos. Eles não são montados pelo entrypoint /admin inspecionado, que usa EmporioAdminApp, mas continuam no repositório. Classificação atual: fora do fluxo principal; remover somente depois de confirmar todo o grafo de imports, ou adaptar antes de reativar. Não os considerar já removidos.

### 12.7 Hardening DB-R2 — gaps confirmados no candidato

A leitura estática das migrations confirmou que os requisitos DB-R2 ainda não foram atendidos:

1. cleanup_pdp_badge_events() é SECURITY DEFINER e recebe GRANT ALL para authenticated e service_role. Deve ser restrita ao servidor ou ter autorização explícita.
2. mark_visitor_as_lead(uuid,text) é SECURITY DEFINER e recebe GRANT ALL para authenticated e service_role. O chamador encontrado na Edge Function track-visit usa service_role; o grant authenticated não é necessário para esse caminho.
3. has_role(uuid,app_role) é SECURITY DEFINER, recebe EXECUTE para authenticated e não compara o argumento _user_id com auth.uid(). anon não pode executar, mas um usuário autenticado pode consultar papéis de outros IDs. Falta guarda de identidade.
4. track_pdp_funnel_batch(jsonb) recebe EXECUTE para authenticated e service_role, com PUBLIC revogado. src/emp-orio/lib/analytics.ts ainda envia o batch diretamente do navegador usando a publishable key. Visitantes sem sessão usam anon e terão a chamada negada.
5. A Edge Function track-visit usa service_role para mark_visitor_as_lead, track_pageview e track_heartbeat, mas não recebe nem encaminha track_pdp_funnel_batch. A telemetria anônima do funil ainda não foi transferida para um endpoint server-side.
6. A migration-base concede privilégios padrão ALL a authenticated em TABLES, SEQUENCES e FUNCTIONS. O hardening existente revoga defaults de anon, mas não revoga os defaults amplos de authenticated. O teste atual verifica a ausência de defaults de anon, não a de authenticated.

Os testes atuais comprovam que anon não tem acesso ao schema, tabelas e RPCs do engine, que o checkout privilegiado é SECURITY INVOKER e service_role-only, e que grants perigosos de TRUNCATE/TRIGGER/REFERENCES foram removidos. Eles **não** comprovam os seis pontos acima.

**Bloqueio de execução:** a integração do agente Lovable falhou internamente na tentativa anterior. Conforme AGENTS.md e a ordem DB-R3, nenhuma migration ou alteração de schema será criada manualmente para contornar isso. O hardening DB-R2 permanece pendente do fluxo gerenciado Lovable. Não foi feita nova tentativa nesta micro-rodada.

### 12.8 Isolamento multi-loja — decisão estrutural

A estratégia atual é **schema isolado por loja**, não tabelas compartilhadas com store_key obrigatório em todo o motor.

- papelemi_engine contém a estrutura operacional isolada da PapeLemi.
- public.stores permanece como registry PapeLemi com uma linha.
- curated_phrases permanece em public como extensão PapeLemi-only.
- O snapshot Empório não tem store_key em todas as tabelas e não é um motor multi-tenant compartilhado.

Decisão: não inserir o Empório dentro de papelemi_engine. Uma futura operação conjunta exigirá schema separado por loja (por exemplo, um schema próprio Empório) ou projeto Supabase separado, com grants, RLS, Auth, Storage, Edge Functions, cron e segredos independentes. A existência do schema PapeLemi ainda não prova isolamento multi-loja operacional entre duas lojas, pois o Empório não foi migrado nem homologado aqui.

### 12.9 Estado hospedado PapeLemi — somente leitura

Nova verificação read-only no projeto gpdpfoxpbferjwbppcmb:
- 10 migrations remotas;
- 15 tabelas em public;
- schema papelemi_engine inexistente;
- 0 buckets em Storage;
- 0 Edge Functions implantadas;
- 1 usuário Auth e 1 identidade Auth;
- public counts preservados conforme tabela da seção 12.5.

Nenhuma escrita, DDL, DML, migration, deploy ou alteração de configuração foi executada no hosted.

### 12.10 Ordem cronológica correta da cadeia

Há duas divergências distintas e uma incompatibilidade de ordenação:

- O Supabase remoto já registra 20261125082207.
- A branch Git da PR #13 contém 20261125082500_restrict_order_table_to_server_role.sql, que não está no histórico remoto.
- A nova versão proposta 20261201120000 tem timestamp posterior a todas as migrations do motor 20261126.

O replay local CI #198 aplicou o arquivo Git 082500, não o registro remoto 082207. Portanto, o replay verde não prova que a cadeia local e o histórico remoto sejam idênticos.

O arquivo Git 082500, já inspecionado, revoga grants de anon/authenticated em public.orders, concede permissões a service_role e remove duas policies conhecidas com DROP POLICY IF EXISTS. Ele não cobre order_items. O SQL original remoto 082207 não foi recuperado; não afirmar equivalência exata.

O Supabase CLI ordena migrations pelo timestamp. Assim, a ordem real não pode colocar 20261201120000 antes de 20261126000000. Se mantido esse timestamp, o drift reconciliation será executado por último.

Sequência para a futura aplicação, sujeita à revisão gerenciada:
1. Preservar as 10 versões já aplicadas no remoto, inclusive 20261125082207.
2. Tratar 20261125082500 como versão Git pendente. Antes de db push, o fluxo gerenciado deve comparar seu efeito com o estado remoto e decidir explicitamente se ela será aplicada como migration adicional idempotente. Não executar push cego, não reparar o histórico por suposição e não alterar o registro 082207.
3. Depois da decisão sobre 082500, aplicar as migrations candidatas restantes em ordem cronológica: 20261125213419, 20261125214907, 20261125215858, 20261125215901, 20261125220000, 20261125223000, 20261126000000, 20261126001000, 20261126010000, 20261126015000 e 20261126020000.
4. Registrar pelo fluxo gerenciado Lovable a nova migration de reconciliação de orders/order_items. Se usar 20261201120000, ela será aplicada depois de 20261126020000.
5. Gerar também as migrations aditivas de hardening DB-R2, com timestamps posteriores à cadeia existente, e repetir replay local/pgTAP com todas as migrations novas antes da aplicação hospedada.

Não inserir artificialmente 20261201120000 antes de 20261126000000. Não renomear migrations existentes nem alterar a ordem histórica. A cadeia acima é runbook proposto, não autorização nem confirmação de aplicação.

### 12.11 Backup, rollback e gate de implantação

**Backup verificável:** ainda não existe evidência de snapshot PapeLemi criado nesta rodada, nem ID/data de backup, checksum ou restauração de teste. O ZIP mencionado na documentação anterior é artefato do Empório e não substitui backup do projeto PapeLemi. Antes da aplicação:
1. Criar backup do projeto PapeLemi pelo mecanismo suportado no plano atual.
2. Registrar identificador, data/hora, escopo e retenção.
3. Restaurar em ambiente isolado e verificar schema public, 15 tabelas e counts da seção 12.5. Não criar branch Supabase paga sem confirmar custo.

**Rollback preparado, não testado:**
- Se uma migration falhar antes do commit, interromper a cadeia e preservar logs; não corrigir o histórico remotamente por tentativa.
- Se o schema for aplicado, mas o código falhar, voltar a aplicação para a versão anterior e manter papelemi_engine intacto para análise; não executar DROP SCHEMA/CASCADE nem apagar dados.
- Se houver corrupção de dados após cutover, restaurar o backup verificado em projeto isolado e reconciliar antes de apontar a aplicação. Não usar supabase db reset no hosted.
- A remoção física do engine não faz parte do rollback automático; exige plano separado, prova de ausência de dependências e autorização.

**Instrução gerenciada para o Lovable:** no projeto PapeLemi 823eb0e0-f279-48fa-bea8-45a106062765, solicitar ao agente que leia AGENTS.md, reconcilie a cadeia acima e gere somente migrations aditivas por seu fluxo gerenciado. Não editar supabase/migrations/ ou drizzle/ manualmente; não alterar PR #13; não importar dados Empório; não aplicar hosted, fazer merge ou publicar. O agente deve devolver diff, commit e resultado do replay local. A conexão de automação Lovable permanece bloqueada; quando falhar, parar e entregar esta instrução para execução humana na UI.

**Data API após aplicação:** confirmar no Dashboard a exposição efetiva de papelemi_engine; conferir que anon não recebe USAGE, que authenticated/service_role recebem somente os grants previstos, que todas as tabelas do engine têm RLS e que não há defaults amplos para authenticated. Conferir Edge Functions implantadas, bucket vazio product-images, Auth e RPCs. A configuração local supabase/config.toml inclui papelemi_engine; isso não prova que o schema esteja exposto no projeto hospedado.

**Gate único:** nenhuma aplicação no projeto gpdpfoxpbferjwbppcmb antes da autorização literal APLICAR-ENGINE-PAPELEMI.

### 12.12 Conclusão desta micro-rodada

**Feito e evidenciado**
- Fonte versionada Empório fixada em d01d843c.
- 199 migrations Supabase + 15 migrations Drizzle inventariadas.
- Replay local candidato da PapeLemi em CI: 17 migrations, 7 arquivos pgTAP, 185 testes PASS.
- Validador estrutural: 28/28.
- Contagens estruturais reconciliadas com os testes.
- Seed e dados atuais PapeLemi documentados.
- Caminho principal admin/storefront/checkout direcionado ao engine no código candidato.
- Estado hosted verificado read-only.

**Pendente**
- Gerar migration 20261201120000 pelo fluxo Lovable; arquivo não existe.
- Corrigir os seis gaps DB-R2 de RPC, telemetria e default privileges pelo fluxo gerenciado.
- Adicionar assertions pgTAP para esses gaps e para os counts de seed.
- Reconciliar endpoints legados e provar que nenhum fluxo ativo grava em public para preço, estoque, cupom, frete, pedido ou cliente.
- Reexecutar replay local com as migrations novas.
- Criar backup PapeLemi verificável e testar restauração.
- Confirmar Data API, Storage, Auth e implantar Edge Functions necessárias.
- Obter a autorização APLICAR-ENGINE-PAPELEMI antes de qualquer escrita hosted.

**Rodadas restantes estimadas:** 3 micro-rodadas para o cutover seguro da PapeLemi: (1) Lovable DB-R2 hardening + replay local; (2) backup/restauração e aplicação hospedada autorizada; (3) validação pós-aplicação de Data API, Auth, Storage, Edge Functions e fluxos. A futura entrada do Empório exige uma frente multi-loja separada e não está incluída nessa contagem.

**Estado:** clone estrutural candidato validado em ambiente local no CI; não aplicado ao hosted; hardening DB-R2 pendente; não declarar integração operacional concluída.


## 13. Checkpoint remoto — reconciliação DB-R3 (01/12/2026)

**Conferência remota:** 01/12/2026, 09:39 BRT. Este bloco registra somente o delta de estado observado; não altera o contrato de aplicação hospedada.

### 13.1 Git e pull requests
- `main` permanece em `74798fa131360e6ed388f538359e150a1e619578`.
- PR #30 permanece aberta, Draft e mergeable; branch `docs/db-parity-audit-20261201`, HEAD `149721974553b8ab50541c2d81ad928e8b5d69d0`. Seu escopo continua restrito a este documento.
- PR #13 permanece aberta e Draft; branch `feat/catalog-admin-parity-01-20261125`, HEAD `a2917faf54ff2c39d2f2dc2e84dd70e152614283`.
- PRs #8, #12, #15 e #16 também permanecem abertas em Draft. A cadeia #8 → #12 → #13 não foi integrada; #15/#16 continuam empilhadas sobre a frente do motor/pedidos.
- Nenhuma PR foi mesclada, fechada ou rebaseada nesta conferência.

### 13.2 Evidência CI exata do motor
GitHub Actions run #198, ID `45768416997`, no commit `a2917faf54ff2c39d2f2dc2e84dd70e152614283`, conclusão **success**:
- Job “Replay PapeLemi migrations and verify tenant schema”: success; iniciou Supabase local isolado, reproduziu as migrations versionadas sem seed e executou os testes de contrato do banco; teardown concluído.
- Job “Tests, targeted lint and TypeScript”: success; validação da migration do engine, testes unitários, lint direcionado e TypeScript concluídos.
- Job “Reconstruct Emporio schema locally (no production access)”: **skipped**. Portanto, o run verde não comprova a reconstrução independente completa do snapshot de origem neste job.
- O run é do commit da PR #13, não do commit documental `1497219`. Não atribuir a ele uma validação de código posterior.
- O commit documental `1497219` não possui workflow run associado nesta consulta; a PR #30 recebeu comentário Vercel com Preview **Ready**, sem evidência de promoção para Production.

### 13.3 Estado do banco e limites
- O último snapshot read-only documentado do Supabase PapeLemi continua sendo: 10 migrations remotas, 15 tabelas em `public`, schema `papelemi_engine` ausente, 0 buckets Storage e 0 Edge Functions implantadas. Esta conferência GitHub não executou nova introspecção no banco.
- O Supabase hospedado do Empório continua fora de alcance e não foi consultado. A fonte estrutural permitida continua sendo o repositório versionado fixado em `d01d843c266b5a32d03af22eeaac6eda4a7fcf0f`.
- A leitura do projeto Lovable pela integração MCP falhou internamente nesta tentativa. A tentativa foi encerrada sem repetir chamadas, editar código ou acionar agente. O status do agente Lovable não foi confirmado.
- `AGENTS.md` proíbe editar manualmente `supabase/migrations/` e `drizzle/`; alterações de schema devem ser geradas pelo fluxo gerenciado Lovable. Os seis gaps DB-R2 e a reconciliação de migrations continuam pendentes.
- Nenhuma escrita, DDL, DML, migration, seed, deploy de Edge Function, alteração de Auth/Storage, merge ou publicação Production foi executada. O gate literal `APLICAR-ENGINE-PAPELEMI` permanece obrigatório antes de qualquer escrita hospedada.

### 13.4 Próxima ação segura
1. No editor Lovable do projeto PapeLemi, executar uma única micro-rodada gerenciada para os seis gaps DB-R2 já descritos na seção 12.7; solicitar migration aditiva e assertions pgTAP pelo fluxo nativo, sem escrever SQL/migration manualmente.
2. Exigir diff e commit; revisar grants, SECURITY DEFINER, identidade de `has_role`, telemetria anônima e default privileges antes de aceitar.
3. Reexecutar replay local integral e os contratos SQL com a migration de reconciliação na ordem cronológica correta, posterior a `20261126020000`.
4. Preparar backup PapeLemi verificável e restauração isolada. Só então solicitar a autorização literal `APLICAR-ENGINE-PAPELEMI`; sem ela, manter o banco hospedado somente em leitura.
5. Após a autorização e aplicação controlada, validar Data API, grants/RLS, Auth, Storage, Edge Functions e fluxos administrativos/checkout. Conciliar a cadeia de PRs antes de qualquer merge.

**Estado após esta conferência:** replay candidato local da PR #13 continua verde no run #198; reconstrução do snapshot de origem naquele workflow foi skipped; hardening DB-R2 e implantação hospedada permanecem bloqueados. Não declarar clone integral operacional.


## 14. Verificação hosted read-only após pedido de aplicação (01/12/2026)

**Origem da evidência:** conexão Supabase PapeLemi `gpdpfoxpbferjwbppcmb`, consultas exclusivamente read-only em 01/12/2026. Nenhum DDL, DML, migration, seed, alteração de API settings ou deploy foi executado.

### 14.1 Estado hospedado confirmado
- Projeto `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.000`, região `sa-east-1`.
- Histórico remoto contém exatamente 10 migrations. A versão `20261125082207` está aplicada; a versão Git `20261125082500` continua divergente e não foi presumida equivalente.
- `papelemi_engine` não existe. Consulta SQL read-only retornou `engine_schema_exists=false`.
- O inventário de schemas encontrou 15 tabelas de aplicação em `public`; os counts atuais continuam: 4 categorias, 8 produtos, 10 frases curatoriais, 1 loja, 1 papel de usuário, 1 configuração de frete, 1 provedor; 0 customers, 0 coupons, 0 orders e 0 order_items.
- Storage: 0 buckets. Edge Functions: nenhuma implantada.
- O projeto possui 1 usuário Auth e 1 identidade, preservados. Não houve consulta nem alteração de credenciais.
- A introspecção read-only confirmou que não há objeto `papelemi_engine` a que o frontend possa se conectar.

### 14.2 Segurança e Data API
- Security Advisor retornou 7 avisos INFO de RLS habilitado sem policy nas tabelas privadas `public.customers`, `order_items`, `orders`, `shipping_providers`, `shipping_quote_cache`, `shipping_quote_rate_limits` e `stores`. Manter bloqueio por padrão e acesso server-only; não adicionar policies genéricas para eliminar o aviso.
- Também permanece 1 WARN de proteção de senha vazada desabilitada no Auth. Não foi alterada.
- Performance Advisor retornou 10 índices sem uso, todos INFO; nenhum índice foi removido.
- A configuração local versionada `supabase/config.toml` lista `papelemi_engine` em `[api].schemas`. Isso não prova que o schema está exposto na Data API hospedada. A documentação atual do Supabase exige adicionar schemas customizados em API Settings → Exposed schemas e conceder privilégios explícitos; o acesso deve continuar mínimo, com RLS e grants específicos, sem conceder acesso amplo a `anon`. Referência: https://supabase.com/docs/guides/api/using-custom-schemas
- A migration isolada não pode ser tratada como suficiente para ativar o frontend: exposição Data API, grants, RLS e contrato de leitura precisam ser validados separadamente após o schema existir.

### 14.3 Estado do Shell R1 e bloqueio cruzado
- PR #31 continua aberta, Draft, mergeable, HEAD `5583ce115598b61dbe86eb2ad33a867d67c212b0`, base PR #13 em `a2917faf54ff2c39d2f2dc2e84dd70e152614283`.
- O corpo atual da PR #31 registra 4 SUCCESS / 2 SKIPPED / 0 FAILURE / 0 PENDING no CI herdado. Isso não é homologação visual Playwright.
- A mesma PR declara explicitamente “Homologação visual — pendente” e lista como evidências ainda previstas: JSON, seis PNGs, ESLint direcionado ao `AdminLayout.tsx` e os dois TypeScript checks. O CI cobre o tsconfig empilhado, mas não substitui as capturas/inspeção Playwright.
- O usuário informou nesta conversa que a homologação R1 foi concluída; entretanto, essa conclusão ainda não está refletida na PR #31 nem acompanhada das evidências esperadas. Até sincronizar a prova, manter a regra anterior: Shell congelado e Rodada 2 bloqueada.
- PR #13 permanece Draft e aberta, HEAD `a2917faf54ff2c39d2f2dc2e84dd70e152614283`; não integrada à main.

### 14.4 Gate de aplicação e decisão
- A cadeia candidata contém migrations de criação do schema, replay operacional, bootstrap do admin, extensão do contrato e seed idempotente de dados PapeLemi. A migration de seed copia apenas registros com `store_key='papelemi'`; preserva as linhas originais em `public` e não importa dados comerciais do Empório.
- Antes do apply ainda faltam: (a) evidência Playwright R1 sincronizada; (b) hardening DB-R2 dos seis gaps já documentados na seção 12.7; (c) reconciliação da divergência 08207/082500; (d) backup/restauração verificável; (e) revisão final do plano de privilégios e exposição Data API.
- O gate literal `APLICAR-ENGINE-PAPELEMI` não foi fornecido nesta conversa. A instrução “execute o plano” não substitui esse gate explícito, já estabelecido para qualquer escrita hospedada.
- Portanto, a aplicação foi **bloqueada preventivamente**. Nenhuma migration foi aplicada; nenhum dado, usuário, policy, schema, bucket, função, segredo ou configuração hospedada foi modificado.

**Próximo passo permitido:** anexar e registrar as evidências Playwright R1; depois concluir o hardening pelo fluxo gerenciado Lovable, revalidar o replay e fechar a reconciliação de histórico. Somente após backup e gate literal será possível executar o apply controlado e validar a Data API.


### 14.5 Artefatos da homologação R1
- A busca na Library localizou o script `papelemi-admin-shell-r1-check.mjs` (35.711 bytes), mas não localizou `admin-shell-r1-results.json` nem as seis capturas PNG geradas.
- O script está configurado para verificar branch `feat/papelemi-admin-ui-parity-r1-20261201` e HEAD `5583ce115598b61dbe86eb2ad33a867d67c212b0`; exige Chrome CDP autenticado manualmente, Playwright já instalado, os dois TSCs e ESLint direcionado.
- O script declara expressamente que bloqueia consultas de dados de negócio e todas as mutações durante a inspeção. Portanto, mesmo sua execução bem-sucedida homologaria somente o Shell R1; não validaria consumo de dados reais do DB-R3.
- Até que os artefatos sejam anexados e revisados, o estado auditável da homologação visual continua pendente, apesar da confirmação textual do usuário nesta conversa.
