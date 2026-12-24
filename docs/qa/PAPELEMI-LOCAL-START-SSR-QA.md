# PapeLemi — gate local de SSR real e hidratação (proposta para revisão)

Protocolo: PAPELEMI-LOCAL-START-QA-20261224. Esta é uma **proposta de harness não executada**, não homologação nem autorização de deploy. Somente runner GitHub-hosted Ubuntu descartável, com aprovação do coordenador. Não executar no computador pessoal, produção, runner compartilhado ou Supabase hospedado. Não há workflow novo, push trigger ou mudança de aplicação/configuração/migrations. A branch `test/**` não coincide com os triggers push existentes (`main`, `feat/**`, branch fixa de transferência). Não disparar o workflow de transferência #13: ele pode regenerar e atualizar a branch original. Vercel pode detectar branch independentemente; nenhum preview novo é solicitado manualmente.

## Estágio atual: transporte sintético, sem Docker ou banco

**PostgREST real bloqueado:** a revisão identificou que DNS embutido Docker (127.0.0.11) pode encaminhar queries pelo daemon host, fora do caminho de firewall inicialmente proposto. Não há prova negativa DNS externa nem prova de egress total dos containers. Os dois scripts PostgREST têm bloqueio incondicional antes de qualquer ação. Não remover sem design revisado e prova negativa em runner descartável, incluindo DNS do daemon, IPv4/IPv6, DNS direto e metadata. Não executar no computador pessoal.

Primeiro validar apenas transporte sintético Start, usando módulo versionado src/data/catalog.ts convertido a formato de linhas fixture no stub loopback. Nome prefixado QA TRANSPORT e marcador privado artificial provam que SSR/hidratação recebem snapshot projetado, e não fallback. Não é PostgREST nem prova de banco/ACL/seed real.

```sh
# Após revisão do SHA e autorização do coordenador, somente GitHub-hosted Ubuntu descartável:
PAPELEMI_RUN_SYNTHETIC_TRANSPORT_QA=1 PAPELEMI_QA_EXPECT_SHA=<40-hex-SHA-aprovado> bash scripts/qa-local/papelemi-ssr-synthetic-runner.sh
```

Launcher sintético: arquivo exact SHA, clean env/HOME para instalar deps e Chromium; nenhum runtime do repo executado fora da namespace. Namespace só loopback, app/build/browser/stub sem root; sem Supabase CLI, Docker, iptables, bridge/Unix host, provider ou segredos. Chaves-placeholder literais não são credenciais. Stub aceita somente GET de categorias/produtos de fixture engine; rejeita mutação/pedido e não implanta auth. Browser reutiliza SSR+hydration+navigation+21 routes, admin HTTP SSR apenas (sem auth simulado), exact label `synthetic-transport-not-database`. Não declara banco operacional.

## Estágio futuro PostgREST — bloqueado, somente referência de projeto

Preparar job temporário/revisado com checkout do **SHA exato deste harness** (`persist-credentials: false`, sem secrets de produção), Node >=22, Bun 1.3.14, Supabase CLI 3.4.0 e Docker daemon ativo. O runner requer sudo não interativo, iptables/ip6tables, unshare, ip, runuser, curl, timeout e zero containers/bridges custom ativos. O launcher instala dependências fixadas pelo lock e Chromium 1.59.0 do Playwright antes do runtime isolado; não usa API paga nem provider externo para conteúdo.

```sh
# Exemplo: após a revisão do coordenador em runner descartável, não no computador local.
PAPELEMI_RUN_LOCAL_SSR_QA=1 \
PAPELEMI_QA_EXPECT_SHA=<40-hex-SHA-aprovado> \
bash scripts/qa-local/papelemi-ssr-runner.sh
```

**O exemplo PostgREST permanece desabilitado no código, não executar.** A forma exata do comando CLI `supabase start -x edge-runtime` deve ser suportada pelo CLI instalado (preflight confirma --exclude no help); se qualquer pré-requisito divergir, parar, não flexibilizar o gate. O script não faz `supabase link`, `db push`, login de produção, edição de migrations ou download de dados comerciais. O próprio script copia `git archive` do SHA exato para /tmp, altera somente project_id da cópia descartável e elimina tudo no fim. Migrations/replay já existentes: `supabase db reset --local --no-seed --yes`, `supabase test db`; `--no-seed` não pula seed **dentro de migrations versionadas**. A fonte local é a migration `20261125080558_seed_papelemi_original_catalog.sql` (4 categorias/8 produtos) + bridge `20261126020000_seed_papelemi_engine_with_store_data.sql`; nenhuma cópia de clientes/pedidos de produção.

## Defesa de isolamento (a provar no primeiro run, não afirmada hoje)

1. Após downloads de dependências/Chromium e antes de containers, firewall deriva do protocolo #9 Empório: Docker forwarding e INPUT guards locais, IPv4/IPv6, nenhuma mudança de política global, chains próprias. Confirmar jump primeiro e regras exatas; bloquear ingress/egress bridge não-local, exigir rede Docker de projeto única, sem IPv6, e somente containers de projeto. Probe positivo local dentro do PostgreSQL e negativo ao sink host local confirma contador do reject INPUT. Após replay, revalidar rede e firewall. Se qualquer prova faltar, não iniciar app/build/browser. A lógica ainda precisa ser exercitada na imagem runner real; não a tratar como prova de egress até o run aprovado.
2. O app, build e Chromium rodam **sem interface além de lo** em namespace de rede, com usuário runner sem root. Prova antes do app: nenhuma rota IPv4/IPv6 para endereços de documentação (somente consulta de rotas, nenhum pacote externo).
3. Única comunicação DB via proxy HTTP host com Unix socket, upstream fixo `127.0.0.1:54321` validado no `supabase status -o env` local (também DB_URL loopback). Bridge do namespace expõe só 127.0.0.1:54321. Proxy autoriza somente GET categorias/produtos no perfil engine com key local, e curated_phrases public com anon local, allowlist de query keys. Rejeita path absoluto/traversal, POST, pedidos ou outra tabela, redirects e credencial diferente, sem encaminhar headers desconhecidos. Sem proxy arbitrário. Registra apenas path/profile/status, sem query, keys, conteúdo ou PII. Provas negativas do proxy acontecem antes de build, sem DB; somente esses 2 eventos de preflight são zerados.
4. Ambiente limpo allowlist: apenas chaves emitidas pelo stack local, sem `SUPABASE_ACCESS_TOKEN`, `MERCADO_PAGO_ACCESS_TOKEN` ou VITE service role; `SUPABASE_URL`, `VITE_SUPABASE_URL` loopback; anon local para publishable; service role server-only. Flag `VITE_PAPELEMI_ENGINE_CATALOG_SSR=true` só processo de QA. Nunca escrever essa flag em deploy/env do projeto.
5. Browser service workers bloqueados; somente GET/HEAD no app loopback. Os 8 URLs de imagens do seed têm bytes versionados locais: fulfill exclusivamente por nome allowlisted (não buscar domínio). Qualquer outra request aborta e falha prova. A namespace também bloqueia rede que não passe pela interceptação. Nada de login real, checkout submetido, pedido real, cobrança, mensagem, IBGE ou provedor de frete. Admin apenas abertura /admin/login, sem credenciais.
6. No final parar stack exclusivo e comprovar ausência de containers antes de remover firewall. Se stop não comprovado, manter guardas até destruição do runner e falhar. Não imprimir logs brutos/keys; resultado JSON agregado somente quando todas as provas passam.

## Contrato mínimo provado pelo teste quando verde

- `bun run build` em egress fechado; depois `bun run dev --host 127.0.0.1 --port 4173` (Start real em servidor local, **não** afirma execução do bundle Production). Readiness exige 404 desconhecido sem consulta de catálogo.
- HTTP /loja SSR inclui produto de seed, uma leitura root (categories + products no PostgREST local engine) e sem service-role key/raw row fields. Fresh browser, interação Abrir busca → Buscar produtos confirma hidratação; nenhum segundo par de leitura, sem hidratação/console error. Navegação para / usa novo par único. Buscar/inspecionar scripts carregados sem service-role key.
- Admin login/rota desconhecida não leem catálogo; 404 ausente produto/categoria. Todos os 21 paths versionados respondem 200 e detalhes com canonical + JSON-LD; sitemap exato 9 fixos + 4 categorias + 8 produtos.
- **21 rotas locais versionadas não equivalem às 21 URLs oficiais atuais.** Slugs explícitos no script, correspondem à migration seed. Produção não consultada.
- Placeholder/stub não é usado para prova PostgREST. Os testes Vitest/memory router existentes são sintéticos e independentes, não substituem este gate. Se o proxy/namespace Docker não puderem ser demonstrados, não rodar modo degradado silenciosamente; um stub local sem DB pode ser um teste separado, explicitamente rotulado.

## Fora desta rodada e gates restantes

O primeiro run sintético pode indicar problemas reais de dependência, schema API, SSR, hidratação ou browser. Manter falha e revisar evidência; não afrouxar fence, route allowlist, status/canonical ou redirect de segurança. Não marcar homologação apenas por lint/build. Ainda faltam casos runtime de empty/outage/503/unpublished/draft/orphan com fixture descartável controlada, UI mobile/tablet/acessibilidade, admin original login/CRUD e fluxo cotação/pedido/frete/payments completamente sintéticos e isolados. Depois: paridade/ACL/exposição/seed do projeto autorizado, DB-R3 backup/rollback e autorização específica para qualquer alteração hospedada, preview protegido sem tráfego real e release somente com gates. Nenhuma dessas etapas é autorizada por este harness.
