-- CI ONLY. Synthetic local identity to satisfy the exposure gate on a fresh local replay.
-- This file is copied into supabase/migrations only inside GitHub Actions.
INSERT INTO auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
VALUES (
  '00000000-0000-4000-8000-0000000000f0',
  'authenticated',
  'authenticated',
  'db-r3-owner@example.invalid',
  '',
  now(),
  '{"provider":"email","providers":["email"]}',
  '{"full_name":"DB R3 Local Fixture"}',
  now(),
  now()
);
INSERT INTO papelemi_engine.profiles(id,email,full_name)
VALUES ('00000000-0000-4000-8000-0000000000f0','db-r3-owner@example.invalid','DB R3 Local Fixture')
ON CONFLICT (id) DO NOTHING;
INSERT INTO papelemi_engine.user_roles(user_id, role)
VALUES ('00000000-0000-4000-8000-0000000000f0', 'admin')
ON CONFLICT DO NOTHING;
