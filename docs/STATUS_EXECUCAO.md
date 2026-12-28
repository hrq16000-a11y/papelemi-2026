# Status de execução — Commerce 360 F2

## Feito

- Conferência de `AGENTS.md`, estado Git e PRs #33/#34/#35.
- Verificação remota das bases e HEADs das frentes.
- Inventário local das migrations, autenticação, `shop.functions.ts` e painel administrativo.
- Identificação do adaptador administrativo documentado pela PR #35.
- Reuso do contrato RPC da PR #33 sem implementação duplicada.
- Adição do adaptador TypeScript de contexto administrativo.
- Adição de testes sintéticos de sessão expirada, listagem, troca cruzada e limpeza.
- Adição de proposta SQL versionada e teste pgTAP separados de `supabase/migrations`.
- Adição da matriz CRUD F2 e da documentação backend.
- Branch publicada e PR draft criada: https://github.com/hrq16000-a11y/papelemi-2026/pull/51
- SHA inicial verificado: `f3cf0b50bd2031782140bb6ae252074e5b575667`.
- SHA da implementação: `189fb30` (commit completo a ser registrado após esta atualização).

## Em andamento

- Frente: Commerce 360 F2, backend administrativo.
- Branch: `hrq16000-a11y-f2-admin-backend-20261228`.
- Base: `main`.
- Próxima validação: restaurar dependências aprovadas e executar testes Vitest, lint/build.

## Pendente

- Reconciliação das bases das PRs #33/#34/#35.
- Validação pgTAP completa das fixtures, inclusive UUID de sessão.
- Auditoria dos 88 RPCs SECURITY DEFINER referida pelo contrato.
- Correção das falhas de allowlist e catálogo observadas no CI da PR #33.
- Integração frontend PR #35 somente após backend homologado.
- Próxima unidade funcional: persistir membership, RPC, RLS e test harness em branch aprovada.

## Bloqueado

- Aplicação de migration no Supabase hospedado: não autorizado nesta rodada.
- Alteração de migrations/Drizzle: proibida pela norma Lovable.
- Consulta ao banco real/credenciais: fora do escopo desta execução.
- Migração da Empório: não autorizada.
- Instalação/reinstalação de dependências: bloqueada pela aprovação interativa do ambiente.
