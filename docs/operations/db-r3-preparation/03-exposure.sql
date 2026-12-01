-- REVIEW ONLY. Final, independently reviewed migration.
-- Only after closed bootstrap, hardening, replay/tests and hosting gate.
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL row_security = on;

DO $gate$
BEGIN
  IF has_schema_privilege('anon', 'papelemi_engine', 'USAGE')
     OR has_schema_privilege('authenticated', 'papelemi_engine', 'USAGE')
     OR EXISTS (
       SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
       WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p','v','m','f')
         AND (
           has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
           OR has_any_column_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,REFERENCES')
         )
     )
     OR EXISTS (
       SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='papelemi_engine' AND has_function_privilege('anon',p.oid,'EXECUTE')
     )
     OR EXISTS (
       SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
       WHERE n.nspname='papelemi_engine' AND c.relkind='S'
         AND has_sequence_privilege('anon',c.oid,'USAGE,SELECT,UPDATE')
     )
     OR EXISTS (
       SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
       WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p')
         AND (NOT c.relrowsecurity OR NOT EXISTS (
           SELECT 1 FROM pg_policy p WHERE p.polrelid=c.oid
             AND p.polname='db_r3_admin_boundary' AND NOT p.polpermissive
         ))
     )
     OR has_function_privilege('authenticated','papelemi_engine.cleanup_pdp_badge_events()','EXECUTE')
     OR has_function_privilege('authenticated','papelemi_engine.mark_visitor_as_lead(uuid,text)','EXECUTE')
     OR has_function_privilege('authenticated','papelemi_engine.track_pdp_funnel_batch(jsonb)','EXECUTE')
     OR NOT EXISTS (SELECT 1 FROM papelemi_engine.user_roles WHERE role='admin')
  THEN
    RAISE EXCEPTION 'PAPELEMI DB-R3: exposure prerequisites not satisfied';
  END IF;
END
$gate$;

-- Public schema stays available for the currently deployed PapeLemi app.
-- Confirm the hosted allowlist before authorizing this exact change:
-- it must be public, graphql_public only (do not overwrite other schemas).
GRANT USAGE ON SCHEMA papelemi_engine TO authenticated, service_role;
ALTER ROLE authenticator SET pgrst.db_schemas = 'public, graphql_public, papelemi_engine';
NOTIFY pgrst, 'reload config';
NOTIFY pgrst, 'reload schema';
