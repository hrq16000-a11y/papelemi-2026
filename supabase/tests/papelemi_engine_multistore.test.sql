BEGIN;
SELECT plan(26);

SELECT has_column('public','stores','id','store registry exposes canonical UUID');
SELECT has_column('public','stores','logo_url','store registry exposes optional logo');
SELECT ok(to_regprocedure('papelemi_engine.get_user_stores()') IS NOT NULL,'get_user_stores RPC exists');
SELECT ok(to_regprocedure('papelemi_engine.set_store_context(uuid)') IS NOT NULL,'set_store_context RPC exists');
SELECT ok(to_regprocedure('papelemi_engine.clear_store_context()') IS NOT NULL,'clear_store_context RPC exists');
SELECT has_column('papelemi_engine','products','store_id','products are tenant scoped');
SELECT has_column('papelemi_engine','orders','store_id','orders are tenant scoped');
SELECT has_column('papelemi_engine','customers','store_id','customers are tenant scoped');
SELECT has_column('papelemi_engine','categories','store_id','categories are tenant scoped');
SELECT has_column('papelemi_engine','order_items','store_id','order items are tenant scoped');
SELECT has_column('papelemi_engine','customer_overview','store_id','customer overview exposes tenant id');
SELECT ok(EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='papelemi_engine' AND tablename='products' AND policyname='store_session_isolation' AND permissive='RESTRICTIVE'),'products use restrictive active-store RLS');
SELECT ok(EXISTS (SELECT 1 FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='papelemi_engine' AND c.relname='products' AND t.tgname='a_store_session_guard' AND NOT t.tgisinternal),'products enforce active store on writes');
SELECT is((SELECT count(*)::int FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='papelemi_engine' AND c.relkind='r' AND a.attname='store_id' AND NOT a.attisdropped),142,'all 142 tenant-scoped engine tables expose store_id');
SELECT ok(to_regprocedure('papelemi_private.current_store_id()') IS NOT NULL,'session context resolver exists');
SELECT ok(to_regprocedure('papelemi_private.has_store_access(uuid,uuid)') IS NOT NULL,'membership and active-context guard exists');
SELECT ok((SELECT relrowsecurity FROM pg_class WHERE oid='papelemi_private.user_store_context'::regclass),'session context table has RLS enabled');

INSERT INTO public.stores (store_key,name,primary_domain,is_active)
VALUES ('qa-store-b','QA Store B','qa-store-b.invalid',true)
ON CONFLICT (store_key) DO NOTHING;

INSERT INTO auth.users (id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at)
VALUES
 ('00000000-0000-4000-8000-0000000000a1','authenticated','authenticated','store-a@example.invalid','',now(),'{}','{}',now(),now()),
 ('00000000-0000-4000-8000-0000000000b2','authenticated','authenticated','store-b@example.invalid','',now(),'{}','{}',now(),now())
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.user_roles (store_key,user_id,role)
VALUES
 ('papelemi','00000000-0000-4000-8000-0000000000a1','admin'),
 ('qa-store-b','00000000-0000-4000-8000-0000000000b2','admin')
ON CONFLICT DO NOTHING;

INSERT INTO papelemi_engine.user_roles (user_id,role)
VALUES
 ('00000000-0000-4000-8000-0000000000a1','admin'),
 ('00000000-0000-4000-8000-0000000000b2','admin')
ON CONFLICT DO NOTHING;

SET LOCAL ROLE service_role;
SET LOCAL request.jwt.claim.role = 'service_role';
SET LOCAL request.jwt.claims = '{"role":"service_role","is_anonymous":false}';
INSERT INTO papelemi_engine.categories (id,store_id,name,slug,external_ref)
VALUES
 ('00000000-0000-4000-8000-0000000000f1',(SELECT id FROM public.stores WHERE store_key='papelemi'),'QA Store A Category','qa-shared-category','qa:category:a'),
 ('00000000-0000-4000-8000-0000000000f2',(SELECT id FROM public.stores WHERE store_key='qa-store-b'),'QA Store B Category','qa-shared-category','qa:category:b');

INSERT INTO papelemi_engine.products (id,store_id,category_id,name,slug,price,weight,external_ref,is_active)
VALUES
 ('00000000-0000-4000-8000-0000000000c1',(SELECT id FROM public.stores WHERE store_key='papelemi'),'00000000-0000-4000-8000-0000000000f1','Store A Fixture','qa-shared-slug',1,0.15,'qa-shared-ref',true),
 ('00000000-0000-4000-8000-0000000000d2',(SELECT id FROM public.stores WHERE store_key='qa-store-b'),'00000000-0000-4000-8000-0000000000f2','Store B Fixture','qa-shared-slug',1,0.15,'qa-shared-ref',true);
RESET ROLE;

SET LOCAL ROLE authenticated;
SET LOCAL request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000a1';
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000a1","role":"authenticated","session_id":"00000000-0000-4000-8000-0000000000aa1","is_anonymous":false}';

SELECT is((SELECT count(*)::int FROM papelemi_engine.get_user_stores()),1,'user A lists only store A');
SELECT is((SELECT store_id FROM papelemi_engine.set_store_context((SELECT id FROM public.stores WHERE store_key='papelemi'))),
          (SELECT id FROM public.stores WHERE store_key='papelemi'),'user A activates store A');
SELECT is(papelemi_private.current_store_id(),(SELECT id FROM public.stores WHERE store_key='papelemi'),'active context resolves store A session');
SELECT is((SELECT count(*)::int FROM papelemi_engine.products WHERE store_id=(SELECT id FROM public.stores WHERE store_key='papelemi') AND slug='qa-shared-slug'),1,'user A reads store A product');
SELECT is((SELECT count(*)::int FROM papelemi_engine.products WHERE store_id=(SELECT id FROM public.stores WHERE store_key='qa-store-b')),0,'user A cannot read store B even with explicit store_id');
SELECT throws_ok(
  $$SELECT * FROM papelemi_engine.set_store_context((SELECT id FROM public.stores WHERE store_key='qa-store-b'))$$,
  '42501','Store access denied','user A cannot activate store B'
);
SELECT is(papelemi_private.current_store_id(),(SELECT id FROM public.stores WHERE store_key='papelemi'),'failed switch preserves store A context');

SET LOCAL request.jwt.claim.sub = '00000000-0000-4000-8000-0000000000b2';
SET LOCAL request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated","session_id":"00000000-0000-4000-8000-0000000000bb2","is_anonymous":false}';

SELECT is((SELECT count(*)::int FROM papelemi_engine.get_user_stores()),1,'user B lists only store B');
SELECT is((SELECT store_id FROM papelemi_engine.set_store_context((SELECT id FROM public.stores WHERE store_key='qa-store-b'))),
          (SELECT id FROM public.stores WHERE store_key='qa-store-b'),'user B activates store B');
SELECT is((SELECT count(*)::int FROM papelemi_engine.products WHERE store_id=(SELECT id FROM public.stores WHERE store_key='qa-store-b') AND slug='qa-shared-slug'),1,'user B reads store B product');
SELECT is((SELECT count(*)::int FROM papelemi_engine.products WHERE store_id=(SELECT id FROM public.stores WHERE store_key='papelemi')),0,'user B cannot read store A product');

SELECT throws_ok(
  $$SELECT papelemi_engine.save_product_full(jsonb_build_object(
    'store_id',(SELECT id FROM public.stores WHERE store_key='papelemi'),
    'product',jsonb_build_object('name','Cross Store RPC Product','slug','qa-cross-store-rpc-product','price',1,'weight',0.15,'requires_shipping',false)
  ))$$,
  '42501','forbidden','user B cannot use a SECURITY DEFINER product RPC against store A'
);
SELECT lives_ok(
  $$SELECT papelemi_engine.save_product_full(jsonb_build_object(
    'store_id',(SELECT id FROM public.stores WHERE store_key='qa-store-b'),
    'product',jsonb_build_object('name','Store B RPC Product','slug','qa-store-b-rpc-product','price',1,'weight',0.15,'requires_shipping',false)
  ))$$,
  'user B can use the product RPC inside active store B'
);
SELECT is((SELECT count(*)::int FROM papelemi_engine.products WHERE store_id=(SELECT id FROM public.stores WHERE store_key='qa-store-b') AND slug='qa-store-b-rpc-product'),1,'SECURITY DEFINER product RPC persists only within active store B');

SELECT throws_ok(
  $$INSERT INTO papelemi_engine.products (id,store_id,name,slug,price,external_ref,is_active)
    VALUES ('00000000-0000-4000-8000-0000000000e3',(SELECT id FROM public.stores WHERE store_key='papelemi'),'Cross Store Write','cross-store-write',1,'cross-store-write',true)$$,
  '42501','Store context mismatch','user B cannot write into store A'
);
SELECT lives_ok('SELECT papelemi_engine.clear_store_context()','user B can clear active store');
SELECT is(papelemi_private.current_store_id(),NULL::uuid,'logout clears active store context');

SELECT * FROM finish();
ROLLBACK;
