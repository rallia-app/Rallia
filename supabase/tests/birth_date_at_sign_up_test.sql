-- A new account gives its birth date before sign-up ends. Existing accounts are left alone.
BEGIN;
CREATE FUNCTION pg_temp.sign_up(p_provider text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid := gen_random_uuid(); s uuid; r uuid;
BEGIN
  INSERT INTO auth.users (id, instance_id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
  VALUES (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'bd-' || v || '@example.test',
          jsonb_build_object('provider', p_provider), '{"given_name":"New","full_name":"New Player"}');
  ASSERT EXISTS (SELECT 1 FROM profile WHERE id = v AND birth_date IS NULL AND onboarding_completed IS NOT TRUE), p_provider || ': the login works without a birth date';
  UPDATE profile SET first_name = 'New' WHERE id = v;
  SELECT rs.sport_id, sc.id INTO s, r FROM rating_system rs JOIN rating_score sc ON sc.rating_system_id = rs.id ORDER BY rs.id, sc.id LIMIT 1;
  SET LOCAL session_replication_role = replica;
  INSERT INTO player (id, gender, postal_code, latitude, longitude) VALUES (v, 'other', 'H2X 1Y4', 45.5, -73.6);
  INSERT INTO player_rating_score (player_id, rating_score_id) VALUES (v, r) RETURNING id INTO r;
  INSERT INTO player_sport (player_id, sport_id, is_primary, active_rating_score_id) VALUES (v, s, true, r);
  INSERT INTO facility (id, name, slug, organization_id)
  SELECT gen_random_uuid(), 'BD ' || v || n, 'bd-' || v || n, gen_random_uuid() FROM generate_series(1, 2) n;
  INSERT INTO player_favorite_facility (player_id, facility_id, sport_id, display_order)
  SELECT v, f.id, s, row_number() OVER () FROM facility f WHERE f.name LIKE 'BD ' || v || '%';
  INSERT INTO player_availability (player_id, day, hour_of_day, is_active) VALUES (v, 'monday', 18, true);
  SET LOCAL session_replication_role = origin;
  RETURN v;
END $$;
CREATE FUNCTION pg_temp.is_me(p uuid) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true) $$;

DO $$
DECLARE v uuid; v_provider text; v_res jsonb; v_err text;
BEGIN
  FOREACH v_provider IN ARRAY ARRAY['email', 'google', 'apple'] LOOP
    v := pg_temp.sign_up(v_provider);
    PERFORM pg_temp.is_me(v);
    SET LOCAL ROLE authenticated;
    v_res := complete_onboarding();
    ASSERT v_res = '{"ok": false, "missing": ["birth_date"]}', v_provider || ': ' || v_res::text;

    BEGIN
      UPDATE profile SET onboarding_completed = true WHERE id = v; v_err := NULL;
    EXCEPTION WHEN check_violation THEN v_err := SQLERRM; END;
    ASSERT v_err = 'BIRTH_DATE_REQUIRED', v_provider || ': a direct write is refused too';

    -- Not stuck: the date is saved, and sign-up ends.
    UPDATE profile SET birth_date = '1990-01-01' WHERE id = v;
    ASSERT complete_onboarding() = '{"ok": true}', v_provider || ': finished with the date';
    ASSERT (SELECT onboarding_completed FROM profile WHERE id = v);
    RESET ROLE;
  END LOOP;

  -- The website finishes sign-up with the server key: same rule.
  v := pg_temp.sign_up('email');
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  ASSERT complete_onboarding(v) -> 'missing' ? 'birth_date', 'the website is held to it';

  -- An account finished before the rule, without a birth date.
  PERFORM set_config('request.jwt.claims', '', true);
  UPDATE profile SET onboarding_completed = true WHERE id = v;
  PERFORM pg_temp.is_me(v);
  SET LOCAL ROLE authenticated;
  ASSERT complete_onboarding() = '{"ok": true}', 'an existing account is never asked';
  UPDATE profile SET first_name = 'Still me', onboarding_completed = true WHERE id = v;
  ASSERT (SELECT first_name = 'Still me' FROM profile WHERE id = v), 'and can still edit its profile';
  ASSERT cardinality(get_onboarding_gaps()) = 0, 'and sees no reminder';
  RESET ROLE;
  ASSERT NOT has_function_privilege('anon', 'complete_onboarding(uuid)', 'EXECUTE');
END $$;
SELECT 'birth date at sign-up: OK';
ROLLBACK;
