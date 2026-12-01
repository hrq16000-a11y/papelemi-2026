-- Local pgTAP only. Never run in hosted PapeLemi.
BEGIN;
SELECT plan(20);

SELECT ok(NOT has_schema_privilege('anon','papelemi_engine','USAGE'), 'anon cannot resolve engine objects');
SELECT ok(has_schema_privilege('authenticated','papelemi_engine','USAGE'), 'final stage enables authenticated schema usage');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p','v','m','f')
    AND (has_table_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER,MAINTAIN')
      OR has_any_column_privilege('anon',c.oid,'SELECT,INSERT,UPDATE,REFERENCES'))
), 'anon has zero effective raw table/view privileges');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='papelemi_engine' AND has_function_privilege('anon',p.oid,'EXECUTE')
), 'anon has no engine RPC execution');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.cleanup_pdp_badge_events()','EXECUTE'), 'cleanup is not a browser RPC');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.mark_visitor_as_lead(uuid,text)','EXECUTE'), 'mark lead is not a browser RPC');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.track_pdp_funnel_batch(jsonb)','EXECUTE'), 'funnel ingestion closed');
SELECT ok(NOT has_function_privilege('service_role','papelemi_engine.track_pdp_funnel_batch(jsonb)','EXECUTE'), 'disabled funnel not re-opened via service role');
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.pdp_badge_events','INSERT'), 'badge insertion closed');
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.shipping_providers','SELECT'), 'raw provider secrets are inaccessible to browser');
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.admin_audit_timeline','SELECT'), 'materialized view is server only');
SELECT ok(NOT EXISTS (
  SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='papelemi_engine' AND c.relkind IN ('r','p')
    AND (NOT c.relrowsecurity OR NOT EXISTS (
      SELECT 1 FROM pg_policy p WHERE p.polrelid=c.oid
        AND p.polname='db_r3_admin_boundary' AND NOT p.polpermissive
    ))
), 'every engine table has restrictive admin boundary');

-- Verify effective default privileges, not just pg_default_acl rows.
CREATE TABLE papelemi_engine.__db_r3_probe (id bigint GENERATED ALWAYS AS IDENTITY);
CREATE FUNCTION papelemi_engine.__db_r3_probe_fn() RETURNS integer LANGUAGE sql AS 'SELECT 1';
SELECT ok(NOT has_table_privilege('authenticated','papelemi_engine.__db_r3_probe','SELECT')
  AND NOT has_table_privilege('anon','papelemi_engine.__db_r3_probe','SELECT'), 'future table grants are opt-in');
SELECT ok(NOT has_function_privilege('authenticated','papelemi_engine.__db_r3_probe_fn()','EXECUTE')
  AND NOT has_function_privilege('anon','papelemi_engine.__db_r3_probe_fn()','EXECUTE'), 'future function grants including global PUBLIC are opt-in');

-- Synthetic local-only identities, never hosted or copied from Emporio.
INSERT INTO auth.users (id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
VALUES
 ('00000000-0000-4000-8000-0000000000a1','authenticated','authenticated','db-r3-admin@example.invalid','',now(),'{}','{}',now(),now()),
 ('00000000-0000-4000-8000-0000000000b2','authenticated','authenticated','db-r3-user@example.invalid','',now(),'{}','{}',now(),now());
INSERT INTO papelemi_engine.user_roles(user_id,role)
VALUES ('00000000-0000-4000-8000-0000000000a1','admin') ON CONFLICT DO NOTHING;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000b2';
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated","is_anonymous":false}';
SELECT ok(NOT papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'ordinary user cannot enumerate admin of another identity');
SELECT is((SELECT count(*)::int FROM papelemi_engine.products), 0, 'normal authenticated user cannot read raw products');

SET LOCAL request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000a1';
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated","is_anonymous":true}';
SELECT ok(NOT papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'anonymous Auth session fails even with authenticated Postgres role');

SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated","is_anonymous":false}';
SELECT ok(papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'owner can verify own admin role');
SELECT ok((SELECT count(*) FROM papelemi_engine.products) > 0, 'authenticated admin can load seeded catalog');

RESET ROLE;
SET LOCAL ROLE service_role;
SELECT ok(papelemi_engine.has_role('00000000-0000-4000-8000-0000000000a1','admin'), 'trusted existing server role lookup remains functional');
RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
