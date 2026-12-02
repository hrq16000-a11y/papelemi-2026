-- Local pgTAP only. Never run in hosted PapeLemi.
BEGIN;
SELECT plan(42);
SELECT set_config('test.store_a_id',(SELECT id::text FROM public.stores WHERE store_key='papelemi'),true);

SELECT ok(NOT has_function_privilege('anon','public.papelemi_record_order_status_history()','EXECUTE'), 'anon cannot execute the order status trigger function');
SELECT ok(NOT has_function_privilege('authenticated','public.papelemi_record_order_status_history()','EXECUTE'), 'authenticated cannot execute the order status trigger function');
SELECT ok(has_function_privilege('service_role','public.papelemi_record_order_status_history()','EXECUTE'), 'service role retains the order status trigger function');
SELECT ok(NOT has_schema_privilege('anon','papelemi_engine','USAGE'), 'anon cannot resolve engine objects');
SELECT ok(has_schema_privilege('authenticated','papelemi_engine','USAGE'), 'authenticated can access the final engine API');
SELECT diag(
  'Unreviewed SECURITY DEFINER functions with authenticated EXECUTE: ' ||
  COALESCE((
    SELECT string_agg(p.proname, ', ' ORDER BY p.proname)
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'papelemi_engine'
      AND p.prosecdef
      AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
      AND p.proname NOT IN (
        'get_user_stores','set_store_context','clear_store_context',
        'get_unified_profile','get_unified_timeline','check_resend_email_cooldown',
        'apply_default_weight','save_product_full','revert_product_version',
        'retry_image_processing_job','mark_visitor_as_lead',
        'migrate_customer_to_user_link','migrate_visitor_to_customer',
        'approve_catalog_security','catalog_security_status','request_admin_access'
      )
  ), '<none>')
);
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p','v','m','f')
    AND (has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
      OR has_any_column_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))
), 'anon has zero effective table/view privileges');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='papelemi_engine' AND has_function_privilege('anon',p.oid,'EXECUTE')
), 'anon has no engine RPC execution');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='papelemi_engine' AND c.relkind='S'
    AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('anon',c.oid,'USAGE,SELECT,UPDATE') ELSE false END
), 'anon has no engine sequence privileges');
SELECT ok(NOT has_schema_privilege('anon','papelemi_private','USAGE'), 'private helper schema is not exposed to anon');
SELECT ok(has_schema_privilege('authenticated','papelemi_private','USAGE'), 'invoker role wrapper can reach the private helper');
SELECT ok(has_function_privilege('authenticated','papelemi_engine.has_role(uuid,papelemi_engine.app_role)','EXECUTE'), 'Storage RLS can invoke the role helper');
SELECT ok(NOT (SELECT prosecdef FROM pg_proc WHERE oid=to_regprocedure('papelemi_engine.has_role(uuid,papelemi_engine.app_role)')), 'exposed has_role wrapper is SECURITY INVOKER');
SELECT ok((SELECT prosecdef FROM pg_proc WHERE oid=to_regprocedure('papelemi_private.has_role(uuid,papelemi_engine.app_role)'))
  AND coalesce(array_to_string((SELECT proconfig FROM pg_proc WHERE oid=to_regprocedure('papelemi_private.has_role(uuid,papelemi_engine.app_role)')),','),'')
      LIKE '%search_path=pg_catalog, papelemi_engine, pg_temp%', 'private role lookup is SECURITY DEFINER with locked search_path');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='papelemi_engine' AND p.prosecdef
    AND coalesce(array_to_string(p.proconfig,','),'')
        NOT LIKE '%search_path=pg_catalog, papelemi_engine, pg_temp%'
), 'every engine SECURITY DEFINER function uses the hardened search_path');
SELECT ok(NOT EXISTS (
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
      'request_admin_access','get_user_stores','set_store_context','clear_store_context'
    )
), 'authenticated can execute only reviewed SECURITY DEFINER RPCs');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.cleanup_pdp_badge_events()','EXECUTE'), 'cleanup is not a browser RPC');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.mark_visitor_as_lead(uuid,text)','EXECUTE'), 'mark lead is not a browser RPC');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.track_pdp_funnel_batch(jsonb)','EXECUTE'), 'funnel ingestion closed');
SELECT ok(NOT has_function_privilege('service_role','papelemi_engine.track_pdp_funnel_batch(jsonb)','EXECUTE'), 'disabled funnel not re-opened via service role');
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.pdp_badge_events','INSERT'), 'badge insertion closed');
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.shipping_providers','SELECT'), 'raw provider secrets are inaccessible to browser');
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.admin_audit_timeline','SELECT'), 'materialized view is server only');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p') AND NOT c.relrowsecurity
), 'every engine table has RLS enabled');

-- Verify effective defaults, not only pg_default_acl rows.
CREATE TABLE papelemi_engine.__db_r3_probe (id bigint GENERATED ALWAYS AS IDENTITY);
CREATE SEQUENCE papelemi_engine.__db_r3_probe_seq;
CREATE FUNCTION papelemi_engine.__db_r3_probe_fn() RETURNS integer LANGUAGE sql AS 'SELECT 1';
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.__db_r3_probe','SELECT')
  AND NOT has_table_privilege('anon','papelemi_engine.__db_r3_probe','SELECT'), 'future table grants are opt-in');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.__db_r3_probe_fn()','EXECUTE')
  AND NOT has_function_privilege('anon','papelemi_engine.__db_r3_probe_fn()','EXECUTE'), 'future function grants including PUBLIC are opt-in');
SELECT ok(NOT has_sequence_privilege('authenticated','papelemi_engine.__db_r3_probe_seq','USAGE,SELECT,UPDATE')
  AND NOT has_sequence_privilege('anon','papelemi_engine.__db_r3_probe_seq','USAGE,SELECT,UPDATE'), 'future sequence grants are opt-in');

-- Synthetic identities and rows exist only inside this rolled-back local test.
INSERT INTO auth.users (id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
VALUES
 ('00000000-0000-4000-8000-0000000000a1','authenticated','authenticated','db-r3-admin@example.invalid','',now(),'{}','{}',now(),now()),
 ('00000000-0000-4000-8000-0000000000b2','authenticated','authenticated','db-r3-user@example.invalid','',now(),'{}','{}',now(),now());
INSERT INTO papelemi_engine.profiles(id,email,full_name)
VALUES
 ('00000000-0000-4000-8000-0000000000a1','db-r3-admin@example.invalid','DB R3 Admin'),
 ('00000000-0000-4000-8000-0000000000b2','db-r3-user@example.invalid','DB R3 User')
ON CONFLICT (id) DO NOTHING;
INSERT INTO papelemi_engine.user_roles(user_id,role)
VALUES ('00000000-0000-4000-8000-0000000000a1','admin') ON CONFLICT DO NOTHING;
INSERT INTO public.user_roles(store_key,user_id,role)
VALUES ('papelemi','00000000-0000-4000-8000-0000000000a1','admin')
ON CONFLICT DO NOTHING;
INSERT INTO papelemi_engine.user_preferences(user_id,key,value)
VALUES
 ('00000000-0000-4000-8000-0000000000a1','db-r3-fixture','{"owner":"admin"}'),
 ('00000000-0000-4000-8000-0000000000b2','db-r3-fixture','{"owner":"customer"}');
INSERT INTO papelemi_engine.support_threads(id,user_id,title,status)
VALUES
 ('00000000-0000-4000-8000-0000000000c3','00000000-0000-4000-8000-0000000000a1','Admin fixture','open'),
 ('00000000-0000-4000-8000-0000000000d4','00000000-0000-4000-8000-0000000000b2','Customer fixture','open');
INSERT INTO papelemi_engine.support_messages(id,thread_id,role,author_id,ui_message)
VALUES
 ('00000000-0000-4000-8000-0000000000e5','00000000-0000-4000-8000-0000000000c3','user','00000000-0000-4000-8000-0000000000a1','{"text":"admin"}'),
 ('00000000-0000-4000-8000-0000000000e6','00000000-0000-4000-8000-0000000000d4','user','00000000-0000-4000-8000-0000000000b2','{"text":"customer"}');

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000b2';
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated","is_anonymous":false}';
SELECT ok(NOT papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'ordinary user cannot enumerate another identity role');
SELECT is((SELECT count(*)::int FROM papelemi_engine.user_preferences WHERE user_id='00000000-0000-4000-8000-0000000000b2'), 1, 'customer can read own preferences');
SELECT is((SELECT count(*)::int FROM papelemi_engine.user_preferences WHERE user_id='00000000-0000-4000-8000-0000000000a1'), 0, 'customer cannot read another user preferences');
SELECT is((SELECT count(*)::int FROM papelemi_engine.support_threads WHERE id='00000000-0000-4000-8000-0000000000d4'), 1, 'customer can read own support thread');
SELECT is((SELECT count(*)::int FROM papelemi_engine.support_threads WHERE id='00000000-0000-4000-8000-0000000000c3'), 0, 'customer cannot read another support thread');
SELECT is((SELECT count(*)::int FROM papelemi_engine.support_messages WHERE id='00000000-0000-4000-8000-0000000000e6'), 1, 'customer can read messages in own thread');
SELECT is((SELECT count(*)::int FROM papelemi_engine.support_messages WHERE id='00000000-0000-4000-8000-0000000000e5'), 0, 'customer cannot read messages in another thread');
SELECT is((SELECT count(*)::int FROM papelemi_engine.user_roles WHERE user_id='00000000-0000-4000-8000-0000000000a1'), 0, 'customer cannot read another user role');
SELECT ok((SELECT count(*) FROM papelemi_engine.products WHERE is_active IS TRUE) > 0, 'authenticated customer can read published catalog');
SELECT ok(has_function_privilege('authenticated','papelemi_engine.request_admin_access()','EXECUTE'), 'self-service admin access request remains available');
SELECT ok(has_function_privilege('authenticated','papelemi_engine.log_search(text,integer,text)','EXECUTE'), 'inert search logger remains callable by search RPC');

SET LOCAL request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000a1';
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated","is_anonymous":true}';
SELECT ok(NOT papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'anonymous Auth session fails even with authenticated Postgres role');

SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated","session_id":"00000000-0000-4000-8000-0000000000a3","is_anonymous":false}';
SELECT * FROM papelemi_engine.set_store_context(current_setting('test.store_a_id')::uuid);
SELECT is(papelemi_private.current_store_id(), current_setting('test.store_a_id')::uuid, 'admin session resolves the active PapeLemi store');
SELECT ok(papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'owner can verify own admin role');
SELECT ok((SELECT count(*) FROM papelemi_engine.products WHERE store_id=current_setting('test.store_a_id')::uuid AND is_active IS TRUE) > 0, 'authenticated admin can load seeded catalog in the active store');

RESET ROLE;
SET LOCAL ROLE service_role;
SELECT ok(papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'trusted existing server role lookup remains functional');
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
