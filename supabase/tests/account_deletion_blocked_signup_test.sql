-- ============================================
-- A suspended person whose account is deleted cannot sign up with the same address
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion_blocked_signup_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

-- What the sign-in service writes for a new person: a code by e-mail, Google or Apple.
CREATE FUNCTION pg_temp.signup(p_email text, p_provider text DEFAULT 'email') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users (id, email, instance_id, aud, role, raw_app_meta_data, raw_user_meta_data)
  VALUES (v, lower(p_email), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          jsonb_build_object('provider', p_provider), '{}');
  INSERT INTO auth.identities (user_id, provider, provider_id, identity_data)
  VALUES (v, p_provider, v::text, jsonb_build_object('sub', v, 'email', p_email));
  INSERT INTO player (id) VALUES (v) ON CONFLICT DO NOTHING;
  RETURN v;
END $$;
CREATE FUNCTION pg_temp.refused(p_email text, p_provider text DEFAULT 'email') RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.signup(p_email, p_provider);
  RETURN false;
EXCEPTION WHEN SQLSTATE 'PT403' THEN
  RETURN SQLERRM = 'SIGNUP_BLOCKED';
END $$;

DO $$
DECLARE
  v_admin uuid; a uuid; b uuid; c uuid; d uuid; p text;
BEGIN
  DELETE FROM private.blocked_signup;
  v_admin := pg_temp.signup('admin.del@example.test');
  INSERT INTO admin (id, role) VALUES (v_admin, 'super_admin');
  a := pg_temp.signup('first.last@gmail.com');
  b := pg_temp.signup('good@example.test');
  c := pg_temp.signup('short@example.test');
  d := pg_temp.signup('lifted@example.test');
  -- Signed in with Apple too, under a private address.
  INSERT INTO auth.identities (user_id, provider, provider_id, identity_data)
  VALUES (a, 'apple', 'apple-' || a, '{"sub": "x", "email": "abc123@privaterelay.appleid.com"}');

  INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type, enforced) VALUES (a, v_admin, 'test', 'permanent', true);
  INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type, expires_at, enforced)
  VALUES (c, v_admin, 'test', 'temporary', now() + interval '3 days', true), (d, v_admin, 'test', 'temporary', now() + interval '3 days', true);
  UPDATE player_ban SET is_active = false, lifted_at = now() WHERE player_id = d;

  ASSERT NOT EXISTS (SELECT 1 FROM private.blocked_signup), 'a suspension alone keeps nothing';
  FOR i IN 1..4 LOOP
    ASSERT request_account_deletion((ARRAY[a, b, c, d])[i]) ->> 'result' = 'deleted', 'deleted ' || i;
  END LOOP;

  -- The least data: three fingerprints, no address, no person.
  ASSERT (SELECT count(*) = 3 AND count(blocked_until) = 1 AND bool_and(octet_length(fingerprint) = 32) FROM private.blocked_signup);
  ASSERT (SELECT array_agg(column_name::text ORDER BY column_name) = '{blocked_until,fingerprint}' FROM information_schema.columns
           WHERE table_schema = 'private' AND table_name = 'blocked_signup');
  ASSERT NOT EXISTS (SELECT 1 FROM private.blocked_signup WHERE fingerprint IN (extensions.digest('firstlast@gmail.com', 'sha256'), extensions.digest('first.last@gmail.com', 'sha256'))),
    'not a plain hash that a list of addresses could match';

  FOREACH p IN ARRAY ARRAY['email', 'google', 'apple'] LOOP
    ASSERT pg_temp.refused('first.last@gmail.com', p), 'same address with ' || p;
  END LOOP;
  ASSERT pg_temp.refused('First.Last@Gmail.com'), 'capitals';
  ASSERT pg_temp.refused('firstlast+new@googlemail.com', 'google'), 'the same Gmail box written differently';
  ASSERT pg_temp.refused('abc123@privaterelay.appleid.com', 'apple'), 'the private address Apple gives';
  ASSERT pg_temp.refused('short@example.test'), 'a suspension with an end date, before it';
  ASSERT NOT pg_temp.refused('good@example.test'), 'someone who was not suspended can come back';
  ASSERT NOT pg_temp.refused('lifted@example.test'), 'so can someone whose suspension was lifted';
  ASSERT NOT pg_temp.refused('someone.else@gmail.com'), 'and everyone else';

  -- Changing the address of another account is no way around.
  BEGIN
    UPDATE auth.users SET email = 'first.last@gmail.com' WHERE email = 'someone.else@gmail.com';
    ASSERT false, 'the change must be refused';
  EXCEPTION WHEN SQLSTATE 'PT403' THEN NULL; END;

  -- The end date passes: allowed again, and forgotten.
  UPDATE private.blocked_signup SET blocked_until = now() - interval '1 minute' WHERE blocked_until IS NOT NULL;
  ASSERT NOT pg_temp.refused('short@example.test'), 'after the end of the suspension';
  PERFORM private.finish_account_deletions();
  ASSERT (SELECT count(*) = 2 FROM private.blocked_signup), 'the expired one is erased';

  -- Given by mistake: an admin types the address and lets the person back in.
  PERFORM set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  BEGIN
    PERFORM admin_unblock_signup('first.last@gmail.com');
    ASSERT false, 'admins only';
  EXCEPTION WHEN insufficient_privilege OR raise_exception THEN NULL; END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  ASSERT admin_unblock_signup('First.Last@gmail.com') AND NOT admin_unblock_signup('first.last@gmail.com');
  PERFORM set_config('request.jwt.claims', '', true);
  ASSERT NOT pg_temp.refused('first.last@gmail.com'), 'allowed again';
END $$;

DO $$
BEGIN
  ASSERT NOT has_table_privilege('authenticated', 'private.blocked_signup', 'SELECT') AND NOT has_table_privilege('service_role', 'private.blocked_signup', 'SELECT');
  ASSERT NOT has_function_privilege('anon', 'public.admin_unblock_signup(text)', 'EXECUTE');
  ASSERT (SELECT count(*) = 1 FROM vault.secrets WHERE name = 'blocked_signup_key'), 'one key, made by the migration';
END $$;

ROLLBACK;
