-- Covers *_games_respect_player_blocks: a block hides games in both directions
-- and closes every way into them, without touching games already shared.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/games_respect_player_blocks_test.sql
--
-- One transaction, ROLLBACK at the end. Non-admin players only.

BEGIN;

CREATE TEMP TABLE fx (k text PRIMARY KEY, id uuid) ON COMMIT DROP;
GRANT SELECT ON fx TO authenticated, anon;

CREATE FUNCTION pg_temp.f(p text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM fx WHERE k = p $$;

CREATE FUNCTION pg_temp.act_as(p uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  RESET ROLE;
  IF p IS NULL THEN
    PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
    SET LOCAL ROLE anon;
  ELSE
    PERFORM set_config('request.jwt.claims',
      json_build_object('sub', p, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
  END IF;
END $$;

CREATE FUNCTION pg_temp.game(p_host uuid, p_start time, p_format match_format_enum,
                             p_mode match_join_mode_enum DEFAULT 'direct', p_day int DEFAULT 2)
RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, format,
                     visibility, join_mode, location_type, facility_id, min_rating_score_id)
  VALUES (pg_temp.f('sport'), p_host, current_date + p_day, p_start, p_start + interval '1 hour',
          'America/Toronto', p_format, 'public', p_mode, 'facility', pg_temp.f('fac'), pg_temp.f('rating'))
  RETURNING id;
$$;

-- Every list and count, as the current role. One row per surface.
CREATE FUNCTION pg_temp.seen(p_game uuid) RETURNS TABLE (surface text, n int) LANGUAGE sql AS $$
  WITH fac AS (SELECT latitude::float8 lat, longitude::float8 lng FROM facility WHERE id = pg_temp.f('fac'))
  SELECT 'search_public_matches', count(*)::int FROM fac,
    search_public_matches(lat, lng, 5, pg_temp.f('sport'), p_limit => 5000) s WHERE s.match_id = p_game
  UNION ALL
  SELECT 'search_public_matches by court', count(*)::int FROM fac,
    search_public_matches(lat, lng, NULL, pg_temp.f('sport'), p_limit => 5000, p_facility_id => pg_temp.f('fac')) s
    WHERE s.match_id = p_game
  UNION ALL
  SELECT 'search_matches_nearby', count(*)::int FROM fac,
    search_matches_nearby(lat, lng, 5, pg_temp.f('sport'), 5000) s WHERE s.match_id = p_game
  UNION ALL
  SELECT 'get_nearby_public_matches', count(*)::int FROM fac,
    get_nearby_public_matches(pg_temp.f('sport'), lat, lng, 5, NULL, 5000) s
    WHERE (s.match_payload ->> 'id')::uuid = p_game;
$$;

-- Signed-in-only surfaces.
CREATE FUNCTION pg_temp.seen_signed_in(p_game uuid) RETURNS TABLE (surface text, n int) LANGUAGE sql AS $$
  SELECT * FROM pg_temp.seen(p_game)
  UNION ALL
  SELECT 'get_checkin_match_opportunities', count(*)::int
    FROM get_checkin_match_opportunities(
      (SELECT jsonb_agg(jsonb_build_object('day', d, 'hour', h))
         FROM unnest(ARRAY['monday','tuesday','wednesday','thursday','friday','saturday','sunday']) d,
              generate_series(0, 23) h), 'America/Toronto', 5000, pg_temp.f('sport')) o
    WHERE o.match_id = p_game
  UNION ALL
  SELECT 'get_upcoming_games_from_co_players', count(*)::int
    FROM get_upcoming_games_from_co_players(pg_temp.f('past'), 5000) g WHERE g.match_id = p_game
  UNION ALL
  SELECT 'filter_games_by_block', count(*)::int FROM filter_games_by_block(ARRAY[p_game]) g;
$$;

-- New functions start closed to clients (default privileges), temp ones included.
GRANT EXECUTE ON FUNCTION pg_temp.f(text), pg_temp.seen(uuid), pg_temp.seen_signed_in(uuid) TO authenticated, anon;

CREATE FUNCTION pg_temp.expect(p_who text, p_game uuid, p_n int) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record;
BEGIN
  PERFORM pg_temp.act_as(pg_temp.f(p_who));
  FOR r IN SELECT * FROM pg_temp.seen_signed_in(p_game) LOOP
    ASSERT r.n = p_n, format('%s: %s returned %s, expected %s', p_who, r.surface, r.n, p_n);
  END LOOP;
  RESET ROLE;
END $$;

-- Runs a write as a player and returns 'ok', 'skipped' or the error message.
CREATE FUNCTION pg_temp.try(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_n int;
BEGIN
  PERFORM pg_temp.act_as(pg_temp.f(p_who));
  EXECUTE p_sql;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RESET ROLE;
  RETURN CASE WHEN v_n = 0 THEN 'skipped' ELSE 'ok' END;
EXCEPTION WHEN OTHERS THEN
  RESET ROLE;
  RETURN SQLERRM;
END $$;

CREATE FUNCTION pg_temp.enter(p_who text, p_game uuid, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.try(p_who, format(
    'INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, %L)',
    p_game, pg_temp.f(p_who), p_status));
$$;

CREATE FUNCTION pg_temp.move(p_who text, p_player text, p_game uuid, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.try(p_who, format(
    'UPDATE match_participant SET status = %L WHERE match_id = %L AND player_id = %L',
    p_status, p_game, pg_temp.f(p_player)));
$$;

-- ── fixtures ────────────────────────────────────────────────────────────────
DO $$
DECLARE v_p uuid[]; v_sport uuid; v_rating uuid; v_fac uuid; v_prs uuid; i int; v_past uuid;
BEGIN
  SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
  SELECT array_agg(id) INTO v_p FROM (
    SELECT ps.player_id AS id FROM player_sport ps
     WHERE ps.sport_id = v_sport AND ps.is_active = true AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 4) t;
  ASSERT array_length(v_p, 1) = 4, 'need four non-admin tennis players';
  SELECT id INTO v_fac FROM facility
   WHERE is_active AND latitude IS NOT NULL AND location IS NOT NULL
     AND EXISTS (SELECT 1 FROM facility_sport fs WHERE fs.facility_id = facility.id AND fs.sport_id = v_sport)
   ORDER BY id LIMIT 1;
  SELECT rs.id INTO v_rating FROM rating_score rs JOIN rating_system s ON s.id = rs.rating_system_id
   WHERE s.sport_id = v_sport ORDER BY rs.value, rs.id LIMIT 1;

  INSERT INTO fx VALUES ('a', v_p[1]), ('b', v_p[2]), ('c', v_p[3]), ('d', v_p[4]),
                        ('sport', v_sport), ('fac', v_fac), ('rating', v_rating);

  DELETE FROM player_block WHERE player_id = ANY (v_p) OR blocked_player_id = ANY (v_p);

  -- Same rating and home court for all, so every list would show every game.
  FOR i IN 1..4 LOOP
    INSERT INTO player_rating_score (player_id, rating_score_id) VALUES (v_p[i], v_rating)
      ON CONFLICT (player_id, rating_score_id) DO UPDATE SET updated_at = now()
      RETURNING id INTO v_prs;
    UPDATE player_sport SET active_rating_score_id = v_prs WHERE player_id = v_p[i] AND sport_id = v_sport;
    UPDATE player SET timezone = 'America/Toronto', max_travel_distance = 50,
                      latitude = f.latitude, longitude = f.longitude
      FROM facility f WHERE f.id = v_fac AND player.id = v_p[i];
  END LOOP;

  v_past := pg_temp.game(v_p[4], '08:00', 'doubles', 'direct', -1);
  INSERT INTO match_participant (match_id, player_id, status)
  VALUES (v_past, v_p[1], 'joined'), (v_past, v_p[2], 'joined'), (v_past, v_p[3], 'joined');

  INSERT INTO fx VALUES ('past', v_past),
    ('game_a', pg_temp.game(v_p[1], '10:00', 'doubles')),
    ('game_b', pg_temp.game(v_p[2], '12:00', 'doubles')),
    ('game_c', pg_temp.game(v_p[3], '14:00', 'doubles')),
    -- Shared before the block: B is in A's game, A is in B's.
    ('shared_a', pg_temp.game(v_p[1], '16:00', 'doubles')),
    ('shared_b', pg_temp.game(v_p[2], '18:00', 'doubles')),
    -- B's older request, invitation and waitlist spot in A's games.
    ('req', pg_temp.game(v_p[1], '08:00', 'doubles', 'request')),
    ('inv', pg_temp.game(v_p[1], '09:00', 'doubles')),
    ('inv2', pg_temp.game(v_p[1], '09:30', 'doubles')),
    ('wait', pg_temp.game(v_p[1], '11:00', 'doubles')),
    ('gone', pg_temp.game(v_p[1], '13:00', 'doubles'));
  INSERT INTO match_participant (match_id, player_id, status) VALUES
    (pg_temp.f('shared_a'), v_p[2], 'joined'),
    (pg_temp.f('shared_b'), v_p[1], 'joined'),
    (pg_temp.f('req'),  v_p[2], 'requested'),
    (pg_temp.f('inv'),  v_p[2], 'pending'),
    (pg_temp.f('inv2'), v_p[2], 'pending'),
    (pg_temp.f('wait'), v_p[2], 'waitlisted'),
    (pg_temp.f('gone'), v_p[2], 'left');
  INSERT INTO match_time_suggestion (match_id, suggester_id, suggested_start_time)
  VALUES (pg_temp.f('inv2'), v_p[2], '20:00');
END $$;

-- ── 1. no block: every surface shows every game (the fixture is sound) ───────
SELECT pg_temp.expect('b', pg_temp.f('game_a'), 1);
SELECT pg_temp.expect('a', pg_temp.f('game_b'), 1);
SELECT pg_temp.expect('c', pg_temp.f('game_a'), 1);

CREATE TEMP TABLE before_block ON COMMIT DROP AS SELECT ''::text AS who, 0 AS listed, 0 AS counted, 0 AS court WHERE false;
GRANT ALL ON before_block TO authenticated, anon;
CREATE FUNCTION pg_temp.totals(p_who text) RETURNS TABLE (listed int, counted int, court int) LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.act_as(pg_temp.f(p_who));
  RETURN QUERY
  WITH fac AS (SELECT latitude::float8 lat, longitude::float8 lng FROM facility WHERE id = pg_temp.f('fac'))
  SELECT (SELECT count(*)::int FROM fac, search_public_matches(lat, lng, 5, pg_temp.f('sport'), p_limit => 5000)),
         (SELECT c FROM fac, search_public_matches_count(lat, lng, 5, pg_temp.f('sport')) c),
         (SELECT s.upcoming_match_count FROM fac, search_facilities_nearby(
            ARRAY[pg_temp.f('sport')], lat, lng, p_max_distance_km => 1, p_limit => 500) s
           WHERE s.id = pg_temp.f('fac'));
  RESET ROLE;
END $$;
INSERT INTO before_block SELECT w, t.* FROM unnest(ARRAY['a','b','c','guest']) w, pg_temp.totals(w) t;

INSERT INTO player_block (player_id, blocked_player_id) VALUES (pg_temp.f('a'), pg_temp.f('b'));

-- ── 2. lists and counts, both directions, unrelated player, guest ────────────
SELECT pg_temp.expect('b', pg_temp.f('game_a'), 0);
SELECT pg_temp.expect('a', pg_temp.f('game_b'), 0);
SELECT pg_temp.expect('b', pg_temp.f('game_c'), 1);
SELECT pg_temp.expect('a', pg_temp.f('game_c'), 1);
SELECT pg_temp.expect('c', pg_temp.f('game_a'), 1);
SELECT pg_temp.expect('c', pg_temp.f('game_b'), 1);

DO $$
DECLARE r record; v_a int; v_b int;
BEGIN
  PERFORM pg_temp.act_as(NULL);
  FOR r IN SELECT * FROM pg_temp.seen(pg_temp.f('game_a')) UNION ALL SELECT * FROM pg_temp.seen(pg_temp.f('game_b')) LOOP
    ASSERT r.n = 1, format('guest: %s returned %s', r.surface, r.n);
  END LOOP;
  RESET ROLE;

  -- A hosts 7 upcoming games, B hosts 2.
  FOR r IN SELECT w, b.listed bl, b.counted bc, b.court bk, t.listed, t.counted, t.court,
                  CASE w WHEN 'b' THEN 7 WHEN 'a' THEN 2 ELSE 0 END AS hidden
             FROM unnest(ARRAY['a','b','c','guest']) w JOIN before_block b ON b.who = w, pg_temp.totals(w) t LOOP
    ASSERT r.listed = r.counted, format('%s: list %s <> count %s', r.w, r.listed, r.counted);
    ASSERT r.bl - r.listed = r.hidden, format('%s: %s games hidden from the list, expected %s', r.w, r.bl - r.listed, r.hidden);
    ASSERT r.court IS NOT NULL AND r.bk - r.court = r.hidden, format('%s: %s games hidden from the court count, expected %s', r.w, r.bk - r.court, r.hidden);
  END LOOP;

  -- Pages of 3 have no holes or repeats and add up to the count.
  PERFORM pg_temp.act_as(pg_temp.f('b'));
  WITH fac AS (SELECT latitude::float8 lat, longitude::float8 lng FROM facility WHERE id = pg_temp.f('fac')),
  n AS (SELECT c FROM fac, search_public_matches_count(lat, lng, 5, pg_temp.f('sport')) c),
  pages AS (
    SELECT o, s.match_id FROM fac, n, generate_series(0, n.c + 3, 3) o,
      LATERAL search_public_matches(lat, lng, 5, pg_temp.f('sport'), p_limit => 3, p_offset => o) s)
  SELECT count(DISTINCT match_id)::int, (SELECT c FROM n) INTO v_a, v_b FROM pages
   WHERE NOT EXISTS (SELECT 1 FROM (SELECT o, count(*) k FROM pages GROUP BY o) q, n
                      WHERE q.k < 3 AND q.o + 3 <= n.c);
  ASSERT v_a = v_b, format('paging: %s distinct games, count says %s', v_a, v_b);
  RESET ROLE;
END $$;

-- ── 3. every way in is refused, and the error never mentions a block ─────────
DO $$
DECLARE v_no constant text := 'MATCH_UNAVAILABLE'; v_r text; s text; v_dm uuid; v_msg uuid;
BEGIN
  FOREACH s IN ARRAY ARRAY['joined', 'requested', 'waitlisted'] LOOP
    v_r := pg_temp.enter('b', pg_temp.f('game_a'), s); ASSERT v_r = v_no, 'B ' || s || ': ' || v_r;
    v_r := pg_temp.enter('a', pg_temp.f('game_b'), s); ASSERT v_r = v_no, 'A ' || s || ': ' || v_r;
  END LOOP;

  v_r := pg_temp.move('b', 'b', pg_temp.f('inv'), 'joined');      ASSERT v_r = v_no, 'old invitation: ' || v_r;
  v_r := pg_temp.move('b', 'b', pg_temp.f('wait'), 'joined');     ASSERT v_r = v_no, 'old waitlist spot: ' || v_r;
  v_r := pg_temp.move('b', 'b', pg_temp.f('gone'), 'joined');     ASSERT v_r = v_no, 'rejoin after leaving: ' || v_r;
  v_r := pg_temp.move('b', 'b', pg_temp.f('gone'), 'requested');  ASSERT v_r = v_no, 're-request: ' || v_r;
  v_r := pg_temp.move('a', 'b', pg_temp.f('req'), 'joined');      ASSERT v_r = v_no, 'host accepts old request: ' || v_r;

  v_r := pg_temp.try('a', format('SELECT accept_match_time_suggestion(id) FROM match_time_suggestion WHERE match_id = %L', pg_temp.f('inv2')));
  ASSERT v_r = v_no, 'accepting a time suggested by the invitee: ' || v_r;

  -- Repointing a row the player already owns would skip a status-only check.
  v_r := pg_temp.try('b', format('UPDATE match_participant SET match_id = %L WHERE match_id = %L AND player_id = %L',
                                 pg_temp.f('game_a'), pg_temp.f('past'), pg_temp.f('b')));
  ASSERT v_r = v_no, 'moving an existing row onto the game: ' || v_r;

  -- A host dropping the other player straight in.
  v_r := pg_temp.try('b', format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''joined'')',
                                 pg_temp.f('game_b'), pg_temp.f('a')));
  ASSERT v_r = v_no, 'host seats the other player: ' || v_r;
  -- Even with an agreed time, as when a tournament books it.
  PERFORM set_config('rallia.agreed_option', 'on', true);
  v_r := pg_temp.try('b', format('SELECT create_casual_match(%L, now() + interval ''3 days'', ARRAY[%L]::uuid[])',
                                 pg_temp.f('sport'), pg_temp.f('a')));
  ASSERT v_r = v_no, 'create_casual_match with the other player: ' || v_r;
  PERFORM set_config('rallia.agreed_option', '', true);

  -- The service role (web join) goes through the same door.
  BEGIN
    INSERT INTO match_participant (match_id, player_id, status) VALUES (pg_temp.f('game_a'), pg_temp.f('b'), 'joined');
    ASSERT false, 'service-side join went through';
  EXCEPTION WHEN raise_exception THEN ASSERT SQLERRM = v_no, SQLERRM; END;

  -- A batch of invitations keeps the others and drops only the blocked one.
  v_r := pg_temp.try('a', format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%1$L, %2$L, ''pending''), (%1$L, %3$L, ''pending'')',
                                 pg_temp.f('game_a'), pg_temp.f('b'), pg_temp.f('c')));
  ASSERT v_r = 'ok', 'invite batch: ' || v_r;
  ASSERT (SELECT array_agg(player_id) FROM match_participant WHERE match_id = pg_temp.f('game_a') AND status = 'pending')
         = ARRAY[pg_temp.f('c')], 'invite batch should hold C only';
  v_r := pg_temp.move('a', 'b', pg_temp.f('gone'), 'pending');
  ASSERT v_r = 'skipped', 're-invite: ' || v_r;

  -- Unrelated players are not affected.
  v_r := pg_temp.enter('d', pg_temp.f('game_a'), 'joined');    ASSERT v_r = 'ok', 'D joins A: ' || v_r;
  v_r := pg_temp.enter('d', pg_temp.f('game_b'), 'requested'); ASSERT v_r = 'ok', 'D requests B: ' || v_r;
  v_r := pg_temp.move('c', 'c', pg_temp.f('game_a'), 'joined'); ASSERT v_r = 'ok', 'C accepts A: ' || v_r;
  v_r := pg_temp.enter('b', pg_temp.f('game_c'), 'joined');    ASSERT v_r = 'ok', 'B joins C: ' || v_r;
END $$;

-- ── 4. nobody can look a block up ────────────────────────────────────────────
DO $$
DECLARE v_n int;
BEGIN
  PERFORM pg_temp.act_as(pg_temp.f('b'));
  SELECT count(*) INTO v_n FROM player_block WHERE player_id = pg_temp.f('a');
  RESET ROLE;
  ASSERT v_n = 0, 'B can read that A blocked them';
  ASSERT NOT has_function_privilege('authenticated', 'private.blocked_player_ids(uuid)', 'execute'), 'helper open to authenticated';
  ASSERT NOT has_function_privilege('anon', 'private.blocked_player_ids(uuid)', 'execute'), 'helper open to anon';
END $$;

-- ── 5. games already shared keep working ─────────────────────────────────────
DO $$
DECLARE v_r text; g text; v_n int;
BEGIN
  SELECT count(*) INTO v_n FROM match_participant
   WHERE status = 'joined' AND (match_id, player_id) IN
     ((pg_temp.f('shared_a'), pg_temp.f('b')), (pg_temp.f('shared_b'), pg_temp.f('a')));
  ASSERT v_n = 2, 'the block removed someone from a shared game';

  FOREACH g IN ARRAY ARRAY['a', 'b'] LOOP
    -- g hosts, o is the guest
    DECLARE o text := CASE g WHEN 'a' THEN 'b' ELSE 'a' END; v_g uuid := pg_temp.f('shared_' || g);
    BEGIN
      v_r := pg_temp.move(o, o, v_g, 'joined'); ASSERT v_r = 'ok', 're-stamp: ' || v_r;
      v_r := pg_temp.try(o, format('UPDATE match_participant SET status = status, feedback_completed = true, showed_up = true, star_rating = 4, match_outcome = ''played'' WHERE match_id = %L AND player_id = %L', v_g, pg_temp.f(o)));
      ASSERT v_r = 'ok', 'feedback: ' || v_r;
      v_r := pg_temp.try(g, format('UPDATE match_participant SET team_number = 2, score = 6 WHERE match_id = %L AND player_id = %L', v_g, pg_temp.f(o)));
      ASSERT v_r = 'ok', 'score: ' || v_r;
      v_r := pg_temp.try(o, format('SELECT check_in_to_match(%L)', v_g)); ASSERT v_r = 'ok', 'check-in: ' || v_r;
      v_r := pg_temp.move(o, o, v_g, 'left'); ASSERT v_r = 'ok', 'leave: ' || v_r;
    END;
  END LOOP;
  v_r := pg_temp.move('b', 'b', pg_temp.f('inv'), 'declined'); ASSERT v_r = 'ok', 'decline: ' || v_r;
  v_r := pg_temp.move('a', 'b', pg_temp.f('req'), 'refused');  ASSERT v_r = 'ok', 'reject: ' || v_r;
END $$;

-- ── 6. official games are exempt, including a rebooking ──────────────────────
DO $$
DECLARE
  v_t tournaments; v_ver int; v_tm tournament_matches; v_org uuid; v_p uuid[]; v_conv uuid; v_msg uuid;
  v_g1 uuid; v_g2 uuid; v_game uuid; v_l leagues; v_sea seasons; v_sess sessions; v_r text; i int;
BEGIN
  v_p := ARRAY[pg_temp.f('a'), pg_temp.f('b'), pg_temp.f('c'), pg_temp.f('d')];
  SELECT ps.player_id INTO v_org FROM player_sport ps
   WHERE ps.sport_id = pg_temp.f('sport') AND ps.is_active = true AND NOT public.is_admin(ps.player_id)
     AND ps.player_id <> ALL (v_p) ORDER BY ps.player_id LIMIT 1;
  UPDATE tournaments SET created_at = created_at - interval '2 days' WHERE organizer_id = v_org;
  INSERT INTO admin (id, role) VALUES (v_org, 'support');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org)::text, true);
  SELECT * INTO v_t FROM tournament_create('[TEST-BLOCK] cup', pg_temp.f('sport'), 4::smallint,
                                           now() + interval '1 day', now() + interval '20 days', p_visibility => 'public');
  DELETE FROM admin WHERE id = v_org;
  PERFORM tournament_open_registration(v_t.id, v_t.version);
  FOR i IN 1..4 LOOP
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[i])::text, true);
    PERFORM tournament_register(v_t.id, NULL);
  END LOOP;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org)::text, true);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id; PERFORM tournament_close_registration(v_t.id, v_ver);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id; PERFORM tournament_generate_bracket(v_t.id, v_ver);

  -- Whoever A drew, make that player the other half of the block.
  SELECT tm.* INTO v_tm FROM tournament_matches tm
   WHERE tm.tournament_id = v_t.id AND EXISTS (SELECT 1 FROM tournament_registrations r
     WHERE r.id IN (tm.player1_registration_id, tm.player2_registration_id) AND r.user_id = v_p[1]);
  INSERT INTO fx SELECT 'opp', r.user_id FROM tournament_registrations r
   WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id) AND r.user_id <> v_p[1];
  INSERT INTO player_block (player_id, blocked_player_id) VALUES (v_p[1], pg_temp.f('opp')) ON CONFLICT DO NOTHING;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.f('opp'))::text, true);
  v_conv := get_or_create_tournament_round_chat(v_tm.id);

  INSERT INTO message (conversation_id, sender_id, content, metadata) VALUES (v_conv, pg_temp.f('opp'), 'x', '{}') RETURNING id INTO v_msg;
  -- The votes are not what this file is about.
  PERFORM set_config('rallia.agreed_option', 'on', true);
  v_g1 := create_casual_match(pg_temp.f('sport'), now() + interval '3 days', ARRAY[v_p[1]], p_source_message_id => v_msg);
  ASSERT EXISTS (SELECT 1 FROM match_participant WHERE match_id = v_g1 AND player_id = v_p[1] AND status = 'joined'), 'official game lost its player';
  ASSERT EXISTS (SELECT 1 FROM tournament_matches WHERE id = v_tm.id AND match_id = v_g1), 'fixture: game not linked';

  v_r := pg_temp.move('a', 'a', v_g1, 'left');   ASSERT v_r = 'ok', 'official leave: ' || v_r;
  v_r := pg_temp.move('a', 'a', v_g1, 'joined'); ASSERT v_r = 'ok', 'official rejoin: ' || v_r;

  UPDATE match SET cancelled_at = now() WHERE id = v_g1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.f('opp'))::text, true);
  INSERT INTO message (conversation_id, sender_id, content, metadata) VALUES (v_conv, pg_temp.f('opp'), 'y', '{}') RETURNING id INTO v_msg;
  v_g2 := create_casual_match(pg_temp.f('sport'), now() + interval '4 days', ARRAY[v_p[1]], p_source_message_id => v_msg);
  ASSERT v_g2 <> v_g1 AND EXISTS (SELECT 1 FROM match_participant WHERE match_id = v_g2 AND player_id = v_p[1] AND status = 'joined'),
    'rebooked official game lost its player';
  ASSERT COALESCE(current_setting('rallia.official_game', true), '') = '', 'the exemption outlived the booking';

  -- That chat cannot be used to seat someone who is not in it.
  DELETE FROM conversation_participant WHERE conversation_id = v_conv AND player_id = v_p[1];
  INSERT INTO message (conversation_id, sender_id, content, metadata) VALUES (v_conv, pg_temp.f('opp'), 'z', '{}') RETURNING id INTO v_msg;
  BEGIN
    PERFORM create_casual_match(pg_temp.f('sport'), now() + interval '5 days', ARRAY[v_p[1]], p_source_message_id => v_msg);
    ASSERT false, 'official chat used to seat an outsider';
  EXCEPTION WHEN raise_exception THEN ASSERT SQLERRM = 'MATCH_UNAVAILABLE', SQLERRM; END;
  PERFORM set_config('rallia.agreed_option', '', true);

  -- League session games.
  v_game := pg_temp.game(v_p[1], '21:00', 'doubles');
  v_r := pg_temp.enter('b', v_game, 'joined'); ASSERT v_r = 'MATCH_UNAVAILABLE', 'before the league link: ' || v_r;
  INSERT INTO admin (id, role) VALUES (v_org, 'support');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org)::text, true);
  SELECT * INTO v_l FROM league_create('[TEST-BLOCK] league', pg_temp.f('sport'), p_visibility => 'public');
  SELECT * INTO v_sea FROM season_create(v_l.id, 'S1', current_date, current_date + 60);
  SELECT * INTO v_sea FROM season_open(v_sea.id, v_sea.version);
  SELECT * INTO v_sess FROM session_create(v_sea.id, 'N1', now() + interval '3 days');
  DELETE FROM admin WHERE id = v_org;
  INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, match_id)
  VALUES (v_sess.id, ARRAY[v_p[1]], ARRAY[v_p[2]], v_game);
  v_r := pg_temp.enter('b', v_game, 'joined'); ASSERT v_r = 'ok', 'league game: ' || v_r;

  DELETE FROM player_block WHERE player_id = v_p[1] AND blocked_player_id = pg_temp.f('opp');
END $$;

-- ── 7. the blocker's side is symmetric, and unblocking restores access ───────
DELETE FROM player_block WHERE pg_temp.f('a') IN (player_id, blocked_player_id);
INSERT INTO player_block (player_id, blocked_player_id) VALUES (pg_temp.f('b'), pg_temp.f('a'));
SELECT pg_temp.expect('b', pg_temp.f('req'), 0);
SELECT pg_temp.expect('a', pg_temp.f('game_b'), 0);

DELETE FROM player_block WHERE player_id = pg_temp.f('b') AND blocked_player_id = pg_temp.f('a');
SELECT pg_temp.expect('a', pg_temp.f('game_b'), 1);
DO $$
DECLARE v_r text;
BEGIN
  v_r := pg_temp.enter('a', pg_temp.f('game_b'), 'joined');   ASSERT v_r = 'ok', 'A joins after unblock: ' || v_r;
  v_r := pg_temp.move('b', 'b', pg_temp.f('wait'), 'joined'); ASSERT v_r = 'ok', 'B joins after unblock: ' || v_r;
END $$;

ROLLBACK;
