# Padrão anti-site genérico — direção de arte e motion
Atualização de escopo da R8/10 (27/11/2026). Normativo para decisões de UI; complementa AGENTS.md e gates locais; não autoriza alterações indiscriminadas nem quebra de identidade, publicação, pagamentos, DNS, banco, RLS, segredos ou funis.

## Referências de trabalho
- [TasteSkill](https://www.tasteskill.dev/) / [fonte](https://github.com/Leonxlnx/taste-skill): briefing, direção de arte, composição e referências visuais adequadas à marca, seleção de mídia autêntica, hierarquia e revisão no navegador. Reprovar a silhueta de template repetido (hero central com selo, grade homogênea, gradiente/glow e CTA indistinguíveis). Não banir padrões funcionais úteis.
- [Transitions.dev](https://transitions.dev/skill): revisar o inventário antes de editar; selecionar transições por estado (feedback, dropdown ancorado, modal, abas, ícone, confirmação, tilt) e tokenizar entrada/saída; explicar cada efeito com antes/durante/depois. Preferir CSS e primitives existentes.
- [React Bits](https://reactbits.dev/) / [fonte](https://github.com/DavidHDev/react-bits): catálogo exploratório de componentes, text/micro interactions, fundos e 3D; selecionar só o padrão pertinente ao produto, adaptar à identidade e testar custo. Conferir licença da versão e condições comerciais antes de reutilizar código. Não copiar elementos Pro, não instalar em massa.
- [Emil Kowalski](https://github.com/emilkowalski/skills): motion deve ter motivo, duração curta para ação frequente, interrupção natural, transform/opacidade, foco, suporte a reduced-motion.
Status: princípios estudados/adotados; nenhuma instalação externa, CLI ou script remoto executado, nenhuma dependência comprada. Em adoção de código, registrar fonte, versão/SHA, licença, dependências, impacto e alternativa estática antes de PR.

## Procedimento de trabalho (usar em cada mudança visual)
1. Auditar primeiro: ler página inteira, rotas, fontes, AGENTS e dados reais; comparar desktop/mobile e estado atual público; definir a jornada e CTA principal.
2. Redigir mini-direção de arte específica: público, problema, proposta, composição, tipografia, paleta existente, fotografia real e 3 palavras que definem a marca. Justificar por que não se parece com as outras marcas. Preservar logotipo, identidade, material autorizado e copy factual.
3. Desenhar ritmo e contraste entre seções: escala tipográfica legível, respiro, contraste, composição assimétrica quando fizer sentido, imagem com intenção e tratamento editorial. Evitar excesso de cards iguais, chips, ícones ornamentais, gradientes, slogans genéricos e números fictícios. Não substituir design consolidado só para aplicar uma biblioteca.
4. Selecionar 1–3 momentos assinados por página: conteúdo legível antes/depois, sem prender scroll, sem ocultar a primeira dobra; microfeedback 100–180ms; entrada contextual 180–300ms ease-out; saída curta. 3D não é obrigação: em loja/editorial pode enriquecer foto ou galeria, em busca/urgência manter leve. Não animar dimensões de layout ou filtros caros em loop. Preferir transform/opacidade, evitar transition: all.
5. 3D: área estável e hit target fixo; tilt limitado a cerca de 3–5 graus e profundidade visual moderada; só hover fine pointer, reset ao sair, foco estático, touch sem efeito, respeitar reduced-motion. Nenhum WebGL/três.js obrigatório, nenhum loop ou parallax por default. Sem esconder preços, resultados ou controles.
6. Conferir 320/390/768/1440, navegação touch/teclado, foco, contraste, texto sempre visível, estados loading/empty/error/success, redução de movimento e links; comparar antes/depois com mídia real. Validar build/testes/gates locais e integridade SEO, conversão e performance. Evidências e exceções em PR, sem afirmar PASS sem teste. 
7. Publicar somente a origem comprovada, após homologação exigida pelo projeto. Preservar o último deploy saudável; não alterar configurações para contornar o gate.

## Critério de rejeição
Sem roteiro de arte próprio, sem hierarquia e evidência da jornada, com template replicado, foto/estatística fictícia, motion compulsório ou regressão de acessibilidade/performance: devolver para revisão. Qualidade não se mede pelo número de efeitos. A aplicação é incremental, sem 11ª rodada e sem importar o esqueleto visual de outro projeto.

## Aplicação local — PapeLemi
Catálogo editorial de papelaria, textura e fotografia das peças, navegação pelo momento e coleção, sem 3D gratuito. Manter dados de demonstração rotulados, regras de encomenda, privacidade, carrinho e pagamentos desativados.

## Evidência R8/10
Base main e produção f29417de4ead641d0b2b275535a963208b2360a3. Home pública revisada integralmente: fotografia real da caderneta, layout bipartido repetido, textos secundários diminutos, cards com texto sobre imagens. Candidato: hero como folha de catálogo com imagem enquadrada e legenda, hierarquia editorial, CTA descobrir e âncora de encomenda com 44px, coleção com fotos e títulos abaixo sem overlay; microfeedback discreto CTA/seta, FAQ e informação mais legível. Nenhum dado de catálogo, pagamento, backend ou metadado alterado. Vitest 1/1 e Vite/Nitro client/server build PASS. Chromium local 320,390,768,1440: H1 único, sem overflow/pageerrors, 4 categorias, link /loja, âncora, FAQ teclado, redução. Sem credenciais locais Supabase: somente catálogo fallback; sem encomenda real. Revisão visual 390/1440 efetuada.


## R1 — Home com motion editorial (30/11/2026)
- **Branch:** `feat/papelemi-home-motion-r1-20261130` • **Base:** `74798fa131360e6ed388f538359e150a1e619578`.
- **Direção:** preservar a Home de catálogo editorial PapeLemi; o movimento acompanha fotografia, coleções e narrativa de encomenda, sem transformar o e-commerce em espetáculo.
- **Implementado:** entrada de hero em dois grupos (texto e fotografia); scroll reveal com IntersectionObserver para cabeçalhos, coleções, produtos, narrativa, passos, CTA, privacidade e FAQ; hover de imagem e seta apenas em `hover:hover` + `pointer:fine`; stagger curto e não uniforme somente na coleção e nos passos.
- **Princípios Emil efetivamente aplicados:** uma entrada por contêiner; sequência curta com lead/support; transform/opacity; easing ease-out; hover restrito a ponteiro fino; conteúdo disponível sem JavaScript; `prefers-reduced-motion`; sem `transition: all`, sem `will-change`, sem nova biblioteca.
- **Reanimate:** README oficial revisado; licença MIT. Não instalado/executado nesta rodada: o skill é direcionado ao Claude Code, requer Bun 1.1+ e macOS/Linux, e a primeira execução instala ffmpeg e Chromium Playwright (aprox. 250 MB). Não é necessário para criar motion original com os recursos já disponíveis; reservar para reconstrução frame a frame de uma referência específica em ambiente compatível.
- **Não alterado:** catálogo/Supabase, migrations, RLS, checkout, pagamentos, IA, rotas, metadados, canonical, sitemap, mídia e dados.
- **Validação:** implementação em branch isolada; CI/Preview pendentes. Não declarar publicação nem Production até evidência própria desta branch.
