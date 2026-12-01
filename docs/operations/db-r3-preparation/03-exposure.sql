-- REVIEW ONLY. Final, independently reviewed migration.
-- Only after closed bootstrap, hardening, replay/tests and hosting gate.
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL row_security = on;

DO $gate$
BEGIN
  IF has_schema_privilege('anon', 'papelemi_engine', 'USAGE')
     OR NOT has_schema_privilege('authenticated', 'papelemi_engine', 'USAGE')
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
         AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('anon',c.oid,'USAGE,SELECT,UPDATE') ELSE false END
     )
     OR EXISTS (
       SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
       WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p')
         AND NOT c.relrowsecurity
     )
     OR coalesce((SELECT prosecdef FROM pg_proc
                  WHERE oid=to_regprocedure('papelemi_engine.has_role(uuid,papelemi_engine.app_role)')), true)
     OR has_schema_privilege('anon','papelemi_private','USAGE')
     OR has_function_privilege('anon','papelemi_private.has_role(uuid,papelemi_engine.app_role)','EXECUTE')
     OR NOT EXISTS (
       SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='papelemi_private' AND p.proname='has_role'
         AND p.prosecdef
         AND coalesce(array_to_string(p.proconfig,','),'')
             LIKE '%search_path=pg_catalog, papelemi_engine, pg_temp%'
     )
     OR EXISTS (
       SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
       WHERE n.nspname='papelemi_engine' AND p.prosecdef
         AND has_function_privilege('authenticated',p.oid,'EXECUTE')
         AND p.proname NOT IN (
           'admin_audit_anomalies','apply_default_weight','approve_catalog_security',
           'audit_system_dump','catalog_security_status','check_resend_email_cooldown',
           'get_unified_profile','get_unified_timeline','list_admin_audit_timeline',
           'list_all_users','list_all_users_paginated','list_contact_migration_audit',
           'list_cron_jobs','list_cron_runs','list_user_audit','migrate_customer_to_user_link',
           'migrate_visitor_to_customer','pdp_badge_stats','pdp_funnel_stats',
           'promote_user_to_admin','rebuild_media_inventory','refresh_admin_audit_timeline',
           'reject_admin_request','retry_image_processing_job','revert_product_version',
           'save_product_full','set_user_role','update_user_profile','users_source_counts',
           'request_admin_access'
         )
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
