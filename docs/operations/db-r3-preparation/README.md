# PAPELEMI-DB-R3-PREPARATION-20261201 — pacote de revisão

**Status: proposta versionada; NÃO APLICAR.** Referência: PR #30, commit
`9e463778d37ea94cbda2514cef7191a6a2286410`. Base técnica fixa: PR #13,
`a2917faf54ff2c39d2f2dc2e84dd70e152614283`. PR #31 / Shell R1: aprovação
conceitual informada pelo proprietário, artefatos Playwright em consolidação
independente. Não é bloqueio desta preparação. Nenhum DDL, seed, repair,
deployment Lovable/Edge ou alteração de Auth foi executado remotamente.
Banco alvo: PapeLemi `gpdpfoxpbferjwbppcmb`; não consultar Empório.

Os arquivos desta pasta estão deliberadamente fora de `supabase/migrations`,
`supabase/tests` e do frontend. Não são migrations ativas. Revisar o pacote
integral antes de materializar qualquer alteração; só aplicar no alvo após
liberação explícita `APLICAR-ENGINE-PAPELEMI`.

## A — Reconciliação comprovada

Consulta **somente leitura** a `supabase_migrations.schema_migrations` em
01/12/2026 confirmou que há coluna `statements`. Versão hospedada
`20261125082207`, nome `restrict_order_table_to_server_role`, um elemento
em statements (contém os quatro comandos). Comparação server-side:
remover comentários de linha e whitespace, lowercase; igualdade = true,
comprimento normalizado 230 em ambos; MD5 de ambos
`a8b5a742045abedf239fba6c7133d856`. Não foi necessário retornar nem gravar
a declaração remota bruta. Como o arquivo só tem DDL de ACL/policies, sem
literais de dados comerciais, a normalização é apropriada para essa comparação.

**Estratégia:** rebatizar no Git (commit novo, sem reescrever histórico):
```sh
git mv supabase/migrations/20261125082500_restrict_order_table_to_server_role.sql supabase/migrations/20261125082207_restrict_order_table_to_server_role.sql
```
O conteúdo exato, byte a byte do Git, está em
[20261125082207_restrict_order_table_to_server_role.sql](20261125082207_restrict_order_table_to_server_role.sql).
Não criar bridge duplicada, não marcar 082500 como aplicada, não executar
`migration repair`. Confirmar que nenhum outro ambiente que será migrado
registrou 082500 antes de adotar o rebatimento. A versão remota 082207 fica
reconhecida; a antiga 082500 deixa de estar pendente. O alvo passa de 9 para
10 migrations reconciliadas; restam 7 originais ainda não aplicadas.

## B — DB-R2: seis correções e defesa adicional

O arquivo [02-hardening.sql](02-hardening.sql) contém SQL completo, incluindo
as definições das funções alteradas e allowlist explícita de RPCs. Proposta
para migration de hardening gerada com CLI na etapa de materialização, após
26020000 e antes da exposição. PostgreSQL alvo 17 (inclui privilégio MAINTAIN).

| Ponto | Alteração |
|---|---|
| 1 | cleanup_pdp_badge_events(): EXECUTE apenas backend service_role e search_path fixo. |
| 2 | mark_visitor_as_lead(uuid,text): EXECUTE apenas backend e search_path fixo. |
| 3 | has_role(uuid,app_role): usuário consulta exclusivamente auth.uid(); sessão Auth anônima negada. Exceção de lookup de backend baseada no role PostgreSQL efetivo selecionado por PostgREST, não em user_metadata ou parâmetro fornecido. |
| 4 | track_pdp_funnel_batch(jsonb): torna função inerte e revoga EXECUTE inclusive service_role. Telemetria de busca também inerte. |
| 5 | Não criar proxy público de batch. Patch desativa Edge track-visit e seus chamadores, funnel, badge e hit de slug. Zero acesso de escrita via anon; revoga escrita de tabelas diagnósticas também para authenticated. |
| 6 | Revoga defaults de postgres nos schemas engine/public e defaults globais necessários (PUBLIC EXECUTE é global por padrão). Sem grant automático para novos objetos. Remove grants existentes de anon, PUBLIC, privilégios perigosos (TRUNCATE, TRIGGER, REFERENCES, MAINTAIN) de authenticated. |

Adicionalmente: revoga EXECUTE de browser por padrão e reabre somente RPCs
revisadas, com verificações internas de papel. Preserva as permissões originais
de admin/editor em catálogo, versões e processamento de imagens. Mantém
request_admin_access como solicitação própria, com rate limit; validação de
cupom permanece server-side. Materialized view e credenciais de
shipping/worker/internal ficam no backend.

As 246 políticas RLS originais são preservadas, sem uma política RESTRICTIVE
global que bloqueie clientes legítimos. Preferências, perfil, wishlist e suporte
continuam limitados ao próprio usuário; catálogo publicado continua legível
conforme suas políticas. Views normais são invoker, somente SELECT; materialized
view somente servidor. Não copiar dados comerciais ou secrets da Empório.

**Limites de compatibilidade (devem ser homologados antes de liberar):**
Admin Shipping (hook herdado usa SELECT * de shipping_providers) não poderá
consultar credenciais diretamente; precisa de handler server-side com DTO sem
segredos e edições server-side. Este é o bloqueio funcional conhecido.
Acesso de editor, cliente autenticado, solicitação própria de admin, suporte,
preferências e catálogo publicado permanecem preservados por suas políticas.
Histórico anônimo e ingestão de telemetria do engine ficam suspensos. RPC de
cupom permanece server-side. Admin catalog, users, orders, reports, RLS,
storage e busca devem ser exercitados com identidades sintéticas locais.
Frontend R1 não será alterado nesta rodada; o patch de telemetria é proposta.
Não alterar analytics de terceiros fora da ingestão do engine; eventos GA/Meta
continuam sujeitos a consentimento. Não implantar outras Edge Functions copiadas
sem seu próprio gate de revisão; o alvo tinha zero.

**public legado:** ACL hospedada verificada:
`pg_database_owner=UC, PUBLIC=U, postgres=U, anon=U, authenticated=U, service_role=U`.
Revogar CREATE de todos os papéis de browser e defaults futuros é adequado;
não revogar USAGE global de public sem verificar dependências de roles
internos (Auth/Storage/extensões). A exigência de zero acesso anônimo bruto
é para **papelemi_engine**, não para derrubar as tabelas públicas legadas de
catálogo ainda em uso. Não há grant de anon ao engine. Supabase docs:
[Securing your API](https://supabase.com/docs/guides/api/securing-your-api),
[Using custom schemas](https://supabase.com/docs/guides/api/using-custom-schemas),
[Row-level security](https://supabase.com/docs/guides/database/postgres/row-level-security).

## C — Exposição em duas fases

1. [01-bootstrap-closed.patch](01-bootstrap-closed.patch) remove a exposição
   prematura do schema na Data API e o ALTER ROLE/NOTIFY antecipado. Mantém
   USAGE de schema para authenticated exclusivamente porque as políticas do
   Storage chamam \`papelemi_engine.has_role\`; o papel anon não recebe USAGE.
   Config local temporária: \`schemas = ["public", "graphql_public"]\`.
   Sem o schema na allowlist do PostgREST, não há endpoint REST para o engine
   durante bootstrap/hardening. O Storage continua funcional.
2. Após o seed e hardening, role catalog read-only verificado: hospedado
   não tem entrada pgrst.db_schemas para authenticator em pg_db_role_setting;
   a configuração do Data API pode vir do serviço gerenciado. Conferir a
   allowlist efetiva (API settings) e confirmar que é public, graphql_public.
   Não sobrescrever schemas adicionais. Não fazer dashboard changes avulsas.
3. [03-exposure.sql](03-exposure.sql) contém gate SQL fail-closed:
   todas as tabelas com RLS, zero grants efetivos de anon inclusive coluna,
   sequência e função, helper privado endurecido, allowlist de RPCs e presença
   de admin. Só então inclui o schema no pgrst.db_schemas e recarrega o PostgREST.
   O USAGE de authenticated já existe apenas para RLS/Storage interno.
   [03-config-final.patch](03-config-final.patch) restaura o TOML final
   (a lista já existia no candidato, portanto o diff líquido do TOML é zero).
   Não incluir engine em extra_search_path. Confirmar na API REAL com
   Accept-Profile / Content-Profile e token autenticado; config.toml rege
   ambiente local, não publica schema hospedado por si só. Se serviço
   gerenciado sobrescrever a configuração DB, versionar ajuste de allowlist
   correspondente por mecanismo autorizado e verificar só após gate.
4. A vitrine oficial lê por engineAdmin() no servidor e não precisa expor
   anon no schema engine. Como opção futura, [optional-public-catalog-rpc.sql](optional-public-catalog-rpc.sql)
   exemplifica um contrato limitado em schema separado, com campos explícitos,
   sem PII, filtro de produtos/categorias e limites. **Não aplicar nesta R3.**
   Se for necessária API pública, revisar projeção e propriedade, usar role
   proprietário dedicado sem login se adequado e expor apenas papelemi_api
   após gate próprio. Uma view security_invoker não é solução para anon sem
   SELECT nas tabelas originárias, por isso não se concedeu raw grants.

## Manifesto proposto, ordem EXATA após human review

Já aplicadas (não repetir): 25075644, 25080520, 25080558, 25080624, 25081940,
25082207, 25213419, 25214907, 25215858, 25215901 (prefixo 202611).

Originalmente pendentes, depois de reconciliar:
1. 20261125220000_add_order_360_operations.sql
2. 20261125223000_add_catalog_lifecycle_management.sql
3. 20261126000000_create_papelemi_engine_schema.sql **com 01-bootstrap-closed.patch**
4. 20261126001000_replay_emporio_drizzle_operational_schema.sql
5. 20261126010000_bootstrap_papelemi_engine_admin.sql
6. 20261126015000_extend_papelemi_engine_storefront_contract.sql
7. 20261126020000_seed_papelemi_engine_with_store_data.sql
8. hardening SQL, nova migration (nome lógico db_r3_engine_hardening,
   criar pelo CLI após revisão), manter schema fechado.
9. exposure SQL, nova migration (nome lógico db_r3_expose_engine,
   criar pelo CLI após revisão), somente após os testes e verificação
   intermediária. Não executar automaticamente 1–9 em um push cego.

O seed usa apenas store_key=papelemi na origem: public 4 categorias,
8 produtos, 10 frases (frases permanecem em public), 1 store, 1 role,
1 shipping provider e 1 shipping settings; zero orders/order_items/customers
no snapshot anterior. Revalidar antes de aplicar, sem retornar credenciais.
Não reexecutar seed em banco parcialmente aplicado. A estratégia de cutover
não faz parte da presente revisão.

## D — Checklist antes de emitir o gate

- [x] R1 conceitualmente aprovado pelo proprietário; imagens/JSON em paralelo.
- [x] Divergência reconciliada por conteúdo; renomeação proposta, não executada.
- [x] SQL proposto B e patch de bootstrap/config C disponíveis para revisão.
- [x] Patch de neutralização de telemetria e testes negativos/positivos propostos.
- [x] Validação estática: git apply --check para patches de bootstrap, telemetria
  e teste; patch final de config em cópia temporária após bootstrap; 20
  asserções pgTAP contadas. Nenhum SQL foi executado.
- [ ] Aprovação humana do SQL/diffs e consequências de compatibilidade.
- [ ] Confirmar head real das branches/PRs e ausência de 082500 em outros alvos.
- [ ] Materializar propostas em branch de implementação isolada, usando
  migrations novas geradas pelo Supabase CLI (fixar versão e SHA).
  [05-test-baseline.patch](05-test-baseline.patch) ajusta a asserção de search_path;
  o validador do repositório é atualizado diretamente neste branch; [05-security-contract.test.sql](05-security-contract.test.sql)
  é pgTAP novo. Executar replay em Supabase LOCAL/CI isolado:
  `supabase db reset --local --no-seed --yes`; `supabase test db`.
  Rodar ambos os estágios, incluindo teste de API com JWT anon, Auth
  anônima, usuário comum, admin, service_role, views, rotinas e Storage.
  Verificar que default ACL por creator não concede a usuários, somente
  allowlist; revisar chamadas invoker dependentes, políticas, grants
  herdados de outros papéis e ACL de colunas, e advisors. Testar bloqueio
  de telemetria em rede e persistência. Não testar com usuários reais.
- [ ] Ajustar shipping admin para DTO sem segredo e handlers do servidor;
  validar suite incremental R2 e demais RPCs do allowlist. Esta preparação
  não valida execução PostgreSQL, nem garante paridade integral do frontend.
  CLI, Docker e psql não estavam disponíveis no ambiente desta rodada.
- [ ] Backup PapeLemi válido/ID comprovado, janela e rollback confirmados;
  não restaurar no alvo para testar. Não criar branch/serviço pago sem autorização.
- [ ] Revalidar contagens, migrações, RLS, configuração Data API e estado do
  alvo; confirmar primeira aplicação e interrupção de qualquer escrita
  concorrente durante seed; dry-run gerenciado sem pending histórico divergente.
- [ ] Confirmar ausência de exposição antes do hardening e stage de verificação
  entre itens 8 e 9; sem cutover, deploy Edge, merge ou pagamentos automáticos.
- [ ] Comando literal `APLICAR-ENGINE-PAPELEMI` emitido após validações.

**Checkpoint:** PAPELEMI-DB-R3-PREPARATION-20261201 — aguarda review, não execução.


## Revisão técnica adicional — 01/12/2026

A revisão de compatibilidade identificou e removeu um defeito da primeira proposta:
uma política RLS RESTRICTIVE de admin em todas as tabelas bloquearia acesso legítimo
a preferências próprias, suporte, wishlist, perfil e catálogo publicado. A versão
corrigida **não cria política global nova**. Ela preserva as 246 políticas do motor,
habilita/verifica RLS em todas as tabelas e revoga integralmente o papel \`anon\`
no schema, tabelas, sequências e funções. Usuários autenticados mantêm somente o
que as políticas existentes permitem: dados próprios, catálogo publicado e RPCs
administrativas autorizadas.

O helper \`has_role\` agora tem duas camadas:
- \`papelemi_private.has_role\`: SECURITY DEFINER, schema não exposto à Data API,
  valida \`auth.uid()\`, rejeita sessão Auth anônima e só permite lookup arbitrário
  ao papel PostgreSQL confiável \`service_role\`.
- \`papelemi_engine.has_role\`: SECURITY INVOKER, wrapper exposto necessário às
  políticas/RPCs existentes. Não permite consultar o papel de outro usuário.

O hardening fixa \`search_path = pg_catalog, papelemi_engine, pg_temp\` em todas
as funções SECURITY DEFINER do engine. Preserva as capacidades originais de
admin/editor para \`catalog_security_status\`, \`retry_image_processing_job\` e
\`save_product_full\`. Mantém \`request_admin_access\` como solicitação própria
com rate limit. \`log_search\` permanece no-op, mas executável, porque o RPC de
busca invoker chama essa assinatura; isso evita quebrar a busca sem persistir
telemetria.

Os defaults globais foram reduzidos ao necessário: revoga-se globalmente somente
o EXECUTE implícito de PUBLIC em novas funções. Os defaults de tabelas/sequências
são revogados por schema em \`papelemi_engine\` e \`public\`; não se alteram defaults
de \`storage\` nem os defaults globais de todos os schemas. Novos objetos públicos
exigirão GRANT explícito.

A neutralização de telemetria preserva eventos GA/Meta que já dependem de
consentimento opcional, mas elimina o envio de identificadores/eventos ao motor,
a fila de funil, os eventos de badge, slug-hit e o endpoint track-visit (410 com
CORS para clientes antigos). Nenhuma alteração de consentimento é feita.

### Validação local automatizada preparada

O workflow \`.github/workflows/papelemi-quality.yml\` passa a executar no branch
de revisão desta PR e, **somente em GitHub Actions/local Supabase**, aplica os
patches temporários, copia as migrations de hardening/exposição e executa:
\`supabase start\`, \`supabase db reset --local --no-seed --yes\` e
\`supabase test db\`. Um usuário admin sintético \`.invalid\` é criado apenas
no replay local para satisfazer o gate de exposição. Ao final, o workflow
aplica a configuração local final e reinicia o stack. Nada disso aponta para
o projeto hospedado.

A revisão estática não substitui o resultado do workflow. A PR permanece Draft,
sem merge e sem alteração remota. O bloqueio de shipping permanece: o painel
deve consumir um DTO sem credenciais por handler de servidor; não conceder
SELECT direto em \`shipping_providers\`.
