-- ARQUIVO 2: 20261202120100_tenantize_engine_memberships.sql
BEGIN;

CREATE SCHEMA IF NOT EXISTS papelemi_private;

CREATE TABLE IF NOT EXISTS papelemi_private.platform_admins (
    user_id UUID PRIMARY KEY
        REFERENCES auth.users(id),

    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE papelemi_engine.user_roles
    ADD COLUMN IF NOT EXISTS store_id UUID;

DO $$
DECLARE
    v_store_id UUID;
    v_admin_count INTEGER;
    v_index RECORD;
    v_attnum SMALLINT;
BEGIN
    SELECT id
      INTO v_store_id
      FROM public.stores
     WHERE store_key = 'papelemi';

    IF v_store_id IS NULL THEN
        RAISE EXCEPTION 'R14.1: loja PapeLemi não encontrada';
    END IF;

    SELECT count(DISTINCT user_id)
      INTO v_admin_count
      FROM papelemi_engine.user_roles
     WHERE role::TEXT = 'admin';

    IF v_admin_count = 0 THEN
        RAISE NOTICE
            'R14.1: replay local sem usuário admin; nenhuma identidade sintética será criada.';
    ELSIF v_admin_count = 1 THEN
        -- Bootstrap seguro: no ambiente atual há um único administrador real.
        -- Ele passa a ser Platform Admin para administrar as lojas futuras.
        INSERT INTO papelemi_private.platform_admins (user_id)
        SELECT DISTINCT user_id
          FROM papelemi_engine.user_roles
         WHERE role::TEXT = 'admin'
        ON CONFLICT (user_id) DO NOTHING;
    ELSE
        RAISE NOTICE
            'R14.1: múltiplos administradores encontrados; nenhum será promovido automaticamente a Platform Admin.';
    END IF;

    UPDATE papelemi_engine.user_roles
       SET store_id = v_store_id
     WHERE store_id IS NULL;

    IF EXISTS (
        SELECT 1
          FROM papelemi_engine.user_roles
         WHERE store_id IS NULL
    ) THEN
        RAISE EXCEPTION
            'R14.1: existem associações sem store_id';
    END IF;

    FOR v_index IN
        SELECT
            i.indexrelid,
            con.conname
        FROM pg_index i
        LEFT JOIN pg_constraint con
               ON con.conindid = i.indexrelid
        WHERE i.indrelid =
              'papelemi_engine.user_roles'::regclass
          AND i.indisunique
          AND NOT i.indisprimary
          AND (
              SELECT array_agg(
                  a.attname::TEXT
                  ORDER BY a.attname::TEXT
              )
              FROM unnest(i.indkey)
                   WITH ORDINALITY AS k(attnum, ord)
              JOIN pg_attribute a
                ON a.attrelid = i.indrelid
               AND a.attnum = k.attnum
              WHERE k.ord <= i.indnkeyatts
          ) = ARRAY['role', 'user_id']::TEXT[]
    LOOP
        IF v_index.conname IS NOT NULL THEN
            EXECUTE format(
                'ALTER TABLE papelemi_engine.user_roles DROP CONSTRAINT %I',
                v_index.conname
            );
        ELSE
            EXECUTE format(
                'DROP INDEX IF EXISTS %s',
                v_index.indexrelid::regclass
            );
        END IF;
    END LOOP;

    ALTER TABLE papelemi_engine.user_roles
        ALTER COLUMN store_id SET NOT NULL;

    SELECT attnum
      INTO v_attnum
      FROM pg_attribute
     WHERE attrelid =
           'papelemi_engine.user_roles'::regclass
       AND attname = 'store_id'
       AND NOT attisdropped;

    IF NOT EXISTS (
        SELECT 1
          FROM pg_constraint
         WHERE conrelid =
               'papelemi_engine.user_roles'::regclass
           AND contype = 'f'
           AND confrelid = 'public.stores'::regclass
           AND conkey = ARRAY[v_attnum]::SMALLINT[]
    ) THEN
        ALTER TABLE papelemi_engine.user_roles
            ADD CONSTRAINT user_roles_store_id_fkey
            FOREIGN KEY (store_id)
            REFERENCES public.stores(id);
    END IF;

    CREATE UNIQUE INDEX IF NOT EXISTS
        papelemi_engine_user_roles_store_user_role_uidx
    ON papelemi_engine.user_roles (
        store_id,
        user_id,
        role
    );

    COMMENT ON TABLE papelemi_engine.user_roles IS
        'Fonte canônica de associações entre usuários, papéis e lojas.';

    COMMENT ON COLUMN papelemi_engine.user_roles.store_id IS
        'Loja à qual pertence a associação do usuário.';

    IF to_regclass('public.user_roles') IS NULL THEN
        RAISE EXCEPTION
            'R14.1: public.user_roles não encontrada';
    END IF;

    REVOKE INSERT, UPDATE, DELETE, TRUNCATE
        ON TABLE public.user_roles
        FROM PUBLIC, anon, authenticated, service_role;

    COMMENT ON TABLE public.user_roles IS
        'LEGACY FROZEN: fonte histórica preservada. A fonte canônica de autorização multiloja é papelemi_engine.user_roles.';

    REVOKE ALL
        ON TABLE papelemi_private.platform_admins
        FROM PUBLIC, anon, authenticated, service_role;

END;
$$;

COMMIT;
