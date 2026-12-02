# Contrato — CTA e funil contextual de e-commerce da PapeLemi

**Data:** 02/12/2026  
**Aplicação:** Home, coleções/categorias, produto, kits, personalizados, carrinho, checkout, pedido e contato.  
**Natureza desta entrega:** governança documental; não altera runtime, schema, banco ou integrações.

## 1. Princípio

Cada CTA deve iniciar o próximo passo adequado à intenção e ao contexto da página. O CTA não deve descartar o produto, a personalização ou o carrinho e abrir uma conversa genérica.

O mecanismo de interface pode ser compartilhado; o contexto, os dados e as regras comerciais são próprios da PapeLemi. A jornada principal de encomenda continua sendo o fluxo de catálogo → carrinho → checkout já existente.

## 2. Contexto por tipo de página

- **Home:** manter a intenção da coleção/produto selecionado. CTAs genéricos de descoberta levam ao catálogo ou à seleção de uma coleção, não a um WhatsApp sem contexto.
- **Coleção/categoria:** preservar a categoria e, quando o visitante escolher um item, carregar o produto canônico correspondente. Não presumir produto ou personalização.
- **Produto:** preservar o slug/ID canônico e as opções reais de personalização publicadas no catálogo, além da quantidade escolhida. O servidor continua sendo a autoridade para produto, disponibilidade e limites dos campos.
- **Kits:** preservar o kit e a composição efetivamente cadastrada; não inventar itens, quantidades ou combinações.
- **Personalizados:** manter produto, ocasião, estilo e campos realmente suportados. Sugestões do assistente são editáveis e não substituem a validação server-side.
- **Carrinho:** apresentar os itens, quantidades e personalizações que o visitante escolheu; permitir revisar/editar/remover antes de avançar.
- **Checkout:** validar no servidor os produtos publicados, preços de referência, quantidade e personalização; coletar os dados necessários à encomenda e consentimento; exibir um resumo completo para revisão explícita antes de registrar.
- **Pedido:** preservar o identificador e o estado real do pedido. Ações devem ser específicas (consultar, corrigir ou pedir suporte), sem simular pagamento ou confirmação não ocorrida.
- **Contato:** quando a intenção for uma dúvida geral, preservar a origem e o assunto. Se o contato se referir a um produto, kit ou pedido conhecido, reutilizar esse contexto.

## 3. Fonte de verdade e isolamento

- O catálogo público publicado é servido pelo Supabase dedicado da PapeLemi através de `src/lib/shop.functions.ts`, escopado por `store_key = papelemi` e `published = true`.
- `src/data/catalog.ts` é somente fallback/demo/referência. Nunca deve ressuscitar produto ausente, não publicado ou resultado vazio do banco.
- A resolução de produto e limites de personalização ocorre no servidor; o cliente não pode injetar contexto de produto nem ampliar limites.
- Manter o banco dedicado da PapeLemi e seu isolamento de schema/tenant. Não centralizar o banco comercial com o Empório Lelecute.
- É proibido importar, copiar ou reaproveitar registros comerciais do Empório: produtos, kits, preços, pedidos, clientes, estoque, cupons, configurações, histórico, dumps ou credenciais.
- Reutilizar padrões de código, componentes ou lógica genérica não autoriza compartilhar dados, schema, credenciais ou registros comerciais entre os projetos.

## 4. Preços, frete e pagamentos

- Preços e prazos exibidos são referências e devem ser confirmados antes da produção, conforme a política já publicada.
- O frete é confirmado pela PapeLemi após revisar o CEP. Não inventar cotação, valor, prazo ou total final de entrega.
- O carrinho é client-side conforme a implementação atual; o servidor deve validar novamente os itens antes de registrar a encomenda.
- Não habilitar pagamento real nem exibir ação que sugira cobrança concluída enquanto a integração de pagamento não estiver conectada e formalmente aprovada.
- Não criar um novo caminho de checkout ou nova escrita no banco nesta diretriz. Reutilizar o fluxo de encomenda já existente.

## 5. WhatsApp e revisão

- WhatsApp não substitui catálogo, carrinho ou checkout nem pode ser o destino primário de um CTA que deveria registrar uma encomenda.
- Quando um fluxo realmente terminar em contato via WhatsApp, isso só ocorre depois de triagem contextual, resumo dos dados, revisão explícita e ação afirmativa do visitante.
- Preservar rota de origem, item/categoria/pedido e UTMs sanitizadas quando aplicáveis. Não incluir telefone, endereço, e-mail, dados de pedido, respostas livres ou outros dados pessoais em URL, analytics ou logs.
- Não enviar mensagem, criar pedido ou iniciar cobrança automaticamente.

## 6. Acessibilidade e comportamento

- Manter navegação por teclado, foco visível, foco inicial/retorno em dialogs, Escape para fechar quando apropriado, estados de carregamento/erro/vazio e suporte a leitores de tela.
- Preservar o contexto e o rascunho quando o visitante fechar e reabrir o fluxo, sem sobrescrever escolhas explícitas.
- Respeitar `prefers-reduced-motion`, SSR e os contratos de SEO existentes.

## 7. Homologação E2E

Quando houver alteração funcional no funil, validar em 390, 768 e 1440 px:

1. CTA de produto preserva produto canônico, personalização e quantidade.
2. CTA de coleção/categoria preserva a categoria e exige escolha explícita do produto quando necessário.
3. Kits preservam a composição real.
4. Carrinho e checkout mostram dados escolhidos e permitem revisão/correção.
5. O servidor rejeita produto não publicado, item inexistente ou personalização fora dos limites.
6. Frete permanece pendente de confirmação após análise do CEP; nenhum valor é inventado.
7. O resumo é revisado antes de registrar a encomenda.
8. Nenhum pagamento real é iniciado sem gateway conectado e aprovado.
9. Nenhuma navegação ou mensagem WhatsApp ocorre antes da revisão explícita.
10. O pedido é gravado somente pela operação existente e com consentimento.
11. Nenhum dado comercial do Empório é consultado ou importado.
12. Teclado, foco, Escape e reduced-motion funcionam corretamente.

**Esta documentação não autoriza alterações de runtime, schema, migrations, RLS, RPC, Auth, Storage, seeds, pagamentos ou banco hospedado.**
