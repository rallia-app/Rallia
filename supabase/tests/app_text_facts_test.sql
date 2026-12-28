-- ============================================
-- What the server really does behind texts players read
-- ============================================
-- The app's words are checked against the same facts in
-- packages/shared-utils/src/copy/appTextFacts.test.ts. Change one, change both.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/app_text_facts_test.sql

BEGIN;
\ir helpers/access_checks.sql

DO $$
DECLARE
  v_sport uuid := (SELECT id FROM sport WHERE name = 'tennis');
  v_match uuid; v_past uuid; v_res jsonb; v_mr match_result; v_status text; v_msg text;
BEGIN
  PERFORM pg_temp.add_person('host');
  PERFORM pg_temp.add_person('guest');

  -- ------------------------------------------------ check-in: 500 metres
  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, location_type,
                     custom_latitude, custom_longitude, format)
  VALUES (v_sport, pg_temp.person('host'), now()::date, '19:00', '20:30', 'America/Toronto', 'custom',
          45.5, -73.5, 'singles')
  RETURNING id INTO v_match;
  INSERT INTO match_participant (match_id, player_id, team_number, status)
  VALUES (v_match, pg_temp.person('host'), 1, 'joined')
  ON CONFLICT (match_id, player_id) DO UPDATE SET status = 'joined';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.person('host'))::text, true);
  -- One degree of latitude is 111.19 km here.
  v_res := public.check_in_to_match(v_match, 45.5 + 510 / 111195.0, -73.5);
  IF v_res ->> 'error' IS DISTINCT FROM 'too_far' THEN
    RAISE EXCEPTION '510 m away must be too far, got %', v_res;
  END IF;
  v_res := public.check_in_to_match(v_match, 45.5 + 490 / 111195.0, -73.5);
  IF (v_res ->> 'success')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION '490 m away must be accepted, got %', v_res;
  END IF;

  -- ------------------- an invited player is in at once, even on ask-to-join
  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, location_type,
                     format, join_mode)
  VALUES (v_sport, pg_temp.person('host'), now()::date + 3, '19:00', '20:30', 'America/Toronto', 'tbd',
          'singles', 'request')
  RETURNING id INTO v_match;
  INSERT INTO match_participant (match_id, player_id, status)
  VALUES (v_match, pg_temp.person('guest'), 'pending');
  PERFORM set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.person('guest'), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  UPDATE match_participant SET status = 'joined', joined_at = now()
   WHERE match_id = v_match AND player_id = auth.uid();
  RESET ROLE;
  SELECT status INTO v_status FROM match_participant
   WHERE match_id = v_match AND player_id = pg_temp.person('guest');
  IF v_status <> 'joined' THEN
    RAISE EXCEPTION 'an accepted invitation must confirm the player, got %', v_status;
  END IF;

  -- ------------------------- a contested friendly score reaches nobody
  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, location_type, format)
  VALUES (v_sport, pg_temp.person('host'), now()::date - 1, '12:00', '13:00', 'America/Toronto', 'tbd', 'singles')
  RETURNING id INTO v_past;
  INSERT INTO match_participant (match_id, player_id, team_number, status)
  VALUES (v_past, pg_temp.person('host'), 1, 'joined'), (v_past, pg_temp.person('guest'), 2, 'joined')
  ON CONFLICT (match_id, player_id) DO UPDATE SET team_number = EXCLUDED.team_number, status = 'joined';
  INSERT INTO match_result (match_id, winning_team, team1_score, team2_score, submitted_by, is_verified,
                            confirmation_deadline)
  VALUES (v_past, 1, 6, 2, pg_temp.person('host'), false, now() + interval '20 hours');
  DELETE FROM notification WHERE user_id IN (SELECT id FROM person);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.person('guest'))::text, true);
  v_mr := public.contest_match_result(v_past);
  IF v_mr.disputed IS NOT TRUE THEN RAISE EXCEPTION 'the score must be marked as contested'; END IF;
  IF EXISTS (SELECT 1 FROM notification WHERE user_id IN (SELECT id FROM person)) THEN
    RAISE EXCEPTION 'a contested friendly score now warns someone: update the app text';
  END IF;
  BEGIN
    PERFORM public.submit_match_result_for_match(v_past, pg_temp.person('guest'), 2,
      '[{"team1_score": 2, "team2_score": 6}]'::jsonb, NULL);
    RAISE EXCEPTION 'a contested friendly score can now be entered again: update the app text';
  EXCEPTION WHEN OTHERS THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    IF v_msg <> 'Match already has a result' THEN RAISE; END IF;
  END;

  -- --------------------------------- two favourite courts, one minimum
  IF public.min_favorite_facilities() <> 2 THEN
    RAISE EXCEPTION 'min_favorite_facilities() changed: update MIN_FAVORITE_FACILITIES';
  END IF;

  RAISE NOTICE 'app_text_facts_test: ALL PASS';
END $$;

ROLLBACK;
