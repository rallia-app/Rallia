-- Covers *_game_notifications_respect_player_blocks: a blocked pair is never
-- pushed about each other's games, whoever sends the push, while news about a
-- game they already share still goes out.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/game_notifications_respect_player_blocks_test.sql
--
-- One transaction, ROLLBACK at the end. Non-admin players only.

BEGIN;

CREATE TEMP TABLE fx (k text PRIMARY KEY, id uuid) ON COMMIT DROP;
CREATE FUNCTION pg_temp.f(p text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM fx WHERE k = p $$;

-- A public doubles game at an exact moment, in the court's own time zone.
CREATE FUNCTION pg_temp.game(p_host uuid, p_at timestamptz) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, format,
                     visibility, join_mode, location_type, facility_id, min_rating_score_id)
  SELECT pg_temp.f('sport'), p_host, l::date, l::time, (l + interval '1 hour')::time, f.timezone, 'doubles',
         'public', 'direct', 'facility', f.id, pg_temp.f('rating')
    FROM facility f, LATERAL (SELECT p_at AT TIME ZONE f.timezone AS l) t
   WHERE f.id = pg_temp.f('fac')
  RETURNING id;
$$;

CREATE FUNCTION pg_temp.got(p_who text, p_type text, p_game uuid) RETURNS int LANGUAGE sql AS $$
  SELECT count(*)::int FROM notification
   WHERE user_id = pg_temp.f(p_who) AND type::text = p_type AND target_id = p_game;
$$;

CREATE FUNCTION pg_temp.expect(p_who text, p_type text, p_game uuid, p_n int, p_when text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  ASSERT pg_temp.got(p_who, p_type, p_game) = p_n,
    format('%s: %s got %s x %s, expected %s', p_when, p_who, pg_temp.got(p_who, p_type, p_game), p_type, p_n);
END $$;

-- Sends through the same RPCs as the app, signed in as p_sender.
CREATE FUNCTION pg_temp.app_send(p_sender text, p_type text, p_game uuid, VARIADIC p_to text[]) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_batch jsonb; v_one uuid := pg_temp.f(p_to[1]);
BEGIN
  SELECT jsonb_agg(jsonb_build_object('user_id', pg_temp.f(t), 'type', p_type, 'target_id', p_game, 'title', 'x'))
    INTO v_batch FROM unnest(p_to) t;
  PERFORM set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.f(p_sender), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  IF array_length(p_to, 1) = 1 THEN
    PERFORM insert_notification(v_one, p_type, p_game, 'x');
  ELSE
    PERFORM insert_notifications(v_batch);
  END IF;
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- ── fixtures ────────────────────────────────────────────────────────────────
DO $$
DECLARE v_p uuid[]; v_sport uuid; v_rating uuid; v_fac uuid; v_prs uuid; i int;
BEGIN
  SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
  SELECT array_agg(id) INTO v_p FROM (
    SELECT ps.player_id AS id FROM player_sport ps JOIN profile pr ON pr.id = ps.player_id
     WHERE ps.sport_id = v_sport AND ps.is_active AND NOT pr.is_demo AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 4) t;
  ASSERT array_length(v_p, 1) = 4, 'need four non-admin tennis players';
  SELECT id INTO v_fac FROM facility
   WHERE is_active AND latitude IS NOT NULL AND location IS NOT NULL AND timezone IS NOT NULL
     AND EXISTS (SELECT 1 FROM facility_sport fs WHERE fs.facility_id = facility.id AND fs.sport_id = v_sport)
   ORDER BY id LIMIT 1;
  SELECT rs.id INTO v_rating FROM rating_score rs JOIN rating_system s ON s.id = rs.rating_system_id
   WHERE s.sport_id = v_sport ORDER BY rs.value, rs.id LIMIT 1;
  INSERT INTO fx VALUES ('a', v_p[1]), ('b', v_p[2]), ('c', v_p[3]), ('d', v_p[4]),
                        ('sport', v_sport), ('fac', v_fac), ('rating', v_rating);

  DELETE FROM player_block WHERE player_id = ANY (v_p) OR blocked_player_id = ANY (v_p);
  DELETE FROM network_member WHERE player_id = ANY (v_p);
  DELETE FROM notification WHERE user_id = ANY (v_p);
  DELETE FROM match_participant WHERE player_id = ANY (v_p);
  DELETE FROM player_availability WHERE player_id = ANY (v_p);
  UPDATE match SET cancelled_at = now() WHERE cancelled_at IS NULL AND match_date >= current_date - 2;
  UPDATE admin_settings SET value = value || '{"enabled": true, "rollout_pct": 100}' WHERE key LIKE 'momentum\_%';

  FOR i IN 1..4 LOOP
    INSERT INTO player_rating_score (player_id, rating_score_id) VALUES (v_p[i], v_rating)
      ON CONFLICT (player_id, rating_score_id) DO UPDATE SET updated_at = now()
      RETURNING id INTO v_prs;
    UPDATE player_sport SET active_rating_score_id = v_prs WHERE player_id = v_p[i] AND sport_id = v_sport;
    UPDATE player SET timezone = f.timezone, max_travel_distance = 50, push_notifications_enabled = true,
                      latitude = f.latitude, longitude = f.longitude
      FROM facility f WHERE f.id = v_fac AND player.id = v_p[i];
    -- Free all week, so they rank first and qualify for the rhythm nudge.
    INSERT INTO player_availability (player_id, day, hour_of_day, is_active, last_confirmed_at)
    SELECT v_p[i], d::day_enum, h, true, now()
      FROM unnest(ARRAY['monday','tuesday','wednesday','thursday','friday','saturday','sunday']) d,
           generate_series(6, 21) h;
  END LOOP;
END $$;

-- Seats and invitations held before the block.
INSERT INTO fx VALUES
  ('shared', pg_temp.game(pg_temp.f('a'), now() + interval '3 days')),
  ('invited', pg_temp.game(pg_temp.f('a'), now() + interval '4 hours')),
  ('waiting', pg_temp.game(pg_temp.f('a'), now() + interval '4 days'));
INSERT INTO match_participant (match_id, player_id, status, created_at) VALUES
  (pg_temp.f('shared'),  pg_temp.f('b'), 'joined',     now() - interval '1 day'),
  (pg_temp.f('invited'), pg_temp.f('b'), 'pending',    now() - interval '1 day'),
  (pg_temp.f('invited'), pg_temp.f('c'), 'pending',    now() - interval '1 day'),
  (pg_temp.f('waiting'), pg_temp.f('b'), 'waitlisted', now() - interval '1 day'),
  (pg_temp.f('waiting'), pg_temp.f('c'), 'waitlisted', now() - interval '1 day');
SELECT pg_temp.expect('b', 'nearby_match_available', pg_temp.f('shared'), 1, 'fixture, no block');

-- ── every push that offers a game, one direction then the other ──────────────
CREATE FUNCTION pg_temp.run(p_dir text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_new uuid; v_soon uuid; v_tom uuid; v_tom_d uuid; v_net uuid; v_old uuid; v_open int; v_hour int; v_l timestamp;
BEGIN
  DELETE FROM notification WHERE user_id IN (pg_temp.f('b'), pg_temp.f('c'), pg_temp.f('d'));

  -- Nearby.
  v_new := pg_temp.game(pg_temp.f('a'), now() + interval '5 days');
  PERFORM pg_temp.expect('b', 'nearby_match_available', v_new, 0, p_dir);
  PERFORM pg_temp.expect('c', 'nearby_match_available', v_new, 1, p_dir);
  -- And the other way round: B's game, A not told.
  v_new := pg_temp.game(pg_temp.f('b'), now() + interval '6 days');
  PERFORM pg_temp.expect('a', 'nearby_match_available', v_new, 0, p_dir);
  PERFORM pg_temp.expect('c', 'nearby_match_available', v_new, 1, p_dir);
  UPDATE match SET cancelled_at = now() WHERE id = v_new;

  -- Last-minute spot.
  v_soon := pg_temp.game(pg_temp.f('a'), now() + interval '3 hours');
  PERFORM send_last_minute_spot_pushes();
  PERFORM pg_temp.expect('b', 'match_last_minute_spots', v_soon, 0, p_dir);
  PERFORM pg_temp.expect('c', 'match_last_minute_spots', v_soon, 1, p_dir);
  UPDATE match SET cancelled_at = now() WHERE id = v_soon;

  -- Reminder of an invitation sent before the block.
  PERFORM send_pending_invite_reminders();
  PERFORM pg_temp.expect('b', 'match_invitation', pg_temp.f('invited'), 0, p_dir || ', reminder');
  PERFORM pg_temp.expect('c', 'match_invitation', pg_temp.f('invited'), 1, p_dir || ', reminder');

  -- "Resend invitation" and "a spot opened", sent by the host's app.
  PERFORM pg_temp.app_send('a', 'match_invitation', pg_temp.f('invited'), 'b');
  PERFORM pg_temp.app_send('a', 'match_invitation', pg_temp.f('invited'), 'c');
  PERFORM pg_temp.expect('b', 'match_invitation', pg_temp.f('invited'), 0, p_dir || ', resend');
  PERFORM pg_temp.expect('c', 'match_invitation', pg_temp.f('invited'), 2, p_dir || ', resend');
  PERFORM pg_temp.app_send('a', 'match_spot_opened', pg_temp.f('waiting'), 'b', 'c');
  PERFORM pg_temp.expect('b', 'match_spot_opened', pg_temp.f('waiting'), 0, p_dir);
  PERFORM pg_temp.expect('c', 'match_spot_opened', pg_temp.f('waiting'), 1, p_dir);

  -- News about a game they share.
  PERFORM pg_temp.app_send('a', 'match_updated', pg_temp.f('shared'), 'b');
  PERFORM pg_temp.app_send('a', 'match_cancelled', pg_temp.f('shared'), 'b');
  PERFORM pg_temp.app_send('a', 'match_starting_soon', pg_temp.f('shared'), 'b');
  PERFORM pg_temp.expect('b', 'match_updated', pg_temp.f('shared'), 1, p_dir);
  PERFORM pg_temp.expect('b', 'match_cancelled', pg_temp.f('shared'), 1, p_dir);
  PERFORM pg_temp.expect('b', 'match_starting_soon', pg_temp.f('shared'), 1, p_dir);

  -- Play rhythm: B is offered D's later game instead of A's, C still gets A's.
  SELECT (now() AT TIME ZONE timezone) INTO v_l FROM facility WHERE id = pg_temp.f('fac');
  v_hour := extract(hour FROM v_l);
  SELECT pg_temp.game(pg_temp.f('a'), ((v_l::date + 1) + time '10:00') AT TIME ZONE timezone),
         pg_temp.game(pg_temp.f('d'), ((v_l::date + 1) + time '10:30') AT TIME ZONE timezone)
    INTO v_tom, v_tom_d FROM facility WHERE id = pg_temp.f('fac');
  PERFORM send_play_rhythm_nudges(v_hour);
  PERFORM pg_temp.expect('b', 'play_rhythm_nudge', v_tom, 0, p_dir);
  PERFORM pg_temp.expect('b', 'play_rhythm_nudge', v_tom_d, 1, p_dir);
  PERFORM pg_temp.expect('c', 'play_rhythm_nudge', v_tom, 1, p_dir);

  -- "Your game didn't fill": the count matches the list B will open.
  v_old := pg_temp.game(pg_temp.f('b'), now() - interval '1 hour');
  PERFORM send_unfilled_host_recovery();
  SELECT (payload ->> 'openMatchCount')::int INTO v_open FROM notification
   WHERE user_id = pg_temp.f('b') AND type = 'match_unfilled_recovery' AND target_id = v_old;
  ASSERT v_open = 1, format('%s: B was told of %s open games, only D''s should count', p_dir, v_open);
  UPDATE match SET cancelled_at = now() WHERE id IN (v_old, v_tom, v_tom_d);

  -- Group "new game" push.
  INSERT INTO network (name, network_type_id, created_by)
  SELECT '[TEST-BLOCK] ' || p_dir, id, pg_temp.f('d') FROM network_type WHERE name = 'player_group' RETURNING id INTO v_net;
  INSERT INTO network_member (network_id, player_id, status)
  SELECT v_net, pg_temp.f(k), 'active' FROM unnest(ARRAY['a','b','c']) k ON CONFLICT DO NOTHING;
  v_new := pg_temp.game(pg_temp.f('a'), now() + interval '7 days');
  PERFORM pg_temp.expect('b', 'match_new_available', v_new, 0, p_dir);
  PERFORM pg_temp.expect('c', 'match_new_available', v_new, 1, p_dir);
  UPDATE match SET cancelled_at = now() WHERE id = v_new;
  DELETE FROM network_member WHERE network_id = v_net;
END $$;

INSERT INTO player_block (player_id, blocked_player_id) VALUES (pg_temp.f('a'), pg_temp.f('b'));
SELECT pg_temp.run('A blocked B');
DELETE FROM player_block WHERE player_id = pg_temp.f('a');
INSERT INTO player_block (player_id, blocked_player_id) VALUES (pg_temp.f('b'), pg_temp.f('a'));
SELECT pg_temp.run('B blocked A');

-- ── an official league game is exempt ────────────────────────────────────────
DO $$
DECLARE v_org uuid; v_l leagues; v_sea seasons; v_sess sessions; v_game uuid;
BEGIN
  SELECT ps.player_id INTO v_org FROM player_sport ps
   WHERE ps.sport_id = pg_temp.f('sport') AND ps.is_active AND NOT public.is_admin(ps.player_id)
     AND ps.player_id NOT IN (SELECT id FROM fx) ORDER BY ps.player_id LIMIT 1;
  v_game := pg_temp.game(pg_temp.f('a'), now() + interval '3 days');
  INSERT INTO admin (id, role) VALUES (v_org, 'support');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org)::text, true);
  SELECT * INTO v_l FROM league_create('[TEST-BLOCK] league', pg_temp.f('sport'));
  SELECT * INTO v_sea FROM season_create(v_l.id, 'S1', current_date, current_date + 60);
  SELECT * INTO v_sea FROM season_open(v_sea.id, v_sea.version);
  SELECT * INTO v_sess FROM session_create(v_sea.id, 'N1', now() + interval '3 days');
  DELETE FROM admin WHERE id = v_org;
  PERFORM set_config('request.jwt.claims', '', true);
  INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, match_id)
  VALUES (v_sess.id, ARRAY[pg_temp.f('a')], ARRAY[pg_temp.f('b')], v_game);
  INSERT INTO match_participant (match_id, player_id, status) VALUES (v_game, pg_temp.f('b'), 'pending');
  PERFORM pg_temp.app_send('a', 'match_invitation', v_game, 'b');
  PERFORM pg_temp.expect('b', 'match_invitation', v_game, 1, 'official game');
END $$;

-- ── unblocking restores pushes ───────────────────────────────────────────────
DO $$
DECLARE v_new uuid;
BEGIN
  DELETE FROM player_block WHERE player_id = pg_temp.f('b');
  DELETE FROM notification WHERE user_id = pg_temp.f('b');
  v_new := pg_temp.game(pg_temp.f('a'), now() + interval '8 days');
  PERFORM pg_temp.expect('b', 'nearby_match_available', v_new, 1, 'after unblocking');
END $$;

ROLLBACK;
