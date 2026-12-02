-- ARQUIVO 3: 20261202120200_tenant_auth_helpers.sql
BEGIN;

CREATE SCHEMA IF NOT EXISTS papelemi_private;

GRANT USAGE ON SCHEMA papelemi_private
    TO authenticated, service_role;

CREATE OR REPLACE FUNCTION
papelemi_private.can_access_store(
    p_user_id UUID,
    p_store_id UUID
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path =
    pg_catalog,
    papelemi_private,
    papelemi_engine,
    public,
    auth,
    pg_temp
AS $$
    SELECT
        CASE
            WHEN p_user_id IS NULL
              OR p_store_id IS NULL
            THEN FALSE

            ELSE
                EXISTS (
                    SELECT 1
                      FROM papelemi_private.platform_admins pa
                     WHERE pa.user_id = p_user_id
                )
                OR
                EXISTS (
                    SELECT 1
                      FROM papelemi_engine.user_roles ur
                     WHERE ur.user_id = p_user_id
                       AND ur.store_id = p_store_id
                )
        END;
$$;

CREATE OR REPLACE FUNCTION
papelemi_private.has_store_role(
    p_user_id UUID,
    p_role TEXT,
    p_store_id UUID
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path =
    pg_catalog,
    papelemi_private,
    papelemi_engine,
    public,
    auth,
    pg_temp
AS $$
    SELECT
        CASE
            WHEN p_user_id IS NULL
              OR p_role IS NULL
              OR p_store_id IS NULL
            THEN FALSE

            ELSE
                EXISTS (
                    SELECT 1
                      FROM papelemi_private.platform_admins pa
                     WHERE pa.user_id = p_user_id
                )
                OR
                EXISTS (
                    SELECT 1
                      FROM papelemi_engine.user_roles ur
                     WHERE ur.user_id = p_user_id
                       AND ur.store_id = p_store_id
                       AND ur.role::TEXT = p_role
                )
        END;
$$;

CREATE OR REPLACE FUNCTION
papelemi_engine.can_access_store(
    p_store_id UUID
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY INVOKER
SET search_path =
    pg_catalog,
    papelemi_engine,
    papelemi_private,
    auth,
    pg_temp
AS $$
    SELECT papelemi_private.can_access_store(
        (SELECT auth.uid()),
        p_store_id
    );
$$;

CREATE OR REPLACE FUNCTION
papelemi_engine.has_store_role(
    p_role TEXT,
    p_store_id UUID
)
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY INVOKER
SET search_path =
    pg_catalog,
    papelemi_engine,
    papelemi_private,
    auth,
    pg_temp
AS $$
    SELECT papelemi_private.has_store_role(
        (SELECT auth.uid()),
        p_role,
        p_store_id
    );
$$;

CREATE OR REPLACE FUNCTION
papelemi_engine.get_my_stores()
RETURNS TABLE (
    store_id UUID,
    store_key TEXT,
    role TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path =
    pg_catalog,
    papelemi_engine,
    papelemi_private,
    public,
    auth,
    pg_temp
AS $$
DECLARE
    v_user_id UUID;
    v_is_platform_admin BOOLEAN;
BEGIN
    v_user_id := auth.uid();

    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Usuário não autenticado'
            USING ERRCODE = '42501';
    END IF;

    SELECT EXISTS (
        SELECT 1
          FROM papelemi_private.platform_admins pa
         WHERE pa.user_id = v_user_id
    )
    INTO v_is_platform_admin;

    IF v_is_platform_admin THEN

        RETURN QUERY
        SELECT
            s.id,
            s.store_key::TEXT,
            'platform_admin'::TEXT
        FROM public.stores s
        WHERE s.is_active IS DISTINCT FROM FALSE
        ORDER BY s.store_key;

    ELSE

        RETURN QUERY
        SELECT
            s.id,
            s.store_key::TEXT,
            ur.role::TEXT
        FROM papelemi_engine.user_roles ur
        JOIN public.stores s
          ON s.id = ur.store_id
        WHERE ur.user_id = v_user_id
          AND s.is_active IS DISTINCT FROM FALSE
        ORDER BY s.store_key, ur.role::TEXT;

    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION
papelemi_engine.get_store_context(
    p_store_id UUID
)
RETURNS TABLE (
    store_id UUID,
    store_key TEXT,
    role TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path =
    pg_catalog,
    papelemi_engine,
    papelemi_private,
    public,
    auth,
    pg_temp
AS $$
DECLARE
    v_user_id UUID;
    v_role TEXT;
    v_is_platform_admin BOOLEAN;
BEGIN
    v_user_id := auth.uid();

    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'Usuário não autenticado'
            USING ERRCODE = '42501';
    END IF;

    IF p_store_id IS NULL THEN
        RAISE EXCEPTION 'Loja não informada'
            USING ERRCODE = '22004';
    END IF;

    IF NOT papelemi_private.can_access_store(
        v_user_id,
        p_store_id
    ) THEN
        RAISE EXCEPTION 'Acesso negado à loja solicitada'
            USING ERRCODE = '42501';
    END IF;

    SELECT EXISTS (
        SELECT 1
          FROM papelemi_private.platform_admins pa
         WHERE pa.user_id = v_user_id
    )
    INTO v_is_platform_admin;

    IF v_is_platform_admin THEN
        v_role := 'platform_admin';
    ELSE
        SELECT ur.role::TEXT
          INTO v_role
          FROM papelemi_engine.user_roles ur
         WHERE ur.user_id = v_user_id
           AND ur.store_id = p_store_id
         ORDER BY
            CASE ur.role::TEXT
                WHEN 'owner' THEN 1
                WHEN 'admin' THEN 2
                WHEN 'manager' THEN 3
                WHEN 'editor' THEN 4
                ELSE 5
            END
         LIMIT 1;
    END IF;

    RETURN QUERY
    SELECT
        s.id,
        s.store_key::TEXT,
        v_role
    FROM public.stores s
    WHERE s.id = p_store_id
      AND s.is_active IS DISTINCT FROM FALSE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Loja inexistente ou inativa'
            USING ERRCODE = '42501';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION
    papelemi_private.can_access_store(UUID, UUID)
    FROM PUBLIC, anon;

REVOKE ALL ON FUNCTION
    papelemi_private.has_store_role(UUID, TEXT, UUID)
    FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
    papelemi_private.can_access_store(UUID, UUID)
    TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    papelemi_private.has_store_role(UUID, TEXT, UUID)
    TO authenticated, service_role;

REVOKE ALL ON FUNCTION
    papelemi_engine.can_access_store(UUID)
    FROM PUBLIC, anon;

REVOKE ALL ON FUNCTION
    papelemi_engine.has_store_role(TEXT, UUID)
    FROM PUBLIC, anon;

REVOKE ALL ON FUNCTION
    papelemi_engine.get_my_stores()
    FROM PUBLIC, anon;

REVOKE ALL ON FUNCTION
    papelemi_engine.get_store_context(UUID)
    FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
    papelemi_engine.can_access_store(UUID)
    TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    papelemi_engine.has_store_role(TEXT, UUID)
    TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    papelemi_engine.get_my_stores()
    TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    papelemi_engine.get_store_context(UUID)
    TO authenticated, service_role;

COMMENT ON FUNCTION
papelemi_private.can_access_store(UUID, UUID)
IS 'R14.1: valida associação de usuário à loja ou privilégio Platform Admin.';

COMMENT ON FUNCTION
papelemi_private.has_store_role(UUID, TEXT, UUID)
IS 'R14.1: valida papel de usuário dentro de loja específica.';

COMMENT ON FUNCTION
papelemi_engine.get_my_stores()
IS 'R14.1: lista lojas autorizadas ao usuário autenticado.';

COMMENT ON FUNCTION
papelemi_engine.get_store_context(UUID)
IS 'R14.1: valida e retorna contexto autorizado da loja.';

COMMIT;
