-- Covers *_scope_guest_player_columns and *_scope_signed_in_player_columns: what a
-- guest or a player reads about another player, and what the game and player
-- search functions put in their results.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/scope_guest_player_columns_test.sql
--
-- One transaction, ROLLBACK at the end. Non-admin players only.

BEGIN;

-- ── 1. Public column lists ───────────────────────────────────────────────────
-- Exact match both ways: a new column fails here until someone decides whether
-- others may read it, and a dropped grant fails before it breaks a page.
DO $$
DECLARE
  v_want jsonb := jsonb_build_object(
    'profile', ARRAY['id','display_name','first_name','last_name','profile_picture_url','bio',
      'account_status','is_active','onboarding_completed','preferred_locale','is_house_organizer',
      'is_demo','created_at','updated_at','last_active_at'],
    'player', ARRAY['id','gender','playing_hand','max_travel_distance','city','province','country',
      'timezone','market_id','reputation_score','is_certified_organizer','privacy_show_age',
      'privacy_show_location','privacy_show_stats','privacy_show_availability',
      'notification_match_requests','notification_messages','notification_reminders',
      'created_at','updated_at','last_seen_at'],
    'waitlist_signup', ARRAY[]::text[]);
  t text; v_role text; v_extra text; v_missing text;
BEGIN
  FOR v_role, t IN SELECT r, k FROM unnest(ARRAY['anon', 'authenticated']) r, jsonb_object_keys(v_want) k LOOP
    SELECT string_agg(a.attname, ', ') FILTER (WHERE readable AND NOT listed),
           string_agg(a.attname, ', ') FILTER (WHERE listed AND NOT readable)
      INTO v_extra, v_missing
    FROM (
      SELECT attname, has_column_privilege(v_role, attrelid, attnum, 'SELECT') AS readable,
             (v_want -> t) ? attname::text AS listed
      FROM pg_attribute
      WHERE attrelid = ('public.' || t)::regclass AND attnum > 0 AND NOT attisdropped
    ) a;
    ASSERT v_extra IS NULL, format('%s can read %s columns outside the list: %s', v_role, t, v_extra);
    ASSERT v_missing IS NULL, format('%s lost %s columns it needs: %s', v_role, t, v_missing);
  END LOOP;
END $$;

-- ── 2. Search and game results ──────────────────────────────────────────────
CREATE TEMP TABLE fx (k text PRIMARY KEY, id uuid) ON COMMIT DROP;
GRANT SELECT ON fx TO authenticated, anon;

DO $$
DECLARE v_p uuid[]; v_sport uuid; v_fac uuid; v_game uuid;
BEGIN
  SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
  SELECT array_agg(id) INTO v_p FROM (
    SELECT ps.player_id AS id FROM player_sport ps
      JOIN profile pr ON pr.id = ps.player_id AND pr.is_active AND NOT pr.is_demo
     WHERE ps.sport_id = v_sport AND ps.is_active = true AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 3) t;
  ASSERT array_length(v_p, 1) = 3, 'need three non-admin tennis players';
  SELECT id INTO v_fac FROM facility
   WHERE is_active AND latitude IS NOT NULL AND location IS NOT NULL ORDER BY id LIMIT 1;

  DELETE FROM player_block WHERE player_id = ANY (v_p) OR blocked_player_id = ANY (v_p);
  UPDATE player SET latitude = f.latitude, longitude = f.longitude, address = '1 Test Street',
                    postal_code = 'H2X 1Y4', timezone = 'America/Toronto', max_travel_distance = 50
    FROM facility f WHERE f.id = v_fac AND player.id = ANY (v_p);
  UPDATE profile SET phone = '+15145550100', birth_date = DATE '1990-01-01' WHERE id = ANY (v_p);

  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, format,
                     visibility, join_mode, location_type, facility_id)
  VALUES (v_sport, v_p[1], current_date + 1, '18:00', '19:00', 'America/Toronto', 'doubles',
          'public', 'direct', 'facility', v_fac)
  RETURNING id INTO v_game;
  INSERT INTO match_participant (match_id, player_id, status) VALUES (v_game, v_p[2], 'joined');

  INSERT INTO fx VALUES ('host', v_p[1]), ('joiner', v_p[2]), ('viewer', v_p[3]),
                        ('sport', v_sport), ('fac', v_fac), ('game', v_game);
END $$;

-- Checks one viewer. A NULL viewer is a guest.
CREATE FUNCTION pg_temp.check_results(p_viewer uuid) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  v_sport uuid := (SELECT id FROM fx WHERE k = 'sport');
  v_game uuid := (SELECT id FROM fx WHERE k = 'game');
  v_host uuid := (SELECT id FROM fx WHERE k = 'host');
  v_lat float8; v_lng float8; v_who text;
  v_payload jsonb; v_payloads jsonb[]; v_profile jsonb; v_seen int := 0; r record; v_d1 float8; v_d2 float8;
  v_allowed text[] := ARRAY['id','display_name','first_name','last_name','profile_picture_url','bio',
    'account_status','is_active','onboarding_completed','preferred_locale','is_house_organizer',
    'is_demo','created_at','updated_at','last_active_at'];
  v_bad text;
BEGIN
  v_who := CASE WHEN p_viewer IS NULL THEN 'guest' ELSE 'player' END;
  SELECT latitude, longitude INTO v_lat, v_lng FROM facility WHERE id = (SELECT id FROM fx WHERE k = 'fac');

  IF p_viewer IS NULL THEN
    PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
    SET LOCAL ROLE anon;
    SELECT array_agg(match_payload) INTO v_payloads
      FROM get_nearby_public_matches(v_sport, v_lat, v_lng, 5, NULL, 5000)
     WHERE (match_payload ->> 'id')::uuid = v_game;
  ELSE
    PERFORM set_config('request.jwt.claims',
      json_build_object('sub', p_viewer, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    SELECT array_agg(j.match_payload) INTO v_payloads
      FROM get_just_for_you(p_viewer, v_sport, v_lat, v_lng, 5, NULL, 5000) j
     WHERE (j.match_payload ->> 'id')::uuid = v_game;
    SELECT v_payloads || array_agg(match_payload) INTO v_payloads
      FROM get_nearby_public_matches(v_sport, v_lat, v_lng, 5, NULL, 5000)
     WHERE (match_payload ->> 'id')::uuid = v_game;
  END IF;

  ASSERT array_length(v_payloads, 1) = CASE WHEN p_viewer IS NULL THEN 1 ELSE 2 END,
    format('%s: the test game is missing from a list', v_who);

  FOREACH v_payload IN ARRAY v_payloads LOOP
    FOR v_profile IN
      SELECT v_payload #> '{created_by_player,profile}'
      UNION ALL
      SELECT p #> '{player,profile}' FROM jsonb_array_elements(v_payload -> 'participants') p
    LOOP
      v_seen := v_seen + 1;
      ASSERT v_profile ->> 'first_name' IS NOT NULL, format('%s: a player lost their name', v_who);
      SELECT string_agg(k, ', ') INTO v_bad FROM jsonb_object_keys(v_profile) k WHERE k <> ALL (v_allowed);
      ASSERT v_bad IS NULL, format('%s: game results carry %s', v_who, v_bad);
    END LOOP;
  END LOOP;
  ASSERT v_seen >= 2, 'expected the host and a participant';

  SELECT count(*) INTO v_seen FROM search_players_nearby(v_sport, p_viewer, p_latitude => v_lat,
    p_longitude => v_lng, p_limit => 5000) s WHERE s.id = v_host;
  ASSERT v_seen = 1, format('%s: the host is missing from player search', v_who);
  FOR r IN SELECT * FROM search_players_nearby(v_sport, p_viewer, p_latitude => v_lat,
             p_longitude => v_lng, p_limit => 5000) LOOP
    ASSERT r.latitude IS NULL AND r.longitude IS NULL, format('%s: player search returned a position', v_who);
  END LOOP;

  SELECT distance_meters INTO v_d1 FROM search_players_nearby(v_sport, p_viewer, p_latitude => v_lat,
    p_longitude => v_lng, p_limit => 5000) s WHERE s.id = v_host;
  RESET ROLE;
  ASSERT v_d1 IS NOT NULL AND v_d1 < 1000, format('%s: distance is off by more than the grid (%s m)', v_who, v_d1);

  -- Two positions in the same grid cell must give the same distance.
  UPDATE player SET latitude = round(v_lat::numeric, 2) + 0.003, longitude = round(v_lng::numeric, 2) - 0.003 WHERE id = v_host;
  SELECT distance_meters INTO v_d1 FROM search_players_nearby(v_sport, p_viewer, p_latitude => v_lat,
    p_longitude => v_lng, p_limit => 5000) s WHERE s.id = v_host;
  UPDATE player SET latitude = round(v_lat::numeric, 2) - 0.002, longitude = round(v_lng::numeric, 2) + 0.004 WHERE id = v_host;
  SELECT distance_meters INTO v_d2 FROM search_players_nearby(v_sport, p_viewer, p_latitude => v_lat,
    p_longitude => v_lng, p_limit => 5000) s WHERE s.id = v_host;
  ASSERT v_d1 = v_d2, format('%s: distance varies inside a grid cell', v_who);
END $$;

DO $$
BEGIN
  PERFORM pg_temp.check_results(NULL);
  PERFORM pg_temp.check_results((SELECT id FROM fx WHERE k = 'viewer'));
END $$;

-- ── 3. A player still reads and edits their own rows ────────────────────────
DO $$
DECLARE v_me uuid := (SELECT id FROM fx WHERE k = 'viewer'); v_profile profile; v_player player;
BEGIN
  PERFORM set_config('request.jwt.claims',
    json_build_object('sub', v_me, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT * INTO v_profile FROM get_my_profile();
  SELECT * INTO v_player FROM get_my_player();
  ASSERT v_profile.email IS NOT NULL AND v_profile.phone = '+15145550100', 'own profile incomplete';
  ASSERT v_player.postal_code = 'H2X 1Y4' AND v_player.latitude IS NOT NULL, 'own player row incomplete';
  UPDATE player SET postal_code = 'H2X 1Y5' WHERE id = v_me;
  SELECT * INTO v_player FROM get_my_player();
  PERFORM 1 FROM referral_link_click;
  ASSERT v_player.postal_code = 'H2X 1Y5', 'own player row not editable';
  RESET ROLE;
END $$;

ROLLBACK;
