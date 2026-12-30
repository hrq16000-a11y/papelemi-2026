-- Commerce 360 F2 — isolated preparation proposal
-- STATUS: NOT APPLIED; no hosted or Lovable migration change is authorized.
-- This proposal preserves the existing PR #33 signatures:
--   papelemi_engine.get_user_stores()
--   papelemi_engine.set_store_context(uuid)
--   papelemi_engine.clear_store_context()
-- StoreRef in application code is public.stores.id (UUID); store_key remains a stable public key.

BEGIN;

CREATE SCHEMA IF NOT EXISTS papelemi_private;

CREATE TABLE IF NOT EXISTS papelemi_private.user_store_context (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  session_id uuid NOT NULL,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, session_id)
);

ALTER TABLE papelemi_private.user_store_context ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE papelemi_private.user_store_context FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION papelemi_private.has_store_membership(_user_id uuid, _store_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT _user_id IS NOT NULL
    AND _user_id = auth.uid()
    AND EXISTS (
      SELECT 1
      FROM public.user_roles ur
      JOIN public.stores s ON s.store_key = ur.store_key
      WHERE ur.user_id = _user_id
        AND s.id = _store_id
        AND s.is_active IS TRUE
        AND ur.role::text IN ('admin', 'editor')
    );
$$;

CREATE OR REPLACE FUNCTION papelemi_private.current_store_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT ctx.store_id
  FROM papelemi_private.user_store_context ctx
  WHERE ctx.user_id = auth.uid()
    AND ctx.session_id = NULLIF(auth.jwt()->>'session_id', '')::uuid
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION papelemi_engine.get_user_stores()
RETURNS TABLE(store_id uuid, name text, logo_url text, role text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
  SELECT s.id, s.name, s.logo_url,
    CASE WHEN bool_or(ur.role::text = 'admin') THEN 'admin' ELSE 'staff' END
  FROM public.user_roles ur
  JOIN public.stores s ON s.store_key = ur.store_key
  WHERE ur.user_id = auth.uid()
    AND ur.role::text IN ('admin', 'editor')
    AND s.is_active IS TRUE
  GROUP BY s.id, s.name, s.logo_url
  ORDER BY s.name;
$$;

CREATE OR REPLACE FUNCTION papelemi_engine.set_store_context(_store_id uuid)
RETURNS TABLE(store_id uuid, name text, logo_url text, role text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_session_id uuid := NULLIF(auth.jwt()->>'session_id', '')::uuid;
BEGIN
  IF v_user_id IS NULL OR v_session_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated session required' USING ERRCODE = '28000';
  END IF;
  IF NOT papelemi_private.has_store_membership(v_user_id, _store_id) THEN
    RAISE EXCEPTION 'Store access denied' USING ERRCODE = '42501';
  END IF;

  INSERT INTO papelemi_private.user_store_context
    (user_id, session_id, store_id)
  VALUES (v_user_id, v_session_id, _store_id)
  ON CONFLICT (user_id, session_id)
  DO UPDATE SET store_id = EXCLUDED.store_id, updated_at = now();

  RETURN QUERY
  SELECT s.store_id, s.name, s.logo_url, s.role
  FROM papelemi_engine.get_user_stores() s
  WHERE s.store_id = _store_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Store context could not be confirmed' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION papelemi_engine.clear_store_context()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, papelemi_engine, pg_temp
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_session_id uuid := NULLIF(auth.jwt()->>'session_id', '')::uuid;
BEGIN
  IF v_user_id IS NOT NULL AND v_session_id IS NOT NULL THEN
    DELETE FROM papelemi_private.user_store_context
    WHERE user_id = v_user_id AND session_id = v_session_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION papelemi_engine.get_user_stores() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION papelemi_engine.set_store_context(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION papelemi_engine.clear_store_context() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION papelemi_engine.get_user_stores() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION papelemi_engine.set_store_context(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION papelemi_engine.clear_store_context() TO authenticated, service_role;

ROLLBACK;
