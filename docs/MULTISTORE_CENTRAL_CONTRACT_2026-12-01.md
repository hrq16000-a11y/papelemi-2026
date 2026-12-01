# Contrato mestre — Empório Lele Cute + PapeLemi multilojas
Data: 2026-12-01 | Checkpoint: PAPELEMI-MULTISTORE-CENTRAL-SOURCES-20261201
## Decisão explícita do proprietário
Um único motor derivado integralmente do Empório, um painel administrativo compartilhado, um login da Letícia e seletor de lojas. Um único Supabase central: projeto PapeLemi gpdpfoxpbferjwbppcmb. A direção da migração é Empório → PapeLemi, nunca o inverso. As vitrines mantêm domínios, temas, identidade, catálogo e configurações próprias. Novas lojas devem reutilizar o motor. Não reconstruir funcionalidades existentes nem duplicar painéis.
## Fontes recebidas e verificadas
- emporiolelecute(4).zip: 4.049.405 bytes, 1.555 entradas ZIP, 1.114 sob src, 120 sob src/pages/admin, 199 migrations SQL sob supabase/migrations. SHA256 b67eeee2ddfc8781a099025df92ff29df848f6ce1e58201a5a1332cd5145f51e. Contém .env: não copiar para Git ou expor valores.
- emporiolelecute_261125.backup(4).zip: 10.947.064 bytes, SHA256 fd4fb7634d663e251f40b5e71047648927b12c2b5d45c9fa65b8332039aa29c8. Contém emporiolelecute_261125.backup (10.946.908 bytes), assinatura PGDMP (arquivo PostgreSQL custom). Conteúdo lógico e completude ainda não homologados. Não restaurado.
- Originais anexados à conversa do projeto Papelemi em 01/12/2026. Este manifesto não substitui armazenamento privado durável; providenciar cofre privado com acesso restrito e checksum antes da migração. Nunca publicar dump, .env, PII, tokens ou dados comerciais no Git.
- Repositórios: hrq16000-a11y/emporiolelecute-2026 e hrq16000-a11y/papelemi-2026. PapeLemi PR #13 a2917faf e #31 5583ce1 (Draft, não integradas na última verificação).
## Contrato de implementação
Reutilizar código, rotas, componentes, regras comerciais, RPCs, funções, triggers, RLS, storage e integrações existentes. Comparar snapshot com Git e preservar evolução posterior. Separar marca/tema do motor. Autenticação central e autorização por associação usuário-loja; seletor não constitui autorização. Escopo de loja imposto no servidor e banco, inclusive consultas, mutações, RPCs, storage, caches, jobs e integrações. Isolar pedidos, produtos, clientes, estoque e configurações; não misturar dados. Preservar IDs e relações quando possível, mapear colisões e validar contagens/integridade. Não pressupor que dump inclui objetos de storage, segredos, configuração de Auth ou funções externas; inventariar separadamente. Nunca restaurar diretamente sobre produção nem sobrescrever dados PapeLemi.
## Coordenação
Frente banco existente é responsável por inventário offline do dump, comparação com migrations, contrato de tenant, staging, importação controlada, backup e rollback. Esta frente documental não executa SQL nem altera Supabase. Respeitar AGENTS.md e gestão de migrations via Lovable quando aplicável; sem Max Mode ou fila. Empório permanece operacional até homologação e autorização de cutover. Sem merge/deploy nesta rodada documental; publicação Empório manual conforme AGENTS.
## Rodadas
1. Consolidar motor original e fontes; inventariar somente deltas.
2. Integrar contexto de loja, login e seletor com contrato do banco; tema por loja, sem mocks.
3. Restaurar/importar em ambiente isolado pela frente banco, reconciliar dados, testar acesso cruzado negado, validar todos os módulos e migração/cutover com rollback. Só então publicar mediante gates e autorização.
## Estado
Feito: decisão registrada, ZIPs inspecionados estruturalmente e hashes calculados. Em andamento: documentação espelhada em branches próprias. Pendente: armazenamento privado durável, inventário lógico do backup, conciliação com frente banco, implementação e homologação multilojas. Nenhuma migração, alteração runtime ou publicação realizada nesta rodada.
