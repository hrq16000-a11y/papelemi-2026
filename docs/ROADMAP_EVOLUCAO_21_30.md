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

## Continuidade R26 — assistente de frases (#4)

- Frente residual reconciliada sobre main `74798fa131360e6ed388f538359e150a1e619578`, preservando o histórico da #4 (`64eb3c82d2f08dd28571494b0c806153e61decec`) e as entregas #25–28. Produção de referência: `dpl_9WXyCgcwojKHWGQAWBnNeiH1jffH`, READY no domínio oficial.
- Assistente utiliza a consulta canônica de produto publicado da loja PapeLemi; ausência, despublicação, configuração inválida, duplicada ou indisponibilidade do catálogo não geram frases. O limite efetivo é o menor entre cliente e campo oficial; reticências contam no limite. Nenhuma consulta ao catálogo estático.
- Validação isolada local: 64 asserções PASS usando Node com remoção de tipos, sem banco, gateway ou dados de clientes. Seis testes Vitest adicionados ao gate normal de build; build/preview/merge e produção deste candidato ainda dependem da validação do HEAD reconciliado. Não foram efetuadas chamadas de IA nem alterações ao Supabase.
- Próxima ação executável: confirmar build/preview do HEAD, homologar o bloqueio negativo sem gateway e preservar 404/SEO e fluxo comercial publicado; integrar somente se todos os gates estiverem verdes. Listagens SSR e alterações de checkout da branch histórica permanecem pendentes de homologação separada; não reaplicar código público já integrado nem mexer no Empório.
