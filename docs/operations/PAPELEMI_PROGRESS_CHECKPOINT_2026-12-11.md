# PapeLemi — checkpoint executivo de replicação do motor Empório

**Data do registro:** 11/12/2026  
**Repositório:** hrq16000-a11y/papelemi-2026  
**Origem de código:** hrq16000-a11y/emporiolelecute-2026  
**SHA fixado da origem:** d01d843c266b5a32d03af22eeaac6eda4a7fcf0f  
**Branch de integração:** feat/catalog-admin-parity-01-20261125  
**HEAD confirmado na inspeção:** a2917faf54ff2c39d2f2dc2e84dd70e152614283  
**PR principal:** #13 — feat(engine): replicate Emporio operational system in PapeLemi

> Este documento registra evidências verificadas no GitHub em 11/12/2026 e diferencia implementação versionada, validação local, homologação remota e publicação. Testes locais não são tratados como comprovação de produção.

## 1. Estado executivo

A replicação do runtime administrativo e a preparação do motor de banco avançaram substancialmente. O código original da Empório está incorporado à branch da PapeLemi, adaptado para o schema isolado papelemi_engine e protegido por validações de fronteira. A CI do HEAD atual aprovou testes, lint direcionado, TypeScript, validação estática da migration e replay local do banco.

**O projeto ainda não está concluído operacionalmente.** A PR #13 permanece aberta em Draft, o Preview do HEAD não está confirmado, as migrations não têm aplicação hospedada comprovada, o seed não foi executado e as Edge Functions não têm implantação comprovada.

### Estado por camada

| Camada | Estado confirmado | Limite |
|---|---|---|
| Código administrativo Empório | Transferido e versionado | Paridade funcional de cada módulo ainda não homologada |
| Rota /admin | Montagem do runtime original implementada | Autenticação e CRUD reais ainda precisam de Preview |
| Cliente de dados do Admin | .from() e .rpc() apontam para papelemi_engine | Depende da migration hospedada |
| Auth e Storage | Reutilizam o projeto PapeLemi | Fluxo real ainda precisa de homologação |
| Schema operacional | Migrations versionadas e replay local aprovado | Não há aplicação hospedada comprovada |
| Identidade administrativa | Bootstrap restrito ao admin PapeLemi | Não há confirmação de aplicação no banco hospedado |
| Catálogo e pedidos PapeLemi | Migration de seed seletivo preparada | Seed não executado pelo CI; dados no engine não confirmados |
| Frete | Código server-side consulta o engine e usa rate limit | Não homologado contra Preview/produção |
| Edge Functions | 75 arquivos copiados; 55 pontos de import adaptados | Nenhuma implantação comprovada |
| Pagamentos | Estrutura e trabalhos preservados em PRs dependentes | Integração real não homologada |
| Vercel Preview | Sem aprovação atual para o HEAD | Check Supabase Preview foi SKIPPED |
| Production | Preservada nas evidências disponíveis | Não declarar publicação concluída |

## 2. Git, PRs e cadeia de integração

### PR #13

- Estado: aberta, Draft, não merged.
- Branch: feat/catalog-admin-parity-01-20261125.
- HEAD: a2917faf54ff2c39d2f2dc2e84dd70e152614283.
- Base: feat/papelemi-consolidated-admin-checkout-01-20261125.
- SHA da base: f9cefbf362d3a1fc5afc397cf82035059033e625.
- 84 commits; 1.430 arquivos alterados; 175.889 adições e 1.570 remoções.
- GitHub reporta mergeable=true, mas mergeable_state=unstable. Isso não equivale a aprovação de integração.
- Nenhuma review formal foi retornada na consulta atual; PR continua em Draft.

A #13 é uma PR empilhada sobre a #12, que por sua vez depende da #8. A base da #13 não é main.

### Cadeia preservada

| PR | Estado na inspeção | Relação |
|---|---|---|
| #8 | Aberta, Draft, não merged | Fundação multi-loja; base da #12 |
| #12 | Aberta, Draft, não merged | Admin/CRM/checkout; base da #13 |
| #13 | Aberta, Draft, não merged | Replicação do runtime e motor Empório |
| #15 | Aberta, Draft, não merged | Operações 360 de pedidos; manter para port seletivo |
| #16 | Aberta, Draft, não merged | Eventos de pagamento/idempotência; depende da #15 |

Não integrar a #13 diretamente à main ignorando #8 e #12. Preservar #15 e #16; não substituir o runtime original da Empório por uma segunda implementação administrativa baseada em public.

## 3. Código transferido e runtime administrativo

A matriz de replicação registra 1.373 arquivos reutilizados do repositório de origem, aproximadamente 6,24 MB de texto:

- 563 componentes;
- 69 hooks;
- 284 módulos de bibliotecas e serviços;
- 120 páginas administrativas;
- 124 entradas de rotas administrativas;
- 119 imports dinâmicos de páginas administrativas;
- 54 diretórios de Edge Functions, com 75 arquivos de origem;
- 199 migrations Supabase históricas reconstruídas em ambiente local isolado.

A PR contém 1.430 arquivos alterados no total, incluindo arquivos de suporte, adaptação, testes e documentação.

A rota src/routes/admin.tsx monta EmporioAdminApp no shell client-only do TanStack Start e declara robots=noindex,nofollow. O runtime original foi reaproveitado; não é apenas uma tela nova com aparência semelhante.

### Adaptação do acesso a dados

- src/emp-orio/integrations/supabase/client.ts intercepta .from() e .rpc() e os encaminha ao schema papelemi_engine.
- Auth e Storage continuam usando o cliente do projeto Supabase da PapeLemi.
- src/lib/engine.server.ts expõe engineAdmin() server-only usando supabaseAdmin e o schema papelemi_engine; a service-role key não deve entrar no bundle do navegador.
- supabase/functions/_shared/createEngineClient.ts define cliente de Edge Functions com db.schema=papelemi_engine.
- O validador da transferência encontrou 75 arquivos de funções, 55 pontos de import do helper, zero imports diretos remanescentes de createClient nas funções verificadas e zero chamadas explícitas a .schema("public") nessa área.

A adaptação de imports e o isolamento estático não provam que todas as funções estejam operacionalmente corretas, configuradas ou implantadas.

## 4. Motor de banco versionado

As migrations centrais estão presentes em supabase/migrations:

1. 20261126000000_create_papelemi_engine_schema.sql — schema isolado derivado do replay das 199 migrations Supabase da origem.
2. 20261126001000_replay_emporio_drizzle_operational_schema.sql — reconciliação de seis tabelas e objetos ausentes do replay Supabase-only, provenientes da camada Drizzle.
3. 20261126010000_bootstrap_papelemi_engine_admin.sql — sincronização apenas dos papéis administrativos já existentes da PapeLemi.
4. 20261126015000_extend_papelemi_engine_storefront_contract.sql — campos e contratos adicionais da vitrine PapeLemi, idempotência de pedido e rate limit de cotação.
5. 20261126020000_seed_papelemi_engine_with_store_data.sql — cópia seletiva dos dados próprios da PapeLemi para o engine.

### Contagem validada em replay local

| Objeto | Resultado |
|---|---:|
| Tabelas de origem Supabase + Drizzle | 150 |
| Tabela auxiliar PapeLemi de rate limit | 1 |
| Total de tabelas do engine | 151 |
| Funções de origem Supabase + Drizzle | 88 |
| Helpers PapeLemi (bootstrap e rate limit) | 2 |
| Triggers | 95 |
| Policies RLS | 246 |
| Tabelas com RLS habilitado | 151 |
| Views | 4 |
| Enums | 5 |
| Índices explícitos de origem | 309 |
| Índices explícitos adicionais PapeLemi | 2 |

A contagem de índices diferencia índices explícitos de origem, índices específicos PapeLemi e índices criados por constraints. Não comparar contagens de catálogos diferentes sem manter essa distinção.

### Bootstrap de administrador

A função papelemi_engine.sync_papelemi_admin_roles() usa auth.users e public.user_roles, filtra store_key='papelemi' e role='admin', e copia somente a identidade/papel administrativo para papelemi_engine.profiles e papelemi_engine.user_roles.

A função é restrita a service_role. Não copia senha, credencial, cliente, pedido ou identidade comercial da Empório. O teste específico cobre seis condições, incluindo bloqueio para anon/authenticated e permissão para service_role.

### Contrato da vitrine e frete

A migration de extensão inclui:

- colors, sizes, finishes e stock em products;
- email_normalized em customers;
- customer_id, request_id, request_hash, consentimento de privacidade, source, customer_notes e shipping_snapshot em orders;
- line_total e personalization_data em order_items;
- tabela shipping_quote_rate_limits, com acesso restrito ao servidor;
- função consume_shipping_quote_rate_limit, limitada a execução server-side.

src/lib/shipping-quote.server.ts agora usa engineAdmin(), chama consume_shipping_quote_rate_limit e lê shipping_settings, shipping_providers e shipping_rules no schema papelemi_engine. O código prevê limite de 20 cotações por minuto por fingerprint IP, cache de provedor e fallback de estimativa. Isso é integração no código, não comprovação de cotação real em ambiente hospedado.

## 5. Seed e preservação de dados

A migration 20261126020000_seed_papelemi_engine_with_store_data.sql filtra as linhas da PapeLemi por store_key='papelemi'. Inclui categorias, produtos, clientes, cupons, configuração/provedores/regras/auditoria de frete, pedidos e itens.

O seed usa referências externas prefixadas com papelemi, operações ON CONFLICT DO NOTHING e verificações de contagem para categorias, produtos, pedidos e itens. Produtos sem peso cadastrado recebem o padrão de 0,150 kg definido na lógica de frete existente.

**O seed está versionado, mas não foi executado nas validações CI descritas abaixo:** o workflow de qualidade reproduz as migrations sem seed data. Portanto:
- não declarar os dados já copiados para papelemi_engine;
- não declarar catálogo/pedidos conectados no banco hospedado;
- não importar dados comerciais da Empório;
- preservar as tabelas públicas atuais até a conciliação e homologação.

## 6. Evidências CI no HEAD atual

HEAD: a2917faf54ff2c39d2f2dc2e84dd70e152614283.

### GitHub Actions run 46587665082 — 01/12/2026

- Tests, targeted lint and TypeScript: SUCCESS.
- 39 testes em 9 arquivos: aprovados.
- Validador da migration e fronteiras de origem: 28/28 checks aprovados.
- Replay local das migrations PapeLemi: SUCCESS.
- Contratos SQL: 185 testes em 7 arquivos, resultado PASS.
- Reconstruct Emporio schema locally (no production access): SKIPPED.

O run 45768416997 também passou no mesmo HEAD em 26/11/2026, com os mesmos dois jobs de qualidade e replay local aprovados.

### Transferência, build e SSR

O último workflow completo de transferência identificado foi o run 45767395170, com SUCCESS no SHA e18511951491829adee43a257a1d84e63cf15718.

Passaram nesse run:
- checkout do SHA público fixado da origem;
- regeneração dos adapters e da marca PapeLemi;
- instalação congelada;
- validador de isolamento;
- build com o runtime administrativo original;
- smoke SSR de /admin/login;
- atualização gerada de fronteiras de origem;
- disparo dos quality gates.

O HEAD atual está três commits à frente desse SHA. Portanto, build e SSR têm evidência recente, mas não foram reexecutados nesse workflow exatamente sobre a2917faf. O CI de qualidade no HEAD atual passou; ainda é necessário repetir build/SSR no HEAD atual antes de declarar a homologação final do runtime.

### Preview e Vercel

- Check Supabase Preview no HEAD: SKIPPED no run 142881944859, em 01/12/2026.
- O status Vercel associado ao HEAD apresenta failure com a descrição “Deployment rate limited — retry in 24 hours”, registrada em 26/11/2026.
- Não foi localizado Preview READY confirmado para o HEAD atual.
- A mensagem Vercel é um status antigo do commit; não afirmar que o rate limit continua ativo hoje sem nova tentativa.

## 7. Banco hospedado e acesso à origem

O último inventário read-only documentado do Supabase PapeLemi é de 26/11/2026:
- 15 tabelas públicas;
- 4 funções públicas;
- 30 policies RLS;
- 40 índices;
- 0 triggers e 0 views públicas;
- 8 produtos e 4 categorias;
- 1 papel administrativo PapeLemi;
- nenhuma estrutura papelemi_engine comprovada naquele snapshot.

Esse inventário não foi revalidado em 11/12/2026. O replay CI executou Supabase local descartável, não o banco hospedado.

O workflow de reconstrução da origem permaneceu SKIPPED por falta de acesso ao Supabase hospedado da Empório. O snapshot local deriva do repositório público e das migrations versionadas, não de introspecção do banco remoto original. As diferenças de drift devem continuar registradas como não confirmadas até que a origem ou um backup legível esteja disponível.

Nenhuma execução de CI citada aqui aplicou migrations ao Supabase Production, executou o seed comercial, implantou Edge Functions ou publicou Production. Não há evidência nesta inspeção de que essas etapas tenham ocorrido depois do último inventário; verificar o ambiente hospedado antes de qualquer decisão de aplicação.

## 8. Pendências objetivas

1. Reexecutar o workflow de transferência, build e smoke SSR exatamente no HEAD a2917faf.
2. Conseguir Preview válido e isolado para a PR #13, sem compartilhar credenciais privilegiadas de Production.
3. Homologar login administrativo, papel admin, leitura/escrita CRUD, catálogo, categorias, estoque, variações, personalização, pedidos e histórico.
4. Revalidar o Supabase PapeLemi em modo read-only e confirmar estado atual de tabelas, migrations, policies, Storage e identidade administrativa.
5. Confirmar backup/rollback e revisar a ordem integral das cinco migrations antes de qualquer aplicação hospedada.
6. Aplicar o schema e executar o seed seletivo somente após os gates e a autorização explícita de aplicação.
7. Conferir os dados de origem/destino após seed, garantindo que somente store_key='papelemi' foi copiado.
8. Homologar frete real, provedor, cache, rate limit e fallback.
9. Revisar as 75 Edge Function files por dependências, secrets PapeLemi, permissões e isolamento; implantar somente as necessárias, de forma controlada.
10. Portar seletivamente as funcionalidades úteis das PRs #15 e #16 sem duplicar o runtime administrativo ou criar uma segunda fonte de pedidos.
11. Integrar a cadeia #8 → #12 → #13 na ordem correta e publicar somente depois dos gates de homologação.

## 9. Limite de conclusão

**Classificação em 11/12/2026:**
- Transferência de código: realizada.
- Preparação estrutural do engine: realizada e validada localmente.
- CI de testes, lint, TypeScript e replay local: aprovado no HEAD atual.
- Build/SSR: aprovado em SHA três commits anterior; revalidar no HEAD atual.
- Seed de dados PapeLemi: preparado, não executado na CI.
- Banco hospedado: aplicação do engine não comprovada.
- Edge Functions: copiadas/adaptadas, não há implantação comprovada.
- Preview autenticado e operação ponta a ponta: pendentes.
- Merge e Production: não realizados.

A meta permanece replicar o motor funcional da Empório na PapeLemi, mantendo os dados comerciais separados e preservando a estrutura pública atual até a migração segura. Não encerrar a frente apenas com contagem de arquivos, build ou replay local.


## Adendo — F3.1 / recuperação de preço no checkout (31/12/2026)

- **Base funcional:** #34, `3d3da1eaced3e4d89032b3d40fe50af204040329`. #50 continua uma frente separada de QA, sem alteração; F2 #51 e #35 preservadas. A evidência F3 em #50 mostrou duas falhas: alteração de R$30 para R$35 por unidade antes da revalidação ou durante a RPC, deixando o total incorreto de R$60 para duas unidades.
- **Implementado em branch exclusiva** `feat/papelemi-checkout-requote-f31-20261231`: conservar sinais de rejeição `PRICE_CHANGED`, `SHIPPING_CHANGED`, `ORDER_REQUEST_CONFLICT` na fronteira server function; invalidar cotação antiga durante a nova consulta, apresentar aviso persistente de revisão depois da atualização e bloquear o envio enquanto não existir cotação completa. Frete removido exige seleção explícita; falha de recotação oferece botão para atualizar valores. Não há reenvio automático nem rotação do ID de solicitação; consentimento e dados do carrinho permanecem intactos.
- **Evidência planejada:** regressões sintéticas dos handlers reais (mock de fronteiras, sem rede) para as duas origens de preço alterado, frete e conflito; testes de componente para preço reconsultado, falha/retry, escolha de frete e preservação do requestId. CI e revisão exatos desta branch ainda necessários. Não equivale a homologação do transporte Start/browser ou PostgREST real.
- **Pendente:** CI de qualidade; QA Start/Chromium isolado F3.1 com o pacote de evidência da #50. PostgREST integral, autenticação real, replay completo hospedado e migração permanecem bloqueados pelos pré-requisitos anteriores. Rollback candidato: não integrar ou reverter somente este commit na branch candidata após revisão. Sem merge, publicação, banco hospedado, custos ou compras reais.

### F3.1 — gate de transporte (ramo exclusivo #52)
- Qualidade e replay aprovados no primeiro SHA `0368cc9da2791543e64102daf26c3ee84d637263`: 245/245 Vitest, 185/185 contratos SQL locais, lint e TypeScript. O navegador/Start real ainda aguardava prova.
- Novo harness `scripts/qa-f31/` e workflow dedicado `.github/workflows/papelemi-f31-isolated-transport.yml` **somente** para a branch `feat/papelemi-checkout-requote-f31-20261231`. Permissão contents:read, checkout exato sem preservar credencial, sem secrets. Reaproveita literalmente as cercas R3 da #50 (arquivo antigo não alterado): setup dependências/Chromium antes do runtime; cópia limpa e ausência de dotenv; netns/mntns privadas, lo único, sem rotas não locais, sem sockets privilegiados/hospedados, uid/gid e capacidades/NoNewPrivs verificados antes de build/Start/browser. Falha de fence é falha do gate.
- Stub local sem banco, provider ou upstream. Somente GET da vitrine/configuração de frete; POSTs restritos ao rate-limit e à **resposta sintética** de create_order com identidade/item/valores fixos QA. Nenhum write real. Preload de teste isolado responde catálogo IBGE mínimo por fixture e rejeita fetch não-local; fixture de frete sem credenciais. Browser intercepta só serverFn local de quote/create com payload literal da fixture; nenhuma outra submissão. Teste usa checkout real e dados fictícios.
- Critérios: três cenários independentes em navegador 390px com HTML SSR e hidratação, dois caminhos PRICE_CHANGED (antes da RPC e durante RPC), R$60→70, aviso traduzido e novo envio explícito com mesmo requestId; terceiro SHIPPING_CHANGED exige nova escolha antes de envio. Verificar chamadas, carrinho, ausência de saídas/rejeições inesperadas e segredo no HTML/scripts. O resultado, mesmo se verde, comprova **transporte sintético, não operação comercial, PostgREST real, autenticação ou pagamentos**. Nenhum merge/publicação até revisão.
- #50 QA, #34, #35, #51, main, banco hospedado e proteções preservados. Não publicar/alterar credenciais, flags ou migrations. Se falhar, inspecionar somente o estágio allowlisted, sem logs brutos, não relaxar os bloqueios.

- 31/12 15h03 BRT: primeira execução `75e4f925` (run [53013084301](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/53013084301)) falhou antes das cercas/build/browser: setup Chromium, imagem runner `ubuntu-26.04`. Causa exata não demonstrada (logs brutos não publicados). Retry focal fixa `ubuntu-24.04` (geração usada anteriormente na QA #50), divide setup de dependências/download Playwright 1.59 e classifica motivos sem expor log. Não muda a cerca, app ou testes. Gates normais continuaram SUCCESS. Uma nova prova necessária; nenhuma afirmação de homologação.

- 31/12 15h05 BRT: segundo run [53013507417](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/53013507417), SHA `fc788431`, Chromium setup aprovado em Ubuntu 24.04. Passaram namespace-identities, loopback-only, quatro mounts privados, setpriv e preflight de privilégio/rede; build e Start readiness permitiram iniciar o browser. Falhou no estágio amplo `preflight-quote`. Nenhuma homologação. Terceira rodada estritamente diagnóstica divide a jornada e emite somente marcadores fixos para rejeição de fixture/allowlist, erros de página e presença de quote/IBGE. Não muda a cerca, as regras de aceitação ou a lógica de negócio.

- 31/12 15h08 BRT: terceiro run [53013915486](https://github.com/hrq16000-a11y/papelemi-2026/actions/runs/53013915486), SHA `4cc32b4`, novamente cercas/build/Start prontos. UI exibiu R$60 inicial por POST do serverFn de cotação e preencheu campos; parou em `preflight-city`. Diagnóstico `local-post-fixture-slug`, quote-post-present, ibge-absent: a busca de municípios é um POST intencional (consulta não vai na URL), não possui slug. Correção do harness: permitir somente export dev exato `searchPapeLemiMunicipalityOptions` do arquivo próprio e payload Seroval literal `query: Curiti` para fixture offline; reforçar também a identificação de file/export dos dois outros POSTs checkout. Nenhum POST genérico adicionado, egress e stub RPC permanecem fechados. Sem mudança na aplicação.


## Adendo — PAPELEMI-CART-BOUNDARY-20261231-R1 (micro-rodada candidata)

- Base #34 `54a63bc58beba6c9b1fecfd639007f5c35aa323d`; F3.1 #52 já integrada exclusivamente na candidata, CI 245/245 JS e 185/185 SQL locais, transporte Start/Chromium sintético 3/3. #50 R4.2b HOLD, F2 #51/#35 e demais frentes preservadas. Main `67dfe2587be6bf06bc4cd7627b07edc58879b3d1` Vercel READY dpl_D8k3QaR9dhHDHBxvLkPYxjUAZd2a; apex verified 308 → www. Consulta HTTP pública indisponível nesta rodada, não declarar jornada comercial comprovada.
- Causa observada no código candidato: a PDP incrementa quantidade sem teto; exibe subtotal com 1000+ enquanto CartProvider limita silenciosamente a 999, já teto do storage e envelope checkout. O carrinho oferece + habilitado no limite sem ganho efetivo. A quantidade exibida não deve divergir da persistida. Limite técnico não é estoque nem promessa de disponibilidade.
- Implementação focal: reutiliza constante 999 já vigente no storage/clamp; PDP limita incrementos funcionais e desabilita no teto/mínimo, exibe explicação; carrinho desabilita aumento no teto e mantém decremento/removibilidade, exibe limite; preserva catálogo, contrato e IDs, regras comerciais, estratégia default legacy e checkout F3.1. Sem alteração de API, DB, migrations, infraestrutura, flags, preços, dados reais ou fluxo de pagamento.
- Testes sintéticos dedicados em suite existente: PDP com fixture mínimo 998, passagem a 999, click bloqueado no teto, texto/subtotal e storage iguais; carrinho 999, + desabilitado sem persistência alterada, - recupera interação. CI normal em branch exclusiva/draft deve validar; sem pedido, lead, pagamento, rede hosted ou API paga. Rollback: não integrar PR ou reverter somente commit focal antes de ativar candidata.

- Revisão de borda #53: admin público valida minQty inteiro 1–999, mas projeções legacy/engine em catalog.repository.server.ts aceitam min_qty/min_quantity >1 sem teto (schema versionado não demonstra máximo). PDP bloqueia quantidade mínima incompatível, sem subtotal/CTA impossível e sem clamp enganoso; guarda addToCart cobre envio por teclado/assistente. Casos 1000, decimal, zero e NaN sintéticos preservam storage, sem sucesso/navegação. Segundo add explícito de 999 continua uma linha distinta com UUID próprio (não mescla nem altera primeira linha). Sem mudança de schema, estoque, contrato, backend ou checkout. CI revisado em SHA exato necessário.
