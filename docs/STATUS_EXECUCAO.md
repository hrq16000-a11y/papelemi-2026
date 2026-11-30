# PapeLemi — status de execução

**Atualizado:** 30/11/2026 (BRT)  
**Repositório canônico:** `hrq16000-a11y/papelemi-2026`  
**Domínio:** https://www.papelemi.com.br  
**Branch de trabalho:** `feat/papelemi-home-motion-r1-20261130`  
**Base:** `74798fa131360e6ed388f538359e150a1e619578` (main / Production de referência)

## Diretriz universal — Evolução Viva 360°

Aplicar a todos os projetos ativos do ecossistema: aproveitar ao máximo, de forma visível e útil, os recursos de design engineering, motion design, interatividade, bibliotecas, skills e padrões de referência. Começar pela Home e avançar para navegação, páginas internas, componentes, formulários/funis e conteúdo. Cada projeto mantém identidade própria; não replicar templates. Usar o máximo de recursos pertinentes, não o máximo de efeitos indiscriminados.

## R1 — Home PapeLemi

**Estado:** implementação realizada em branch isolada; [PR #29](https://github.com/hrq16000-a11y/papelemi-2026/pull/29) aberta em Draft.  
**Escopo:** `src/routes/index.tsx`, `src/styles.css`, documentação.

### Feito nesta rodada
- Entrada coreografada do hero em dois grupos: texto e fotografia.
- Scroll reveal progressivo para seções da Home com IntersectionObserver.
- Microinterações de imagem, selo e CTA limitadas a ponteiro fino.
- Stagger curto e não uniforme nas coleções e passos de encomenda.
- Conteúdo permanece visível sem JavaScript, sem IntersectionObserver ou com reduced-motion.
- Easing compartilhado `--ease-out`; somente transform/opacity nas entradas.
- Links secundários dos cabeçalhos de seção ampliados para legibilidade.
- Nenhuma dependência de motion instalada.

### Recursos estudados e aplicados
- Emil Kowalski: `animate`, `choreograph`, `animation-performance`, `find-animation-opportunities` e padrões de `review-animations`.
- Reanimate: README e requisitos revistos; não instalado por ser um skill voltado a Claude Code, com primeira execução de aproximadamente 250 MB e dependências de captura. Usar quando houver referência externa específica a reconstruir frame a frame e ambiente compatível.
- CSS e IntersectionObserver nativos foram suficientes para esta superfície.

### Não alterado
Supabase, migrations, RLS, credenciais, catálogo, checkout, pagamentos, gateway de IA, SEO/metadata, canonical, sitemap, imagens, rotas e aplicação Empório Lele Cute.

## Conciliação com trabalho paralelo

- PR #18: documentação Emil/Design Engineering, sem runtime; permanece independente.
- PR #4: fonte de catálogo e assistente de frases; sem Home.
- PRs #8/#12/#13/#15/#16: motor operacional, administração, pedidos e pagamentos; escopos separados.
- Esta rodada parte da main `74798fa131360e6ed388f538359e150a1e619578`, não modifica branches operacionais e não reintroduz entregas já integradas.

## Publicação e validação

- **Implementado:** sim, na branch informada.
- **Commit:** registrado no histórico desta branch.
- **CI:** nenhum workflow do GitHub Actions associado ao HEAD foi retornado; o único status observado é Vercel.
- **Preview:** indisponível nesta tentativa; o check Vercel retornou failure com destino `upgradeToPro=build-rate-limit`. É um bloqueio de quota de build, não um diagnóstico de falha de código. Não repetir deploy até a quota permitir.
- **Production:** preservada no SHA de referência; nenhuma publicação declarada nesta rodada.

## Próximo checkpoint

1. Conferir CI e diff da PR da Home.
2. Quando o Preview oficial estiver disponível, revisar 390/768/1440, reduced-motion e interação.
3. Integrar e publicar somente após gates verdes e confirmação do estado do deployment.
4. R2: navegação/header e menu mobile; depois categorias, listagem e páginas de produto.

**Continuidade:** atualizar este arquivo a cada mudança de estado; não repetir auditorias ou implementar novamente o que já está em main/PRs paralelas.
