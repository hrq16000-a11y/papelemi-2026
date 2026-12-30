# Commerce 360 F2 — primeira unidade funcional backend administrativo

## Estado executivo

**IMPLEMENTADO no repositório remoto de referência:** a cadeia de PRs #33/#34/#35 versiona o contrato R14.2, mas nenhuma dessas PRs está integrada à `main`. A branch atual foi criada sobre `main`.

**IMPLEMENTADO nesta branch:** adaptador testável por injeção para as três RPCs, validação de sessão, UUID, resposta confirmada e testes sintéticos de autorização no cliente.

**PARCIAL nesta branch:** contrato SQL versionado separadamente para resolução/avalidação local. Ele não cria uma migration ativa e não foi aplicado.

**AUSENTE nesta branch:** migration nova, RLS no esquema atual e teste local pgTAP para o contexto multiloja.

**BLOQUEADO:** aplicação/mutação do banco hospedado e reconciliação final das branches dependentes.

**DUPLICADO:** os contratos já aparecem na PR #33 e no contrato da PR #35; este documento consolida a F2 sem recriar a arquitetura.

## Identidade e autorização

- Identificador interno canônico: `public.stores.id UUID`.
- `public.stores.store_key` permanece a chave legível pública.
- `storeRef` da arquitetura e do frontend representa o UUID `store_id`, nunca `store_key`, nome ou domínio.
- Sessão administrativa: `auth.uid()` + claim JWT `session_id`.
- Associação: `public.user_roles(user_id, store_key, role)`.
- Papéis administrativos compatíveis: `admin`, `editor`; o adaptador expõe `admin` ou `staff`.
- Nenhum valor enviado pelo frontend autoriza uma loja; o backend deve validar membership.

## Contrato RPC preservado

| Operação | Assinatura | Resultado/erro |
|---|---|---|
| Listar lojas | `papelemi_engine.get_user_stores()` | Linhas autorizadas `{store_id,name,logo_url,role}` |
| Trocar contexto | `papelemi_engine.set_store_context(_store_id uuid)` | Linha confirmada ou `42501` |
| Limpar contexto | `papelemi_engine.clear_store_context()` | `void`; sem contexto ativo |

Falhas de autorização não são convertidas em lista vazia. Sessão sem autenticação é erro explícito no cliente.

## Implementação desta branch

`src/lib/admin-store-context.ts`:
- valida sessão antes de cada operação;
- valida UUID canônico do backend;
- impede confirmar uma loja diferente da solicitada;
- rejeita payload de loja sem UUID ou nome;
- preserva os nomes das RPCs já previstos pelas PRs #33/#35.

Nenhum service role ou chave privada foi acrescentado ao navegador.

## Evidências das frentes

- PR #33: migration de contexto, membership, RLS e testes; HEAD registrado `20b97a41bbd61dcdc34648000db2c1e8663c6b8e`.
- PR #34: consolidação administrativa; HEAD registrado `3d3da1eaced3e4d89032b3d40fe50af204040329`.
- PR #35: adaptador frontend já previsto em `src/emp-orio/lib/adminStoreAdapter.ts`; HEAD registrado `536ad76d4653c783e4693bb1caf54c99d39fa27d`.
- Branch `backend/r14-1-multistore-foundation`: HEAD `933c07d`, não ancestral da `main` nesta verificação.

Nenhuma das quatro linhas está integrada à `main` neste baseline.

## Lacunas e bloqueios

1. O banco remoto já aplicado citado pelas frentes não pode ser confirmado nesta branch sem credenciais/consulta autorizada.
2. Há divergência real entre a implementação de PR #33 e o HEAD atual da `main`; não houve cherry-pick nem merge.
3. Os testes pgTAP da PR #33 falharam por `session_id` malformado e por duas auditorias SECURITY DEFINER pendentes.
4. O CI local de banco não existe nesta worktree atual.
5. Nenhuma migration foi criada ou alterada nesta branch, conforme a norma Lovable.
