# Cinematic Motion 360° — alinhamento de experiência digital

**Data:** 12/12/2026  
**Status:** diretriz documental complementar; não representa implementação, migração visual, merge ou publicação.

## 1. Objetivo e precedência

Registrar no PapeLemi o padrão global de experiência solicitado pelo responsável: novos portais, páginas comerciais e redesigns materiais devem ter direção de arte própria, movimento intencional, interatividade útil e acabamento profissional. Motion é parte da experiência e da identidade, não um conjunto de efeitos acrescentado ao final.

Este documento soma a `AGENTS.md`, `docs/skills/ANTI_GENERIC_EXPERIENCE.md` e aos contratos existentes de catálogo, Supabase, carrinho, encomendas, privacidade, SEO, acessibilidade e publicação. Não substitui nem flexibiliza nenhuma regra local. É documental e não autoriza mudanças de runtime, dependências, banco, pagamentos, Lovable, domínio ou produção.

A coordenação transversal segue [EncontreUm Platform §14](https://github.com/hrq16000-a11y/encontreum-platform/blob/89c044755ccf2dd3658e460e2d9574139880217d/docs/UNIVERSAL-ECOSYSTEM-CORE.md#14-alinhamento-dos-portais-e-adoção-do-motor--28122026) (versão observada `89c04475`): engenharia e critérios compartilhados, identidade e conteúdo próprios por loja. Esta adaptação não é contrato de API nem prova de adoção funcional do motor de comércio. A precedência GEO posterior em `AGENTS.md` permanece integral.

## 2. Referências estudadas — princípios a adaptar

As referências são repertório de recursos e estrutura. Não copiar identidade, layout, assets, texto, código, coreografia completa ou fluxo comercial.

| Referência | Evidência observada | Aplicação conceitual ao PapeLemi |
|---|---|---|
| [Site Andrade](https://siteandrade.com.br/) + gravações mobile e desktop fornecidas | Abertura audiovisual opcional, som desligado por padrão e botão para pular; texto progressivo, efeitos gráficos de tecnologia, demonstrações de interface e navegação contínua após a abertura. | Usar aberturas opcionais somente em campanhas que justifiquem; revelar títulos e apresentar produto/coleção com narrativa curta. Não atrasar catálogo, preço ou ação de encomenda. |
| [Mabiê](https://mabieds.com.br/) + HTML/CSS/JS fornecidos | Hero editorial com cartões de produto em profundidade, anel tipográfico, progress bar, marquee, reveals, trilho horizontal, tilt/glare, lightbox e drawer de sacola. | Referência especialmente útil para vitrine de produtos, galeria, trilhos, enquadramento fotográfico, feedback de sacola e continuidade entre descoberta e encomenda. Adaptar ao catálogo e à identidade PapeLemi, sem replicar a composição da Mabiê. |
| [Clicks Designer](https://clicksdesigner.com/) | Organização da proposta, portfólio, etapas, segurança/infraestrutura, benefícios e CTA ao longo da narrativa. | Clareza de apresentação, demonstração de coleções, processo de encomenda compreensível e confiança. Não importar promessas, dados ou infraestrutura de terceiros. |

## 3. Padrão mínimo por superfície

O padrão mínimo é uma experiência autoral e funcional, não a mesma animação em toda a loja.

### 3.1 Home, campanhas e coleções

Avaliar:

- Hero editorial que una marca, fotografia e proposta; tipografia com reveal quando melhorar a hierarquia.
- Revelação de imagem e ritmo de seções, sem esconder produto ou CTA.
- Composição de coleção com textura, fotografia e movimento compatíveis com papelaria personalizada.
- Trilhos horizontais somente quando agregarem descoberta e tiverem controles, teclado e alternativa de rolagem acessíveis.
- Uma a três assinaturas visuais/motion próprias por página material, ligadas ao produto, ocasião ou coleção.
- Microinterações em seleção, personalização, galeria, sacola e CTA.
- Marquee, parallax, 3D ou abertura audiovisual são opcionais e exigem justificativa; não são checklist.

### 3.2 Produto, personalização, carrinho e encomenda

- Fotografia, variações e personalização devem continuar legíveis e acionáveis sem hover ou animação.
- Galeria/lightbox deve oferecer fechar, anterior/próxima, teclado, foco e descrição acessível.
- Drawer da sacola pode usar transição curta, mas precisa manter foco, Escape, total, itens, quantidades e ações compreensíveis.
- Feedback de adicionar/remover/atualizar deve ser explícito; movimento nunca é o único sinal de sucesso ou erro.
- Não animar ou ocultar preço, prazo, opções, disponibilidade, frete, consentimento ou CTA.
- Checkout/encomenda e painel administrativo priorizam estabilidade e velocidade, não efeitos cinematográficos.

## 4. Níveis de aplicação

1. **Essencial — obrigatório avaliar:** feedback de foco/press, estados de formulário e carrinho, navegação responsiva, reveals proporcionais e reduced-motion.
2. **Narrativa editorial/comercial — quando pertinente:** imagem em reveal, sequência de coleção, progressão de conteúdo, transição entre capítulos e trilho horizontal acessível.
3. **Espacial/avançado — excepcional:** perspectiva 3D, canvas/WebGL ou objetos interativos apenas quando melhorarem a apresentação do produto, com fallback estático e custo medido.

Cada capacidade deve ser marcada como `REQUIRED`, `OPTIONAL` ou `NOT_APPLICABLE`, com justificativa. Não padronizar uma única coreografia entre clientes ou coleções.

## 5. Contratos inegociáveis do PapeLemi

- Preservar o catálogo público vindo do Supabase dedicado, escopo `store_key = papelemi` e `published = true`; o fallback de referência não pode ressuscitar produtos ausentes/não publicados.
- Não inventar preço, estoque, prazo, frete, disponibilidade, avaliações ou condições de pagamento. Dados de catálogo e encomenda permanecem sob os contratos existentes.
- Carrinho continua no contrato atual; não ativar pagamento real nem criar integração financeira como efeito colateral visual.
- Contexto de personalização continua resolvido no servidor; nunca confiar em contexto de produto/categoria enviado pelo cliente para contornar limites.
- Preservar privacidade, consentimento, RLS, autorização do painel, SEO, canonical e dados estruturados coerentes com o conteúdo visível.
- Não alterar migrations, Supabase, secrets, AI Gateway, conectores ou controles Lovable nesta diretriz.
- Preferir CSS, primitives e APIs nativas. Não instalar catálogo inteiro de componentes ou segunda biblioteca de motion sem ganho e licença verificados.
- Conteúdo essencial e ações devem funcionar sem JavaScript de animação.

## 6. Acessibilidade, mobile e desempenho

Validar 320/390/768/1440 px, teclado, foco visível, Escape, leitores de tela, toque, zoom, textos longos, overflow e `prefers-reduced-motion: reduce`.

Em reduced motion: remover loops, parallax, tilt e deslocamentos longos; conteúdo fica imediatamente disponível. Em mobile: não depender de hover, reduzir efeitos pesados e preservar scroll nativo e alvos de toque.

Priorizar `transform`, `opacity` e `clip-path` limitado. Evitar animações de layout, blur pesado, reflow contínuo e mídia bloqueante. Medir LCP, CLS, INP, bundle e main thread quando o escopo justificar.

## 7. Registro e execução

Para cada futura mudança material, registrar: creative brief, motion profile, 1–3 signature moments, capabilities avaliadas, fallback mobile/reduced-motion, dependências/licenças, evidência antes/durante/depois e gates locais.

**Estado desta atualização:** somente diretriz documental. Nenhum runtime, catálogo, banco, migration, carrinho, pagamento, integração, configuração Lovable ou produção foi alterado. Implementação futura exige escopo próprio, testes proporcionais e publicação conforme os contratos do PapeLemi.
