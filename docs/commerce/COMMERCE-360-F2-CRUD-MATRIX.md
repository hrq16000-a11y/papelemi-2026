# Commerce 360 F2 — matriz CRUD administrativa

| Módulo | Criar | Consultar | Editar | Arquivar/excluir | Persistência | Autorização/isolamento | Estado |
|---|---|---|---|---|---|---|---|
| Empresa/tenant | Fora desta unidade | `public.stores` | Via cadastro autorizado futuro | Apenas arquivar | Supabase | Service/admin; `store_id`/`store_key` | AUSENTE nesta main |
| Loja | Fora desta unidade | `get_user_stores` | Contexto por RPC | `clear_store_context` apenas sessão | Supabase/session table | Membership `admin/editor` | PARCIAL em PR #33 |
| Usuários/equipe | Fora desta unidade | `public.user_roles` | Futuro servidor | Revogar membership | Supabase | Membership próprio/store | PARCIAL |
| Produtos | RPC/hook existente legado | Store-scoped | RPC existente | Lifecycle previsto | `papelemi_engine.products` | RLS + contexto ativo | Pendente integração |
| Variantes | Futuro | Futuro | Futuro | Arquivar | Engine | Contexto ativo | AUSENTE |
| Categorias | RPC/legado | Store-scoped | RPC/legado | Arquivar quando possível | Engine/public | RLS | PARCIAL |
| Imagens | Upload server | Por produto | Substituir | Remove somente sem uso | Storage | Permissão/owner | PENDENTE auditoria |
| Personalizações | Futuro | JSON/perfil | Futuro | Arquivar | Engine/public | Contexto/usuario | PENDENTE |
| Clientes | Futuro/legacy | Store-scoped | Futuro | Não excluir historicamente | Engine | RLS/próprio+store | PARCIAL |
| Endereços | No checkout | Conta própria | Conta própria | Excluir autorizado | Engine/public | Usuário + store | PENDENTE |
| Carrinho | LocalStorage/Round 1 | Local | Local | Limpar | Cliente | Sem pagamento | IMPLEMENTADO |
| Pedidos | Servidor/checkout | Store-scoped | Status server | Cancelamento/arquivo | Engine/public | RLS/role | PARCIAL |
| Pagamentos | Gateway futuro | Events server | Sem edição direta | Auditoria | Provider/engine | Service role | PENDENTE |
| Estoque | Futuro | Por variante/produto | Admin server | Ajuste auditado | Engine | Store/admin | AUSENTE |
| Financeiro | Futuro | Relatórios | Sem CRUD direto | Arquivamento | Engine | Admin+store | AUSENTE |
| Cupons | Legado admin | Público ativo/admin | Legado | Arquivar/desativar | Public/engine | Admin | PARCIAL |
| Promoções | Futuro | Store-scoped | Futuro | Arquivar | Engine | Admin | AUSENTE |
| Fretes | Config server | DTO server | Server | Não excluir credenciais | Engine/provider | Server/secret-safe | BLOQUEADO |
| Permissões | Administração backend | Roles autorizados | Server | Revogar | Public/engine | Membership | PARCIAL |
| Auditoria | Somente append | Admin+store | Proibida edição | Retenção | Engine/log | Admin/service | PENDENTE |

## Prioridade desta rodada

Implementada/entregue:
- contrato de sessão e storeRef;
- adaptador autenticado das RPCs;
- validação de UUID, sessão e confirmação cruzada;
- matriz documental dos módulos.

Não incluída nesta rodada:
- cadastro de lojas/empresas;
- migrar dados da Empório;
- alterar `supabase/migrations/`;
- aplicar RLS ou publicar no Supabase hospedado;
- CRUD completo dos demais módulos.
