<!-- LOVABLE:BEGIN -->
> [!IMPORTANT]
> This project is connected to [Lovable](https://lovable.dev). Avoid rewriting
> published git history — force pushing, or rebasing/amending/squashing commits
> that are already pushed — as it rewrites history on Lovable's side and the
> user will likely lose their project history.
>
> Commits you push to the connected branch sync back to Lovable and show up in
> the editor, so keep the branch in a working state.

## What Lovable manages

Rules outside this block are the project's own. Change the pieces below in
Lovable, not by hand. With the [Lovable MCP](https://mcp.lovable.dev)
connected, `send_message` asks Lovable to do it; otherwise ask the user to
use the editor.

- **Database.** Do not add or edit `supabase/migrations/` or `drizzle/`.
  Ask Lovable to change the schema.
- **Generated files.** Do not edit a file whose header says it is automatically
  generated.
- **AI gateway.** Keep model calls on Lovable's gateway, and keep
  `LOVABLE_API_KEY` out of browser code.
- **Connectors.** Lovable provides native connectors. `list_connectors` shows
  which are enabled; `add_connector` only returns the dashboard link. When a
  connector is enabled, calls go through the connector gateway and need
  `LOVABLE_API_KEY`. When Lovable does not provide one, users can bring their
  own key and store it in Secrets.
- **Secrets.** Lovable manages them. Do not put secret values in the repo.
<!-- LOVABLE:END -->

## Project rules
- Public category and product pages must expose a `BreadcrumbList` only when its hierarchy matches visible navigation and real catalog relationships. The home page must not receive a fabricated breadcrumb. Keep Product JSON-LD separate and never add unverified `Offer`/price data.
- The published public catalog is sourced from the dedicated Supabase through `src/lib/shop.functions.ts`, scoped to `store_key = papelemi` and `published = true` for products. `src/data/catalog.ts` is fallback/demo/reference only and must never resurrect missing, unpublished or empty database results. Product personalization is resolved server-side from the published catalog.
- AI phrase suggestions run only in the `suggestPhrases` server function (`src/lib/ai.functions.ts`) via the Lovable AI Gateway SDK; never call models from browser code.
- Cart is client-side (localStorage) for round one; no real payments until a gateway is approved.
- AI writing context (styles, occasions, per-category/product profiles) lives in `src/data/ai-config.ts`; the server resolves the product and field limit from the catalog by slug, so clients cannot inject product context or exceed field limits.

## Padrão anti-site genérico — R8/10
- Para trabalho visual autorizado, ler `docs/skills/ANTI_GENERIC_EXPERIENCE.md` antes do código. TasteSkill, Transitions.dev, React Bits e Emil Kowalski são referências de princípios; as regras específicas do projeto prevalecem.

## Padrão universal de contato e seleção contextual (27/11/2026)

- **Privacidade e identidade:** não publicar faixas decorativas de “Informações de contato” com e-mail operacional, cidade/endereço da operação, nome institucional antigo (Ping Soluções) ou cartões redundantes. Usar a marca própria do projeto e o canal/funil oficial existente. Não substituir a razão social por um nome inventado: aguardar a nova identidade confirmada. Distinguir informação promocional de identificação legal obrigatória, requisitos do comércio, privacidade/LGPD, endereço de cliente/loja autorizado e área geográfica de atendimento/SEO; preservar contratos e dados privados, sem alterar CNPJ, termos, integrações ou dados de terceiros por inferência.
- **Funil contextual em popup:** em CTAs de atendimento, orçamento, suporte, indicação ou cadastro, abrir o fluxo canônico sobre a página de origem (dialog/modal acessível, sheet no mobile quando adequado). Não navegar para uma página de contato como caminho comum. Preservar a rota e posição de scroll e capturar origem/posicionamento, especialidade, problema, objetivo, cidade/UF/bairro, modalidade/urgência apenas quando realmente conhecidos pela rota/ação ou selecionados pelo visitante. Reaproveitar contexto existente; não perguntar novamente nem obrigar a selecionar o que já foi confirmado. Permitir revisar/corrigir antes do envio. Manter link direto existente como fallback SSR/sem JS ou entrada deliberada, sem duplicar funil. Foco inicial e retorno ao gatilho, Escape, scroll interno, acessibilidade/teclado e reduced-motion; não perder rascunho por fechamento acidental.
- **Seleção inteligente universal:** para campos de escolha pesquisáveis (objetivo, especialidade, categoria, município, UF/bairro, serviço/produto, filtros e seletores administrativos compatíveis), permitir digitação + sugestões/autocomplete + seleção; não exigir percorrer catálogos extensos. Preferir componente combobox acessível já existente ou nativo comprovado; busca tolerante a caixa/acentos e sinônimos do catálogo, resultados priorizados e limitados, grupos quando úteis, estados vazio/loading/erro, navegação ↑/↓/Enter/Escape, toque e foco. Escolha automática somente quando correspondência inequívoca e confirmável, sem fingir decisão do visitante; guardar IDs canônicos, texto livre apenas onde permitido, e opção “Outro”/manual. Para escolhas pequenas, priorizar clareza e interação simples; quando compatível, permitir digitar. Preservar validação no servidor, catálogos, permissões, consentimento e contratos de checkout.
- **Contexto e dados:** prioridade = escolha explícita do visitante > contexto inequívoco da página/gatilho > defaults seguros; nunca sobrescrever edição ou inferir cidade/especialidade desconhecida. Origem imutável da abertura, UTM/atribuição sanitizadas; não incluir respostas, endereço, e-mail, telefone, dados privados, tokens ou texto livre em URL, analytics ou logs. Não armazenar ou enviar automaticamente; preservar as regras locais existentes de persistência autorizada, preços, revisão, consentimento e canal oficial.
- **QA/GO:** 390/768/1440 + teclado, reduced-motion, texto longo, lista de 100+ itens, pesquisa com/sem acento, vazio, seleção/auto-preenchimento explícito, edição/retorno, abrir/fechar na origem, contexto de serviço/cidade/problema e quatro intenções aplicáveis; nenhum envio real em QA. Preservar SSR, canonical, sitemap, SEO, LCP, acessibilidade, segurança, regras comerciais e isolamento por marca.
- **Execução:** norma permanente, não implementação estrutural automática. Inventariar os seletores/CTAs existentes, reutilizar a triagem/modal/combobox realmente compatível, integrar em micro-PR própria por projeto na futura rodada dedicada e publicar só com gates locais e confirmação. Não instalar dependências nem rodar agente/fila/Max do Lovable para esta documentação.



## Funil contextual de e-commerce — PapeLemi (02/12/2026)

- Contrato específico: [docs/CONTRATO_CTA_FUNIL_PAPELEMI.md](docs/CONTRATO_CTA_FUNIL_PAPELEMI.md). Aplicar aos CTAs de Home, coleções/categorias, produto, kits, personalizados, carrinho, checkout, pedido e contato.
- O contexto é o da página e do item escolhido: produto/slug canônico, opções de personalização permitidas no catálogo, quantidade, prazo de referência e intenção de entrega/retirada. Reutilizar escolhas confirmadas; não obrigar o visitante a repetir dados nem inventar opções.
- Catálogo publicado é lido somente pelo backend dedicado PapeLemi, via `src/lib/shop.functions.ts`, escopado por `store_key = papelemi` e `published = true`. `src/data/catalog.ts` permanece fallback/demo/referência e nunca pode ressuscitar produto ausente, não publicado ou resultado vazio. O servidor resolve produto e limites de personalização.
- Carrinho e checkout seguem o fluxo já existente: validar novamente itens/preços/personalização no servidor, apresentar resumo revisável e registrar a encomenda pela operação existente, com consentimento. Frete só é confirmado pela PapeLemi após revisar o CEP; não inventar cotação, prazo ou total final.
- Não habilitar pagamento real nem apresentar CTA que sugira cobrança concluída enquanto o gateway não estiver conectado e formalmente aprovado. Não substituir a encomenda persistida por conversa genérica no WhatsApp. Se houver contato via WhatsApp, ele é posterior à triagem, ao resumo e à revisão explícita.
- **Isolamento obrigatório:** manter o banco Supabase dedicado da PapeLemi e o escopo nativo `store_key = papelemi`. Não centralizar nem compartilhar schema/tabelas comerciais com o Empório Lelecute. Não importar/copiar produtos, kits, preços, pedidos, clientes, estoque, cupons, configurações, histórico, dumps ou credenciais do Empório. Reutilização de código/contratos não autoriza transferência de dados.
- Não alterar migrations, Drizzle, schema, RLS, RPC, Auth, Storage, seeds ou banco hospedado nesta diretriz documental. Mudanças de schema continuam sujeitas ao fluxo de governança Lovable já definido no bloco acima e à autorização específica aplicável.
- QA obrigatório quando o funil for implementado/alterado: 390/768/1440; contexto correto de produto/categoria/kit; personalização validada no servidor; quantidade; carrinho/checkout; frete sem valor inventado; resumo e consentimento; encomenda persistida; ausência de pagamento real; nenhum WhatsApp antes da revisão; teclado, foco, Escape e reduced-motion. Usar apenas encomenda sintética controlada em homologação, sem clientes reais.

## Contrato de evolução do motor de atendimento e CRM (28/11/2026)

- Norma permanente e plano pós-ciclo visual: [docs/CONTRATO_MOTOR_ATENDIMENTO_E_CRM.md](docs/CONTRATO_MOTOR_ATENDIMENTO_E_CRM.md). Regras de cidade/bairro/UF contextual, classificação de modalidade, evidência necessária, persistência privada antes do WhatsApp, Google Sheets/CRM e CTA acessível. Respeitar o perfil local e os contratos vigentes. Registro documental; execução somente após concluir o ciclo visual atual.

## Contrato de SEO, descoberta por IA e inteligência comercial — Rodadas 21–30 (28/11/2026)

- Norma permanente: [docs/CONTRATO_SEO_CONHECIMENTO_IA.md](docs/CONTRATO_SEO_CONHECIMENTO_IA.md). Executar em micro-rodadas, começando por imagens sociais/metadata; depois Schema.org com auditoria, SEO técnico, conhecimento, preços reais, recomendações, simulador, analytics, autoridade temática e consolidação. Respeitar a aderência local, privacidade, dados reais, gates atuais e autorização específica de custos. Documentação não equivale a alteração funcional, merge, deploy, indexação ou recomendação por IA.

## Continuidade operacional — feito, em andamento e pendente (29/11/2026)

- Regra permanente: antes de cada intervenção, conferir AGENTS.md, documentação/roadmap local, HEAD da branch oficial, PRs/commits/checks e estado de publicação, conciliando as frentes paralelas. Respeitar escopo reservado, particularidades e infraestrutura deste projeto; não misturar dados, código ou credenciais de outros projetos.
- Atualizar o registro de evolução existente ao iniciar, durante mudanças de estado, ao pausar e ao finalizar cada micro-rodada: **feito** (evidências), **em andamento** (frente/responsável quando identificado, base/branch/PR, escopo/arquivos e próxima validação), **pendente** (prioridade e próxima ação), **bloqueado** (causa e pré-requisito). Se não houver registro equivalente, adotar `docs/STATUS_EXECUCAO.md`. Preservar histórico e decisões; não duplicar roadmaps ou criar painéis paralelos.
- Separar planejado, implementado, validado, integrado à branch oficial, sincronizado quando aplicável, publicado e homologado. Registrar SHA/PR, gates e resultados, evidência de produção, rollback seguro, pendências e contagem real de rodadas; não presumir sucesso nem inventar evidência. Ao retomar, usar esse checkpoint e atualizar somente o delta.
- Não repetir auditorias/implementações homologadas, não interromper trabalho alheio nem sobrescrever arquivos de outra frente; reconciliar diffs e contratos antes de merge. Micro-rodadas e QA proporcional; publication gate vigente e host autorizado de cada projeto. Documentação não equivale a release; sem credenciais/PII e sem fila/Max Mode Lovable ou gasto adicional presumido.

## Norma constitucional — localização automática do visitante (14/12/2026)

- Aplicação obrigatória em páginas, portais, cadastros, formulários, funis, assistentes, buscas e checkouts do ecossistema. Contrato canônico: [Contrato Universal de Localização Automática](https://github.com/hrq16000-a11y/encontreumtecnico/blob/main/docs/CONTRATO_UNIVERSAL_LOCALIZACAO_AUTOMATICA.md). Inventário e rollout: [STATUS_LOCALIZACAO_UNIVERSAL_20261214.md](https://github.com/hrq16000/zeroweb-2026/blob/main/docs/STATUS_LOCALIZACAO_UNIVERSAL_20261214.md).
- Resolver **município + UF como um único par geográfico**, preferencialmente com ID oficial IBGE. É proibido manter cidade e UF como campos livres independentes sem validação de correspondência. A seleção manual também deve escolher o par no mesmo catálogo pesquisável.
- Precedência: escolha explícita/correção do visitante > contexto inequívoco da página ou fluxo > localidade previamente confirmada > sugestão silenciosa GeoIP/rede. GeoIP é aproximado: só auto-selecionar quando país, município e UF forem coerentes e validados; VPN, rede móvel/NAT, IP corporativo ou resultado ambíguo não autorizam inventar uma cidade.
- A detecção IP/rede deve acontecer em segundo plano, sem bloquear SSR/renderização e sem acrescentar etapa, modal ou pergunta. Preencher automaticamente quando houver confiança; manter correção simples e discreta. Se não houver confiança, oferecer um único seletor pesquisável como fallback. Nunca usar cidade aleatória, DDD ou prefixo telefônico para inferir município.
- GPS é último recurso: não solicitar permissão no carregamento, ao rolar a página ou por componente invisível. Reutilizar permissão já concedida somente quando permitido pelo contrato; pedir nova autorização apenas após ação explícita e explicação breve. Se negado/indisponível, permitir seleção manual sem bloquear o fluxo.
- Distinguir a região do visitante do território da empresa, área real de atendimento e endereço de entrega. Em formulários empresariais (incluindo GEO Intelligence 360°), a região do visitante pode ser o preenchimento inicial sugerido, mas deve ser corrigível e não pode ser gravada como sede/área da empresa sem confirmação. Em checkout, pode sugerir município/UF; nunca inferir rua, número, bairro ou endereço de entrega.
- Reaproveitar a mesma resolução durante a sessão/fluxo; nunca repetir a pergunta se a localidade já foi confirmada. Uma alteração manual explícita não pode ser sobrescrita por uma resposta GeoIP tardia.
- Minimização: não persistir nem enviar IP bruto, coordenadas GPS, identificadores da operadora ou endereço preciso em lead, URL, analytics ou logs. Quando necessário, manter somente município, UF, ID IBGE e procedência mínima; coordenadas usadas para reverse geocoding devem ser descartadas imediatamente. Município/UF não é dado sensível por si só; associado a pessoa identificável pode ser dado pessoal comum e continua sujeito à finalidade e minimização da LGPD.
- Validar o par também no servidor. Falha/indisponibilidade do provedor não pode bloquear o funil, alterar a cobertura comercial ou gerar uma localidade fictícia. Não introduzir provedor pago, banco novo ou custo recorrente sem autorização.
- QA obrigatório: Curitiba/PR e Palmas/TO; pares incompatíveis rejeitados; cidade homônima; VPN/rede móvel; GeoIP indisponível; país diferente; correção manual antes/depois da resposta assíncrona; permissão GPS negada; navegação por teclado; 390/768/1440; SSR/sem JS. Não realizar submissão real em QA.
