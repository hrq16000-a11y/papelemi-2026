BEGIN;
SELECT plan(12);

SELECT has_table('papelemi_private', 'user_store_context', 'session context table');
SELECT has_function('papelemi_private', 'current_store_id', ARRAY[]::text[], 'session resolver');
SELECT has_function('papelemi_private', 'has_store_membership', ARRAY['uuid','uuid'], 'membership guard');
SELECT has_function('papelemi_engine', 'get_user_stores', ARRAY[]::text[], 'authorized store list');
SELECT has_function('papelemi_engine', 'set_store_context', ARRAY['uuid'], 'active store switch');
SELECT has_function('papelemi_engine', 'clear_store_context', ARRAY[]::text[], 'active store cleanup');

SELECT throws_ok(
  $$SELECT papelemi_engine.set_store_context('00000000-0000-4000-8000-000000000001'::uuid)$$,
  '28000',
  'Authenticated session required',
  'anonymous session cannot set context'
);

SELECT throws_ok(
  $$SELECT papelemi_engine.set_store_context('00000000-0000-4000-8000-000000000002'::uuid)$$,
  '42501',
  'Store access denied',
  'unauthorized store cannot be activated'
);

SELECT is(papelemi_private.current_store_id(), NULL::uuid, 'unauthorized session has no active store');
SELECT lives_ok($$SELECT papelemi_engine.clear_store_context()$$, 'clear context is safe');
SELECT is(papelemi_private.current_store_id(), NULL::uuid, 'clear context removes active store');

SELECT has_table_privilege('anon', 'papelemi_private.user_store_context', 'SELECT') = false
  AS anon_context_is_private;

SELECT * FROM finish();
ROLLBACK;
