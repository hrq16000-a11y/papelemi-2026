# PapeLemi — checkpoint R21–R30 (29/11/2026)

Continuidade do [contrato permanente](CONTRATO_SEO_CONHECIMENTO_IA.md), que continua sendo a norma. Este arquivo registra estado operacional local, não altera escopo, pagamentos, checkout, loja ou banco. PapeLemi é independente do Empório Lele Cute; não migrar este último sem ordem específica.

| Rodada | Estado e evidência | Pendência |
|---|---|---|
| 21 | #22 e #23 integradas; OG/Twitter e canonical das páginas públicas. Smoke R23 pós-publicação: 21/21 URLs com metadados e 9/9 imagens HTTP 200, imagem de marca 1200×630. | Conferir mídia contextual quando catálogo mudar; não confundir com indexação. |
| 22 | #24 Product JSON-LD sem Offer não confirmada; #27 BreadcrumbList real em categoria/produto e teste de SSR. | Manter build e evidência; FAQ somente para conteúdo real exibido, nunca fabricar avaliações ou preço. |
| 23 | #25 SSR público com 404 real; #26 sitemap exclusivo do catálogo publicado da loja, sem demo/duplicatas e 503 em indisponibilidade. | Acompanhar Search Console/Bing quando houver dados e acesso; não prometer rastreamento/ranking. |
| 24 | O catálogo real no Supabase e funções canônicas são a fonte oficial; não criar base paralela. A PR #27 foi denominada R24, mas sua entrega é a hierarquia SEO da R22, não uma nova base editorial. | Homologar gestão de conteúdo/catálogo onde aplicável, sem duplicar esforços das PRs operacionais. |
| 25 | Preços e variantes de produto devem permanecer no catálogo real. | Não aplicar tarifa de indicação, preço técnico ou valores fictícios. |
| 26 | Recurso de frases existente, via suggestPhrases server-side/Lovable AI Gateway. | Recomendação de produtos/personalização só com catálogo autorizado e se houver utilidade comprovada; sem ativar gastos. |
| 27 | Simulador técnico por cidade/serviço: não aplicável ao comércio de produtos. | Orçamento de personalizados só conforme as regras comerciais de quantidade, variantes, materiais e preço real. |
| 28 | Fluxos de compra e atendimento existentes; PRs operacionais de administração em andamento. | Homologar métricas reais e distinguir clique, pedido e pagamento confirmado sem duplicar instrumentos. |
| 29 | Catálogo SSR e páginas de categoria rastreáveis. | Medir demanda real, melhorar conteúdo útil e não publicar páginas vazias. |
| 30 | Publicação incremental conforme gates da loja. | QA consolidado (390/768/1440 quando aplicável), segurança e rollback; classificação não declara conclusão global. |

## Evidência de produção e conciliação

- R23 PR #26: HEAD be4c46573422aa754f0b9fb9ba1e78d93b6df620 → main cc6a519e93c8be4dbfeb40ba96d3d07e5f1682e0; preview dpl_6VhrdRcbo1mRJ4d4QtzcodCxS4RL e Production dpl_6WNouz76avpdLEHGt72PnKwJmBXu READY. 18 testes, auditoria HTTP no comentário de encerramento da PR.
- #27: HEAD 65dab407c0742d746e01848a6c62ebcfc8f3c227; preview dpl_83ZNvHdXJCiW7zUtg8Y9AnVszMkh READY, 23/23 testes e build Vite/Nitro, conforme evidência da PR. Main e Production 64c141e284d164a5a32052cdc10bf12e8012d6cf, deployment dpl_6Y6ZM8mPMVKMX9edqcCVRkCWgfxf READY.
- Smoke HTTP incremental 29/11: Home 200, canonical próprio, Organization sem breadcrumb; /categoria/cadernetas 200, canonical próprio, BreadcrumbList posições 1–3; /produto/caderneta-saude-ursinho-clean 200, canonical próprio, Product e BreadcrumbList posições 1–4. Nenhum novo produto de teste.
- URL oficial: https://www.papelemi.com.br. Não promover branch operacional antiga sobre READY nem repetir a implementação de breadcrumbs. PRs operacionais independentes devem ser conciliadas por seu responsável e gates, sem presunção de produção.
- Registro documental apenas; não exige mudança funcional, não altera Supabase, Lovable, integração ou custo. Próxima ação: validar sinais reais de busca e catálogo e as pendências administrativas já existentes, sem recriar painel.


## Registro documental — 12/12/2026 — Cinematic Motion 360°

- **Feito:** diretriz complementar criada em `docs/skills/CINEMATIC_MOTION_360_ECOSYSTEM_ADOPTION.md` e referenciada no `AGENTS.md`, via PR #37. Referências estudadas: Clicks Designer, Site Andrade (gravações mobile/desktop fornecidas) e Mabiê (HTML/CSS/JS e mídia fornecidos). Critérios adaptados à vitrine editorial, coleções, catálogo, galeria, personalização e encomenda do PapeLemi.
- **Preservado:** identidade própria, catálogo publicado do Supabase, regras de preço/prazo/frete, carrinho, consentimento, RLS, ausência de pagamento real, AI Gateway e fluxo de publicação. Nenhum runtime, banco, migration, dependência, Lovable ou produção foi alterado.
- **Validação:** revisão documental do AGENTS.md, README, padrão anti-site genérico e arquivos de referência. Codex review da PR apontou somente a ausência deste checkpoint; este registro endereça esse apontamento. Sem testes funcionais, pois o diff é documental.
- **Em andamento:** PR #37 aberta, documentação aguardando revisão/merge normal.
- **Pendente:** revisar e integrar a PR #37 após a confirmação dos gates documentais. Implementação visual futura somente em escopo próprio, com baseline e QA responsivo/reduced-motion; não executar migração em massa.

- **Reconciliação 29/12/2026:** mantida a norma GEO constitucional posterior na main `f3cf0b50`; diretriz local vinculada à EncontreUm Platform §14 (`89c04475`). Apenas os três arquivos documentais da PR #37, nenhuma mudança de runtime ou de produção. F1/F2/F3.1/F4 seguem independentes e não homologadas por esta documentação.
