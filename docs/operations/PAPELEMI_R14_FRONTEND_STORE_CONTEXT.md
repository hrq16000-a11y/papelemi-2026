# PapeLemi R14 — contexto administrativo de loja (frontend)

**Código:** PAPELEMI-FE-R14-STORE-CONTEXT-UI-20261201  
**Branch:** feat/papelemi-r14-store-context-ui-20261201  
**Base:** PR #34, HEAD 39227b054a4b18d9456302f641096a773ffaddb3  
**Escopo:** React, TypeScript, Tailwind, UX e cache administrativo.

## Resultado desta micro-rodada

- Criado um contexto administrativo tipado para lojas.
- Criada uma porta de integração injetável, sem implementar chamadas ao banco.
- Criado o seletor visual com DropdownMenu/Radix já existente no projeto.
- O seletor só apresenta opções recebidas pelo adaptador; sem adaptador, permanece oculto.
- A preferência local é isolada por usuário e armazenada somente em sessionStorage.
- O logout limpa preferência e cache administrativo.
- A troca exige confirmação do adaptador e remove o namespace de cache administrativo.
- Incluídos testes de contrato, troca, falha, autorização retornada e limpeza.

## Limite de contrato

A referência AdminStoreRef é opaca para o frontend. Não equivale a store_id, store_key, slug, tenant_id ou qualquer coluna do banco.

O adaptador recebe e devolve somente DTOs de interface:

- StoreOption: ref opaca, nome, URL opcional de logo e permissões booleanas.
- StoreSnapshot: lista autorizada e loja ativa.
- loadContext: recebe preferência opcional, que o servidor deve revalidar.
- switchStore: solicita troca e devolve o snapshot confirmado.

O Backend deverá mapear seu identificador canônico para ref e validar a autorização em cada operação. A preferência em sessionStorage nunca concede acesso.

## Arquivos

- src/emp-orio/contexts/AdminStoreContext.tsx
- src/emp-orio/components/admin/AdminStoreSwitcher.tsx
- src/emp-orio/pages/admin/AdminLayout.tsx
- src/test/admin-store-context.test.tsx

## Integração visual

O componente foi colocado na barra já existente de breadcrumbs/ações do AdminLayout. O Shell R1, sidebar, Drawer, navegação, header mobile e rotas permanecem preservados.

Como o adaptador oficial ainda não foi conectado, a interface não mostra lojas de demonstração, não simula troca e não altera o contexto operacional atual.

## Próxima etapa

R14.2 deverá conectar os hooks administrativos ao namespace de consulta por loja e ao adaptador aprovado pelo Backend. Não habilitar consultas/mutações multiloja até existir contrato e confirmação de isolamento no servidor.

## Restrições respeitadas

Nenhum SQL, migration, schema, tabela, coluna, RLS, RPC, trigger, credencial, permissão ou dado hospedado foi consultado ou alterado nesta rodada. Nenhuma dependência foi adicionada.
