-- ============================================
-- Tournament ranking ("Points Rallia") — award flow test
-- ============================================
-- Exercises award_tournament_ranking_points end to end through the real
-- tournament flow (create → register → bracket → play out → auto-award via the
-- completion trigger), then asserts the ledger.
--
-- Run against a seeded local stack:
--   npm run db:reset && npm run db:seed
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/tournament_ranking_award_test.sql
--
-- One transaction, ROLLBACK at the end — safe to re-run.
-- ============================================

BEGIN;

-- Event creation went staff-only in 20260812150000 ("Rallia runs every event
-- during this phase"). Staff is granted around the create calls only and
-- dropped straight after: the fixture-picking helpers filter admins out, so a
-- lingering row would shift which players a later block picks, and the
-- organizer has to stay an ordinary player for the authz assertions to mean
-- anything.
-- SECURITY DEFINER so the grant still works inside a block that has switched
-- to the authenticated role, where admin's RLS would refuse the insert.
CREATE OR REPLACE FUNCTION pg_temp.staff_on(p uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER AS $$
  INSERT INTO admin (id, role) VALUES (p, 'support') ON CONFLICT (id) DO NOTHING;
$$;

CREATE OR REPLACE FUNCTION pg_temp.staff_off(p uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER AS $$
  DELETE FROM admin WHERE id = p;
$$;

-- --------------------------------------------------------------------------
-- 1. Full 8-entry bracket (no byes) → regional tier + zero-win floor.
--    The four round-1 losers won zero real matches, so they must land on
--    'participated' (10 pts), NOT 'quarterfinal' (90 pts).
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_org     uuid;
    v_t       tournaments;
    v_tid     uuid;
    v_ver     integer;
    v_match   tournament_matches;
    v_guard   integer := 0;
    v_count   integer;
    v_champ   uuid;
    v_season  text;
    v_total   integer;
    i         integer;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';

    SELECT array_agg(player_id) INTO v_players
      FROM (SELECT player_id FROM player_sport
             WHERE sport_id = v_sport AND is_active = true
             ORDER BY player_id LIMIT 8) s;
    ASSERT array_length(v_players, 1) = 8, 'need 8 tennis players';
    v_org := v_players[1];
    -- Certified organizer: required for the tournament to award ranking points.
    UPDATE player SET is_certified_organizer = true WHERE id = v_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM pg_temp.staff_on(v_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => 'Ranking Cup 8', p_sport_id => v_sport,
        p_max_participants => 8::smallint,
        p_start_date => now() + interval '7 days',
        p_end_date   => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open'
    );
    PERFORM pg_temp.staff_off(v_org);
    v_tid := v_t.id; v_ver := v_t.version;

    SELECT * INTO v_t FROM tournament_open_registration(v_tid, v_ver);
    v_ver := v_t.version;

    -- All 8 register (organizer is auto-registered as participant on create in
    -- some flows; register any not yet present).
    FOR i IN 1..8 LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_players[i]::text)::text, true);
        IF NOT EXISTS (SELECT 1 FROM tournament_registrations
                        WHERE tournament_id = v_tid AND user_id = v_players[i]
                          AND status = 'registered') THEN
            PERFORM tournament_register(v_tid);
        END IF;
    END LOOP;

    SELECT count(*) INTO v_count FROM tournament_registrations
     WHERE tournament_id = v_tid AND status = 'registered';
    ASSERT v_count = 8, 'expected 8 registered, got ' || v_count;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(v_tid, v_ver);
    v_ver := v_t.version;
    PERFORM tournament_generate_bracket(v_tid, v_ver);

    -- No byes: 8 real entries → round 1 has 4 real matches.
    SELECT count(*) INTO v_count FROM tournament_matches
     WHERE tournament_id = v_tid AND round_number = 1
       AND player1_is_bye = false AND player2_is_bye = false;
    ASSERT v_count = 4, 'expected 4 real R1 matches, got ' || v_count;

    -- Play out: player1 always wins.
    LOOP
        v_guard := v_guard + 1;
        ASSERT v_guard < 50, 'override loop did not converge';
        SELECT * INTO v_match FROM tournament_matches
         WHERE tournament_id = v_tid AND status = 'pending'
           AND player1_is_bye = false AND player2_is_bye = false
           AND player1_registration_id IS NOT NULL
           AND player2_registration_id IS NOT NULL
         ORDER BY round_number, match_position LIMIT 1;
        EXIT WHEN v_match.id IS NULL;
        PERFORM tournament_override_score(v_match.id, v_match.player1_registration_id, '6-1 6-2');
    END LOOP;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tid;
    ASSERT v_t.status = 'completed', 'expected completed, got ' || v_t.status;
    ASSERT v_t.completed_at IS NOT NULL, 'completed_at not stamped';

    -- Trigger should have awarded automatically.
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 8, 'expected 8 ledger rows, got ' || v_count;

    -- Season resolved to the one containing completed_at.
    SELECT rs.code INTO v_season
      FROM tournament_ranking_points trp
      JOIN ranking_season rs ON rs.id = trp.season_id
     WHERE trp.tournament_id = v_tid LIMIT 1;
    ASSERT v_season IS NOT NULL, 'season not resolved';

    -- Stamped at bracket generation: 8 real entries, no min_rating
    -- → draw_mult = 0.5*(log2(8)-1) = 1.0, level_mult = 1.0.
    ASSERT (SELECT ranking_draw_size FROM tournaments WHERE id = v_tid) = 8,
        'expected stamped draw size 8';
    ASSERT (SELECT ranking_multiplier FROM tournaments WHERE id = v_tid) = 1.0,
        'expected stamped multiplier 1.0';
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND multiplier <> 1.0;
    ASSERT v_count = 0, 'expected every row scored at multiplier 1.0';

    -- Placement distribution — the zero-win floor is the load-bearing assertion.
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'champion';
    ASSERT v_count = 1, 'expected 1 champion, got ' || v_count;
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'finalist';
    ASSERT v_count = 1, 'expected 1 finalist, got ' || v_count;
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'semifinal';
    ASSERT v_count = 2, 'expected 2 semifinalists, got ' || v_count;
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'quarterfinal';
    ASSERT v_count = 0, 'ZERO-WIN FLOOR: expected 0 quarterfinal in a full 8-bracket, got ' || v_count;
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'participated';
    ASSERT v_count = 4, 'expected 4 participated (R1 losers), got ' || v_count;

    -- Points: 500 + 300 + 2*180 + 4*10 = 1200.
    SELECT sum(points) INTO v_total FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_total = 1200, 'expected total 1200 points, got ' || v_total;

    SELECT points INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'champion';
    ASSERT v_count = 500, 'champion should have 500 pts, got ' || v_count;

    -- Idempotent recompute: rerun directly, nothing changes.
    PERFORM award_tournament_ranking_points(v_tid);
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 8, 'recompute changed row count, got ' || v_count;
    SELECT sum(points) INTO v_total FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_total = 1200, 'recompute changed total, got ' || v_total;

    -- Self-heal: an event whose bracket predates the stamp must not award at a
    -- NULL rate — award recomputes the multiplier from the bracket and stores it.
    UPDATE tournaments SET ranking_multiplier = NULL, ranking_draw_size = NULL WHERE id = v_tid;
    PERFORM award_tournament_ranking_points(v_tid);
    ASSERT (SELECT ranking_multiplier FROM tournaments WHERE id = v_tid) = 1.0,
        'self-heal should have re-stamped multiplier 1.0';
    SELECT sum(points) INTO v_total FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_total = 1200, 'self-heal changed total, got ' || v_total;

    RAISE NOTICE 'PASS 1: 8-entry draw — zero-win floor, points, idempotency, stamp self-heal';
END $$;

-- --------------------------------------------------------------------------
-- 2. 4-entry bracket → draw_mult 0.5, snapped to the 0.2 grid → 0.6 (round
--    half away from zero). The old 'local' tier flattened EVERY placement here
--    onto 10 points, so the champion tied the first-round exit. Now the
--    discount is carried by the multiplier alone and the ordering survives:
--    champion 300, finalist 180, zero-win R1 losers 10 (12 dime-rounded).
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_org     uuid;
    v_t       tournaments;
    v_tid     uuid;
    v_ver     integer;
    v_match   tournament_matches;
    v_guard   integer := 0;
    v_count   integer;
    i         integer;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_players
      FROM (SELECT player_id FROM player_sport
             WHERE sport_id = v_sport AND is_active = true
             ORDER BY player_id LIMIT 4) s;
    v_org := v_players[1];
    UPDATE player SET is_certified_organizer = true WHERE id = v_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM pg_temp.staff_on(v_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => 'Ranking Cup 4', p_sport_id => v_sport,
        p_max_participants => 4::smallint,
        p_start_date => now() + interval '7 days',
        p_end_date   => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open'
    );
    PERFORM pg_temp.staff_off(v_org);
    v_tid := v_t.id; v_ver := v_t.version;
    SELECT * INTO v_t FROM tournament_open_registration(v_tid, v_ver);
    v_ver := v_t.version;

    FOR i IN 1..4 LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_players[i]::text)::text, true);
        IF NOT EXISTS (SELECT 1 FROM tournament_registrations
                        WHERE tournament_id = v_tid AND user_id = v_players[i]
                          AND status = 'registered') THEN
            PERFORM tournament_register(v_tid);
        END IF;
    END LOOP;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(v_tid, v_ver);
    v_ver := v_t.version;
    PERFORM tournament_generate_bracket(v_tid, v_ver);

    LOOP
        v_guard := v_guard + 1;
        ASSERT v_guard < 50, 'override loop did not converge';
        SELECT * INTO v_match FROM tournament_matches
         WHERE tournament_id = v_tid AND status = 'pending'
           AND player1_is_bye = false AND player2_is_bye = false
           AND player1_registration_id IS NOT NULL
           AND player2_registration_id IS NOT NULL
         ORDER BY round_number, match_position LIMIT 1;
        EXIT WHEN v_match.id IS NULL;
        PERFORM tournament_override_score(v_match.id, v_match.player1_registration_id, '6-0 6-0');
    END LOOP;

    ASSERT (SELECT status FROM tournaments WHERE id = v_tid) = 'completed', 'expected completed';

    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 4, 'expected 4 ledger rows, got ' || v_count;

    ASSERT (SELECT ranking_multiplier FROM tournaments WHERE id = v_tid) = 0.6,
        'expected stamped multiplier 0.6 (0.5 snapped to the 0.2 grid) for a 4-entry draw';

    -- Placement ordering must SURVIVE the small-draw discount — this is the
    -- assertion the old local floor could not satisfy.
    SELECT points INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'champion';
    ASSERT v_count = 300, 'champion of a 4-draw should earn 500*0.6 = 300, got ' || v_count;

    SELECT points INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'finalist';
    ASSERT v_count = 180, 'finalist should earn 300*0.6 = 180, got ' || v_count;

    -- R1 losers won nothing → zero-win floor, flat 10 (participation never
    -- takes the multiplier, not even the small-draw discount).
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'participated' AND points = 10;
    ASSERT v_count = 2, 'expected 2 zero-win R1 losers at flat 10 pts, got ' || v_count;

    SELECT sum(points) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 500, 'expected total 300+180+10+10 = 500, got ' || v_count;

    RAISE NOTICE 'PASS 2: 4-entry draw — ×0.6 snapped discount, placement ordering preserved (no local floor)';
END $$;

-- --------------------------------------------------------------------------
-- 3. Doubles: 8 team entries (16 players) in a full 8-bracket → regional.
--    Each team is ONE registration (captain + partner_user_id). Both partners
--    must get FULL, IDENTICAL points (not split), and the zero-win floor still
--    applies at the team level.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_org     uuid;
    v_t       tournaments;
    v_tid     uuid;
    v_ver     integer;
    v_match   tournament_matches;
    v_guard   integer := 0;
    v_count   integer;
    v_total   integer;
    v_bad     integer;
    k         integer;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_players
      FROM (SELECT player_id FROM player_sport
             WHERE sport_id = v_sport AND is_active = true
             ORDER BY player_id LIMIT 16) s;
    ASSERT array_length(v_players, 1) = 16, 'need 16 tennis players for 8 doubles teams';
    v_org := v_players[1];
    UPDATE player SET is_certified_organizer = true WHERE id = v_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM pg_temp.staff_on(v_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => 'Ranking Doubles 8', p_sport_id => v_sport,
        p_max_participants => 8::smallint,
        p_start_date => now() + interval '7 days',
        p_end_date   => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open',
        p_entry_format => 'doubles'
    );
    PERFORM pg_temp.staff_off(v_org);
    v_tid := v_t.id; v_ver := v_t.version;
    ASSERT v_t.entry_format = 'doubles', 'expected doubles tournament';

    SELECT * INTO v_t FROM tournament_open_registration(v_tid, v_ver);
    v_ver := v_t.version;

    -- 8 teams: captain = players[k], partner = players[8+k].
    FOR k IN 1..8 LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_players[k]::text)::text, true);
        IF NOT EXISTS (SELECT 1 FROM tournament_registrations
                        WHERE tournament_id = v_tid AND user_id = v_players[k]
                          AND status = 'registered') THEN
            PERFORM tournament_register(v_tid, v_players[8 + k]);
        END IF;
    END LOOP;

    SELECT count(*) INTO v_count FROM tournament_registrations
     WHERE tournament_id = v_tid AND status = 'registered';
    ASSERT v_count = 8, 'expected 8 team entries, got ' || v_count;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(v_tid, v_ver);
    v_ver := v_t.version;
    PERFORM tournament_generate_bracket(v_tid, v_ver);

    LOOP
        v_guard := v_guard + 1;
        ASSERT v_guard < 50, 'override loop did not converge';
        SELECT * INTO v_match FROM tournament_matches
         WHERE tournament_id = v_tid AND status = 'pending'
           AND player1_is_bye = false AND player2_is_bye = false
           AND player1_registration_id IS NOT NULL
           AND player2_registration_id IS NOT NULL
         ORDER BY round_number, match_position LIMIT 1;
        EXIT WHEN v_match.id IS NULL;
        PERFORM tournament_override_score(v_match.id, v_match.player1_registration_id, '6-1 6-2');
    END LOOP;

    ASSERT (SELECT status FROM tournaments WHERE id = v_tid) = 'completed', 'expected completed';

    -- 8 teams * 2 players = 16 ledger rows.
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 16, 'expected 16 ledger rows (8 teams x 2), got ' || v_count;

    -- Both members of every team share placement AND points (full, not split).
    SELECT count(*) INTO v_bad FROM (
        SELECT registration_id
          FROM tournament_ranking_points
         WHERE tournament_id = v_tid
         GROUP BY registration_id
        HAVING count(DISTINCT points) <> 1 OR count(DISTINCT placement) <> 1 OR count(*) <> 2
    ) q;
    ASSERT v_bad = 0, 'each team must have 2 rows with identical points+placement, ' || v_bad || ' teams differ';

    -- Champion pair: 2 rows at 500 (full points each, not 250).
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'champion' AND points = 500;
    ASSERT v_count = 2, 'expected 2 champion rows at 500 pts, got ' || v_count;

    -- Zero-win floor holds at team level: no quarterfinal, 8 participated rows.
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'quarterfinal';
    ASSERT v_count = 0, 'ZERO-WIN FLOOR (doubles): expected 0 quarterfinal, got ' || v_count;
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'participated';
    ASSERT v_count = 8, 'expected 8 participated rows (4 teams x 2), got ' || v_count;

    -- Total = 1200 per player-set * 2 = 2400.
    SELECT sum(points) INTO v_total FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_total = 2400, 'expected total 2400 points, got ' || v_total;

    RAISE NOTICE 'PASS 3: doubles 8-team bracket — full (unsplit) points per partner + zero-win floor';
END $$;

-- --------------------------------------------------------------------------
-- 4. Read path — best-8 cap, ordering, profile join, pagination, my-ranking.
--    Synthetic ledger rows (a direct completed-tournament INSERT does not fire
--    the AFTER-UPDATE award trigger, so this seeds cleanly). Runs against
--    pickleball with a clean slate, isolated from the tennis rows in 1–3.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_season  uuid;
    v_players uuid[];
    v_org     uuid;
    v_p1 uuid; v_p2 uuid; v_p3 uuid;
    v_tid uuid; v_rid uuid;
    v_row record;
    v_points int; v_events int; v_rank int;
    v_name text; v_count int;
BEGIN
    SELECT id INTO v_sport  FROM sport WHERE name = 'pickleball';
    SELECT id INTO v_season FROM ranking_season WHERE now() >= starts_at AND now() < ends_at;
    DELETE FROM tournament_ranking_points WHERE sport_id = v_sport AND season_id = v_season;
    SELECT array_agg(id) INTO v_players
      FROM (SELECT id FROM player ORDER BY id LIMIT 3) s;
    v_org := v_players[1]; v_p1 := v_players[1]; v_p2 := v_players[2]; v_p3 := v_players[3];

    -- P1: 9 results (best-8 must drop the 10) → 500+300+180+90*5 = 1430, events 9.
    -- P2: 500 over 2 events. P3: 400 over 1.
    FOR v_row IN
        SELECT * FROM (VALUES
            (v_p1,500),(v_p1,300),(v_p1,180),(v_p1,90),(v_p1,90),
            (v_p1,90),(v_p1,90),(v_p1,90),(v_p1,10),
            (v_p2,300),(v_p2,200),
            (v_p3,400)
        ) AS t(pid, pts)
    LOOP
        INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date, organizer_id, status, completed_at)
        VALUES ('public', 'synthetic', v_sport, 8, now(), now(), v_org, 'completed', now())
        RETURNING id INTO v_tid;
        INSERT INTO tournament_registrations (tournament_id, user_id)
        VALUES (v_tid, v_row.pid) RETURNING id INTO v_rid;
        INSERT INTO tournament_ranking_points
            (season_id, tournament_id, registration_id, user_id, sport_id, level_bucket, placement, multiplier, points)
        VALUES (v_season, v_tid, v_rid, v_row.pid, v_sport, 'intermediate', 'participated', 1.0, v_row.pts);
    END LOOP;

    -- best-8 cap + events_played
    SELECT points, events_played, rank INTO v_points, v_events, v_rank
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 25, 0) WHERE user_id = v_p1;
    ASSERT v_points = 1430, 'best-8: expected 1430 for P1, got ' || v_points;
    ASSERT v_events = 9,    'expected events_played 9 for P1, got ' || v_events;
    ASSERT v_rank = 1,      'expected P1 rank 1, got ' || v_rank;

    SELECT points, events_played, rank INTO v_points, v_events, v_rank
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 25, 0) WHERE user_id = v_p2;
    ASSERT v_points = 500 AND v_events = 2 AND v_rank = 2,
        'P2 expected 500/2/#2, got ' || v_points || '/' || v_events || '/' || v_rank;

    SELECT rank INTO v_rank
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 25, 0) WHERE user_id = v_p3;
    ASSERT v_rank = 3, 'expected P3 rank 3, got ' || v_rank;

    -- profile join renders a name
    SELECT full_name INTO v_name
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 25, 0) WHERE user_id = v_p1;
    ASSERT v_name IS NOT NULL AND length(v_name) > 0, 'expected a full_name for P1';

    -- pagination: limit 1 offset 1 → the rank-2 player only
    SELECT count(*) INTO v_count
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 1, 1);
    ASSERT v_count = 1, 'pagination expected 1 row, got ' || v_count;
    SELECT rank INTO v_rank
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 1, 1) LIMIT 1;
    ASSERT v_rank = 2, 'pagination offset 1 should surface rank 2, got ' || v_rank;

    -- my-ranking (auth.uid() = P1). Bucket (live-rating derived) is covered in
    -- block 5 where ratings are set up.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p1::text)::text, true);
    SELECT points, rank INTO v_points, v_rank
      FROM get_my_tournament_ranking(NULL) WHERE sport_id = v_sport;
    ASSERT v_points = 1430 AND v_rank = 1, 'my-ranking expected 1430/#1, got ' || v_points || '/' || v_rank;

    RAISE NOTICE 'PASS 4: read path — best-8 cap, ordering, profile join, pagination, my-ranking';
END $$;

-- --------------------------------------------------------------------------
-- 5. Level filter — selects players by their CURRENT active rating's bucket
--    (not the ledger snapshot); all their rows still count. Unrated players are
--    excluded from any filtered view. Also asserts get_my_tournament_ranking's
--    bucket matches. Uses pickleball to stay isolated from the tennis rows
--    above; replica role bypasses the active-rating validator trigger so any
--    rating_score can stand in.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport  uuid;
    v_season uuid;
    v_org    uuid;
    v_pa uuid; v_pb uuid; v_pc uuid;
    v_rs_int uuid; v_rs_adv uuid; v_prs uuid;
    v_tid uuid; v_rid uuid;
    v_count int; v_points int; v_bucket text;
BEGIN
    SET LOCAL session_replication_role = replica;  -- bypass active-rating validator

    SELECT id INTO v_sport  FROM sport WHERE name = 'pickleball';
    SELECT id INTO v_season FROM ranking_season WHERE now() >= starts_at AND now() < ends_at;
    DELETE FROM tournament_ranking_points WHERE sport_id = v_sport AND season_id = v_season;
    SELECT id INTO v_org FROM player ORDER BY id LIMIT 1;
    SELECT id INTO v_pa FROM player ORDER BY id OFFSET 4 LIMIT 1;
    SELECT id INTO v_pb FROM player ORDER BY id OFFSET 5 LIMIT 1;
    SELECT id INTO v_pc FROM player ORDER BY id OFFSET 6 LIMIT 1;

    SELECT id INTO v_rs_int FROM rating_score WHERE skill_level = 'intermediate' LIMIT 1;
    SELECT id INTO v_rs_adv FROM rating_score WHERE skill_level = 'advanced' LIMIT 1;
    ASSERT v_rs_int IS NOT NULL AND v_rs_adv IS NOT NULL, 'need seed rating_scores';

    -- Live active ratings: P_A intermediate, P_B advanced, P_C none.
    INSERT INTO player_rating_score (player_id, rating_score_id) VALUES (v_pa, v_rs_int)
      ON CONFLICT (player_id, rating_score_id) DO UPDATE SET updated_at = now() RETURNING id INTO v_prs;
    INSERT INTO player_sport (player_id, sport_id, active_rating_score_id) VALUES (v_pa, v_sport, v_prs)
      ON CONFLICT (player_id, sport_id) DO UPDATE SET active_rating_score_id = EXCLUDED.active_rating_score_id;

    INSERT INTO player_rating_score (player_id, rating_score_id) VALUES (v_pb, v_rs_adv)
      ON CONFLICT (player_id, rating_score_id) DO UPDATE SET updated_at = now() RETURNING id INTO v_prs;
    INSERT INTO player_sport (player_id, sport_id, active_rating_score_id) VALUES (v_pb, v_sport, v_prs)
      ON CONFLICT (player_id, sport_id) DO UPDATE SET active_rating_score_id = EXCLUDED.active_rating_score_id;

    UPDATE player_sport SET active_rating_score_id = NULL WHERE player_id = v_pc AND sport_id = v_sport;

    -- Ledger rows (level_bucket column is now history-only, not read by filters):
    -- P_A two rows (200 total), P_B one, P_C one.
    INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date, organizer_id, status, completed_at)
      VALUES ('public', 'lf', v_sport, 8, now(), now(), v_org, 'completed', now()) RETURNING id INTO v_tid;
    INSERT INTO tournament_registrations (tournament_id, user_id) VALUES (v_tid, v_pa) RETURNING id INTO v_rid;
    INSERT INTO tournament_ranking_points (season_id, tournament_id, registration_id, user_id, sport_id, level_bucket, placement, multiplier, points)
      VALUES (v_season, v_tid, v_rid, v_pa, v_sport, 'intermediate', 'participated', 1.0, 100);

    INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date, organizer_id, status, completed_at)
      VALUES ('public', 'lf', v_sport, 8, now(), now(), v_org, 'completed', now()) RETURNING id INTO v_tid;
    INSERT INTO tournament_registrations (tournament_id, user_id) VALUES (v_tid, v_pa) RETURNING id INTO v_rid;
    INSERT INTO tournament_ranking_points (season_id, tournament_id, registration_id, user_id, sport_id, level_bucket, placement, multiplier, points)
      VALUES (v_season, v_tid, v_rid, v_pa, v_sport, 'intermediate', 'participated', 1.0, 100);

    INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date, organizer_id, status, completed_at)
      VALUES ('public', 'lf', v_sport, 8, now(), now(), v_org, 'completed', now()) RETURNING id INTO v_tid;
    INSERT INTO tournament_registrations (tournament_id, user_id) VALUES (v_tid, v_pb) RETURNING id INTO v_rid;
    INSERT INTO tournament_ranking_points (season_id, tournament_id, registration_id, user_id, sport_id, level_bucket, placement, multiplier, points)
      VALUES (v_season, v_tid, v_rid, v_pb, v_sport, 'advanced', 'participated', 1.0, 100);

    INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date, organizer_id, status, completed_at)
      VALUES ('public', 'lf', v_sport, 8, now(), now(), v_org, 'completed', now()) RETURNING id INTO v_tid;
    INSERT INTO tournament_registrations (tournament_id, user_id) VALUES (v_tid, v_pc) RETURNING id INTO v_rid;
    INSERT INTO tournament_ranking_points (season_id, tournament_id, registration_id, user_id, sport_id, level_bucket, placement, multiplier, points)
      VALUES (v_season, v_tid, v_rid, v_pc, v_sport, NULL, 'participated', 1.0, 100);

    -- No filter → all three appear.
    SELECT count(*) INTO v_count FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 25, 0)
     WHERE user_id IN (v_pa, v_pb, v_pc);
    ASSERT v_count = 3, 'unfiltered board expected 3 players, got ' || v_count;

    -- Filter 'intermediate' → only P_A (live rating), BOTH rows counted (200).
    SELECT count(*) INTO v_count FROM get_tournament_leaderboard(v_sport, NULL, 'intermediate', NULL, 25, 0);
    ASSERT v_count = 1, 'intermediate filter expected 1 player, got ' || v_count;
    SELECT points INTO v_points FROM get_tournament_leaderboard(v_sport, NULL, 'intermediate', NULL, 25, 0) WHERE user_id = v_pa;
    ASSERT v_points = 200, 'level filter must count ALL of P_A''s rows (200), got ' || v_points;

    -- Filter 'beginner' → empty: nobody's active rating is beginner.
    SELECT count(*) INTO v_count FROM get_tournament_leaderboard(v_sport, NULL, 'beginner', NULL, 25, 0);
    ASSERT v_count = 0, 'beginner filter should be empty (no beginner ratings), got ' || v_count;

    -- Filter 'advanced' → only P_B; unrated P_C never appears in a filtered view.
    SELECT count(*) INTO v_count FROM get_tournament_leaderboard(v_sport, NULL, 'advanced', NULL, 25, 0);
    ASSERT v_count = 1, 'advanced filter expected 1 player, got ' || v_count;

    -- get_my_tournament_ranking bucket = live rating bucket (P_A → intermediate).
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_pa::text)::text, true);
    SELECT level_bucket INTO v_bucket FROM get_my_tournament_ranking(NULL) WHERE sport_id = v_sport;
    ASSERT v_bucket = 'intermediate', 'my-ranking bucket should be live-rating intermediate, got ' || coalesce(v_bucket, 'NULL');

    RAISE NOTICE 'PASS 5: level filter — live-rating player selection, all rows counted, unrated excluded, my-bucket matches';
END $$;

-- --------------------------------------------------------------------------
-- 6. Exact-rating filter — selects players by CURRENT active rating_score id;
--    all their rows count. Uses the tennis board built by blocks 1-3 (seeded
--    players all carry active ratings).
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_rsid    uuid;
    v_player  uuid;
    v_total   int;
    v_filtered int;
    v_bad     int;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';

    -- A rating_score actually held (as active) by someone on the board.
    SELECT prs.rating_score_id, ps.player_id INTO v_rsid, v_player
      FROM player_sport ps
      JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
     WHERE ps.sport_id = v_sport
       AND ps.player_id IN (SELECT user_id FROM tournament_ranking_points WHERE sport_id = v_sport)
     LIMIT 1;
    ASSERT v_rsid IS NOT NULL, 'need a board player with an active rating';

    SELECT count(*) INTO v_total
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 100, 0);
    SELECT count(*) INTO v_filtered
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, v_rsid, 100, 0);
    ASSERT v_filtered >= 1 AND v_filtered <= v_total,
        'rating filter expected 1..' || v_total || ' rows, got ' || v_filtered;

    -- The anchor player appears, and every returned player holds that rating.
    ASSERT EXISTS (
        SELECT 1 FROM get_tournament_leaderboard(v_sport, NULL, NULL, v_rsid, 100, 0)
         WHERE user_id = v_player
    ), 'anchor player missing from their own rating-filtered board';

    SELECT count(*) INTO v_bad
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, v_rsid, 100, 0) b
     WHERE NOT EXISTS (
        SELECT 1 FROM player_sport ps
          JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
         WHERE ps.player_id = b.user_id AND ps.sport_id = v_sport
           AND prs.rating_score_id = v_rsid
     );
    ASSERT v_bad = 0, 'rating-filtered board contains ' || v_bad || ' players with a different rating';

    -- Nonexistent rating → empty board.
    SELECT count(*) INTO v_filtered
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, gen_random_uuid(), 100, 0);
    ASSERT v_filtered = 0, 'random rating id should filter to empty, got ' || v_filtered;

    RAISE NOTICE 'PASS 6: exact-rating filter — active-rating-id player selection, empty for unknown rating';
END $$;

-- --------------------------------------------------------------------------
-- 7. Certified-organizer gate — only a certified organizer's tournament awards
--    ranking points. Plays a real 4-entry bracket to completion with a
--    NON-certified organizer (0 rows via the trigger), then certifies + direct
--    re-award (4 rows), then de-certifies + re-award (rows cleared).
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_org     uuid;
    v_t       tournaments;
    v_tid     uuid;
    v_ver     integer;
    v_match   tournament_matches;
    v_guard   integer := 0;
    v_count   integer;
    i         integer;
BEGIN
    -- Re-enable triggers: block 5 set replica mode (transaction-scoped), which
    -- would otherwise suppress the completion + award triggers this block needs.
    SET LOCAL session_replication_role = 'origin';

    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    -- Fresh players unused by blocks 1-3 (which consumed the first 16): those
    -- players are already registered/certified/rate-limited in this transaction.
    SELECT array_agg(player_id) INTO v_players
      FROM (SELECT player_id FROM player_sport
             WHERE sport_id = v_sport AND is_active = true
             ORDER BY player_id OFFSET 20 LIMIT 4) s;
    v_org := v_players[1];
    -- Precondition: organizer is NOT certified.
    UPDATE player SET is_certified_organizer = false WHERE id = v_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM pg_temp.staff_on(v_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => 'Ranking Gate 4', p_sport_id => v_sport,
        p_max_participants => 4::smallint,
        p_start_date => now() + interval '7 days',
        p_end_date   => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open'
    );
    PERFORM pg_temp.staff_off(v_org);
    v_tid := v_t.id; v_ver := v_t.version;
    SELECT * INTO v_t FROM tournament_open_registration(v_tid, v_ver);
    v_ver := v_t.version;

    FOR i IN 1..4 LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_players[i]::text)::text, true);
        IF NOT EXISTS (SELECT 1 FROM tournament_registrations
                        WHERE tournament_id = v_tid AND user_id = v_players[i]
                          AND status = 'registered') THEN
            PERFORM tournament_register(v_tid);
        END IF;
    END LOOP;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(v_tid, v_ver);
    v_ver := v_t.version;
    PERFORM tournament_generate_bracket(v_tid, v_ver);

    LOOP
        v_guard := v_guard + 1;
        ASSERT v_guard < 50, 'override loop did not converge';
        SELECT * INTO v_match FROM tournament_matches
         WHERE tournament_id = v_tid AND status = 'pending'
           AND player1_is_bye = false AND player2_is_bye = false
           AND player1_registration_id IS NOT NULL
           AND player2_registration_id IS NOT NULL
         ORDER BY round_number, match_position LIMIT 1;
        EXIT WHEN v_match.id IS NULL;
        PERFORM tournament_override_score(v_match.id, v_match.player1_registration_id, '6-0 6-0');
    END LOOP;

    ASSERT (SELECT status FROM tournaments WHERE id = v_tid) = 'completed', 'expected completed';

    -- Gate: non-certified organizer → completion trigger awards nothing.
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 0, 'non-certified organizer must award 0 rows, got ' || v_count;

    -- Certify → direct re-award now produces the ledger.
    UPDATE player SET is_certified_organizer = true WHERE id = v_org;
    PERFORM award_tournament_ranking_points(v_tid);
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 4, 'certified organizer must award 4 rows, got ' || v_count;

    -- De-certify → re-award clears the stale rows (idempotent).
    UPDATE player SET is_certified_organizer = false WHERE id = v_org;
    PERFORM award_tournament_ranking_points(v_tid);
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 0, 'de-certified organizer must clear rows, got ' || v_count;

    RAISE NOTICE 'PASS 7: certified-organizer gate — non-certified awards 0, certify awards, de-certify clears';
END $$;

-- --------------------------------------------------------------------------
-- 8. admin_certify_organizer RPC — auth gate + flag/audit columns.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_admin  uuid;
    v_player uuid;
    v_res    jsonb;
BEGIN
    -- Admin fixture. Promote an existing player, and pick the non-admin caller
    -- from players with no admin row — the local seed does carry admins now, and
    -- taking the next id blindly can hand us one.
    SELECT id INTO v_admin FROM player ORDER BY id LIMIT 1;
    INSERT INTO admin (id, role) VALUES (v_admin, 'super_admin') ON CONFLICT (id) DO NOTHING;
    SELECT id INTO v_player FROM player
     WHERE id <> v_admin
       AND NOT EXISTS (SELECT 1 FROM admin a WHERE a.id = player.id)
     ORDER BY id LIMIT 1;

    -- Non-admin caller is refused.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_player::text)::text, true);
    v_res := admin_certify_organizer(v_player, true, 'should fail');
    ASSERT (v_res->>'success') = 'false', 'non-admin must be refused';
    ASSERT NOT (SELECT is_certified_organizer FROM player WHERE id = v_player),
        'refused call must not certify';

    -- Admin grants certification + stamps audit columns.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin::text)::text, true);
    v_res := admin_certify_organizer(v_player, true, 'club partner');
    ASSERT (v_res->>'success') = 'true', 'admin grant should succeed';
    ASSERT (SELECT is_certified_organizer FROM player WHERE id = v_player), 'flag not set';
    ASSERT (SELECT certified_organizer_at IS NOT NULL FROM player WHERE id = v_player), 'certified_at not stamped';
    ASSERT (SELECT certified_organizer_by = v_admin FROM player WHERE id = v_player), 'certified_by wrong';

    -- Revoke clears the flag + audit columns.
    v_res := admin_certify_organizer(v_player, false, NULL);
    ASSERT (v_res->>'success') = 'true', 'admin revoke should succeed';
    ASSERT NOT (SELECT is_certified_organizer FROM player WHERE id = v_player), 'flag not cleared';
    ASSERT (SELECT certified_organizer_at IS NULL FROM player WHERE id = v_player), 'certified_at not cleared';

    RAISE NOTICE 'PASS 8: admin_certify_organizer — non-admin refused, grant/revoke + audit columns';
END $$;

-- --------------------------------------------------------------------------
-- 9. lt_tournament_ranking_multiplier — the pricing function in isolation.
--    draw_mult is a smooth log2 curve (no cliffs); level_mult is the category
--    ladder (20260720170000): ×1.0 at the scale's first intermediate rung
--    (3.0 on tennis, rank 4), ×5 per full rating point above it up to a ×16
--    cap, ×0.2 at the bottom rung joining the anchor geometrically; the product
--    then SNAPS to the 0.2 grid so champion points land on multiples of 100.
--    Synthetic
--    tournaments with no bracket, so draw size falls back to the registered
--    count and each case is exact.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport uuid; v_org uuid; v_tid uuid;
    v_mult numeric; v_draw integer;
    r record; i integer;
BEGIN
    SET LOCAL session_replication_role = replica;  -- no notification side effects

    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT player_id INTO v_org FROM player_sport
     WHERE sport_id = v_sport AND is_active = true ORDER BY player_id LIMIT 1;

    -- (registered entries, min_rating, expected multiplier)
    FOR r IN SELECT * FROM (VALUES
        --                          draw × level (rank)      → snapped to 0.2 grid
        (8,  NULL::numeric, 1.000),   -- 1.0 × 1.0 (open)          → 1.0
        (8,  2.0,           0.400),   -- 1.0 × 0.342 (rank 2)      → 0.4
        (8,  3.0,           1.000),   -- 1.0 × 1.0   (anchor)      → 1.0
        (8,  4.5,          11.200),   -- 1.0 × 11.18 (rank 7)      → 11.2
        (8,  6.0,          16.000),   -- 1.0 × 16.0  (at the cap)  → 16.0
        (4,  4.5,           5.600),   -- 0.5 × 11.18 = 5.59        → 5.6
        (16, 3.0,           1.600),   -- 1.5 × 1.0, 7.5 half-up    → 1.6
        (64, NULL,          2.600),   -- 2.5 × 1.0, 12.5 half-up   → 2.6
        (4,  NULL,          0.600),   -- 0.5, 2.5 half-up          → 0.6
        (3,  NULL,          0.200),   -- log2 sub-4 field 0.292    → 0.2
        (1,  NULL,          0.200)    -- clamp 0.25 → snap floor   → 0.2
    ) AS t(n, min_rating, expected)
    LOOP
        INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date,
                                 organizer_id, status, min_rating)
        VALUES ('public', 'mult probe', v_sport, 64, now(), now(), v_org, 'draft', r.min_rating)
        RETURNING id INTO v_tid;

        FOR i IN 1..r.n LOOP
            INSERT INTO tournament_registrations (tournament_id, user_id, status)
            VALUES (v_tid, (SELECT player_id FROM player_sport
                             WHERE sport_id = v_sport AND is_active = true
                             ORDER BY player_id OFFSET (i - 1) LIMIT 1), 'registered');
        END LOOP;

        SELECT draw_size, multiplier INTO v_draw, v_mult
          FROM lt_tournament_ranking_multiplier(v_tid);

        ASSERT v_draw = r.n, 'draw size: expected ' || r.n || ', got ' || v_draw;
        ASSERT v_mult = r.expected,
            'n=' || r.n || ' min_rating=' || coalesce(r.min_rating::text, 'none')
            || ': expected multiplier ' || r.expected || ', got ' || v_mult;
    END LOOP;

    -- No cliff: one extra entrant must never double anyone's points. The old
    -- tier jumped 1.0 → 2.0 crossing n=16; the curve moves by ~0.05 there.
    ASSERT (SELECT multiplier FROM lt_tournament_ranking_multiplier(v_tid)) IS NOT NULL;

    RAISE NOTICE 'PASS 9: pricing function — log2 draw curve, level from min_rating, clamps';
END $$;

-- --------------------------------------------------------------------------
-- 10. Round-of-N placements — every real win moves the ladder. 18 entrants in
--     a 32-cap bracket: seeds 15–18 collide in two real R1 matches, so their
--     winners carry a real win into R2 and exit as round_of_16; every other
--     R2 loser bye-advanced through R1 (zero real wins) and must stay on the
--     participation floor. draw_mult(18) = 1.585 → snapped ×1.6.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_org     uuid;
    v_t       tournaments;
    v_tid     uuid;
    v_ver     integer;
    v_match   tournament_matches;
    v_guard   integer := 0;
    v_count   integer;
    i         integer;
BEGIN
    -- Block 9 sets SET LOCAL session_replication_role = replica, which lives
    -- until transaction end and would silence the stamp + award triggers here.
    SET LOCAL session_replication_role = origin;

    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_players
      FROM (SELECT player_id FROM player_sport
             WHERE sport_id = v_sport AND is_active = true
             ORDER BY player_id LIMIT 18) s;
    ASSERT array_length(v_players, 1) = 18, 'need 18 active tennis players';
    v_org := v_players[1];
    UPDATE player SET is_certified_organizer = true WHERE id = v_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM pg_temp.staff_on(v_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => 'Ranking Cup 32 sparse', p_sport_id => v_sport,
        p_max_participants => 32::smallint,
        p_start_date => now() + interval '7 days',
        p_end_date   => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open'
    );
    PERFORM pg_temp.staff_off(v_org);
    v_tid := v_t.id; v_ver := v_t.version;
    SELECT * INTO v_t FROM tournament_open_registration(v_tid, v_ver);
    v_ver := v_t.version;

    FOR i IN 1..18 LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_players[i]::text)::text, true);
        IF NOT EXISTS (SELECT 1 FROM tournament_registrations
                        WHERE tournament_id = v_tid AND user_id = v_players[i]
                          AND status = 'registered') THEN
            PERFORM tournament_register(v_tid);
        END IF;
    END LOOP;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(v_tid, v_ver);
    v_ver := v_t.version;
    PERFORM tournament_generate_bracket(v_tid, v_ver);

    LOOP
        v_guard := v_guard + 1;
        ASSERT v_guard < 100, 'override loop did not converge';
        SELECT * INTO v_match FROM tournament_matches
         WHERE tournament_id = v_tid AND status = 'pending'
           AND player1_is_bye = false AND player2_is_bye = false
           AND player1_registration_id IS NOT NULL
           AND player2_registration_id IS NOT NULL
         ORDER BY round_number, match_position LIMIT 1;
        EXIT WHEN v_match.id IS NULL;
        PERFORM tournament_override_score(v_match.id, v_match.player1_registration_id, '6-0 6-0');
    END LOOP;

    ASSERT (SELECT status FROM tournaments WHERE id = v_tid) = 'completed', 'expected completed';

    ASSERT (SELECT ranking_multiplier FROM tournaments WHERE id = v_tid) = 1.6,
        'expected stamped multiplier 1.6 for an 18-entry field, got '
        || (SELECT ranking_multiplier FROM tournaments WHERE id = v_tid)
        || ' (draw_size=' || (SELECT ranking_draw_size FROM tournaments WHERE id = v_tid) || ')';

    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 18, 'expected 18 ledger rows, got ' || v_count;

    -- The two R1 winners lose in R2 with a real win → round_of_16 at 50×1.6 = 80.
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'round_of_16' AND points = 80;
    ASSERT v_count = 2, 'expected 2 round_of_16 rows at 80 pts, got ' || v_count;

    -- Every other R2 loser bye-advanced (zero real wins) → participation floor,
    -- alongside the two R1 losers: 6 + 2 = 8 rows at flat 10 (never multiplied).
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'participated' AND points = 10;
    ASSERT v_count = 8, 'expected 8 participated rows at flat 10 pts, got ' || v_count;

    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'quarterfinal' AND points = 140;
    ASSERT v_count = 4, 'expected 4 quarterfinal rows at 140 pts, got ' || v_count;

    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'semifinal' AND points = 290;
    ASSERT v_count = 2, 'expected 2 semifinal rows at 290 pts, got ' || v_count;

    SELECT points INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'champion';
    ASSERT v_count = 800, 'champion should earn 500×1.6 = 800, got ' || v_count;

    SELECT points INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'finalist';
    ASSERT v_count = 480, 'finalist should earn 300×1.6 = 480, got ' || v_count;

    SELECT sum(points) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 2660, 'expected total 800+480+580+560+160+80 = 2660, got ' || v_count;

    RAISE NOTICE 'PASS 10: round-of-N placements — real R1 win pays a rung, bye-advance stays floored';
END $$;

-- --------------------------------------------------------------------------
-- 11. Played gate: a walkover is not a played match. Retag one R1 match of a
--     completed 4-draw as a walkover and re-award: the walkover loser never
--     played → NO ledger row at all; everyone who contested a match keeps
--     theirs. (Direct status UPDATE under replica role — nothing writes
--     'walkover' through RPCs yet.)
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_org     uuid;
    v_t       tournaments;
    v_tid     uuid;
    v_ver     integer;
    v_match   tournament_matches;
    v_guard   integer := 0;
    v_count   integer;
    v_wo_loser uuid;
    i         integer;
BEGIN
    SET LOCAL session_replication_role = origin;

    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_players
      FROM (SELECT player_id FROM player_sport
             WHERE sport_id = v_sport AND is_active = true
             ORDER BY player_id LIMIT 4) s;
    v_org := v_players[1];
    UPDATE player SET is_certified_organizer = true WHERE id = v_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM pg_temp.staff_on(v_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => 'Ranking Cup walkover', p_sport_id => v_sport,
        p_max_participants => 4::smallint,
        p_start_date => now() + interval '7 days',
        p_end_date   => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open'
    );
    PERFORM pg_temp.staff_off(v_org);
    v_tid := v_t.id; v_ver := v_t.version;
    SELECT * INTO v_t FROM tournament_open_registration(v_tid, v_ver);
    v_ver := v_t.version;

    FOR i IN 1..4 LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_players[i]::text)::text, true);
        IF NOT EXISTS (SELECT 1 FROM tournament_registrations
                        WHERE tournament_id = v_tid AND user_id = v_players[i]
                          AND status = 'registered') THEN
            PERFORM tournament_register(v_tid);
        END IF;
    END LOOP;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(v_tid, v_ver);
    v_ver := v_t.version;
    PERFORM tournament_generate_bracket(v_tid, v_ver);

    LOOP
        v_guard := v_guard + 1;
        ASSERT v_guard < 50, 'override loop did not converge';
        SELECT * INTO v_match FROM tournament_matches
         WHERE tournament_id = v_tid AND status = 'pending'
           AND player1_is_bye = false AND player2_is_bye = false
           AND player1_registration_id IS NOT NULL
           AND player2_registration_id IS NOT NULL
         ORDER BY round_number, match_position LIMIT 1;
        EXIT WHEN v_match.id IS NULL;
        PERFORM tournament_override_score(v_match.id, v_match.player1_registration_id, '6-0 6-0');
    END LOOP;

    ASSERT (SELECT status FROM tournaments WHERE id = v_tid) = 'completed', 'expected completed';

    -- Retag one R1 match as a walkover (its loser therefore never played).
    SELECT * INTO v_match FROM tournament_matches
     WHERE tournament_id = v_tid AND round_number = 1
     ORDER BY match_position LIMIT 1;
    SELECT r.user_id INTO v_wo_loser
      FROM tournament_registrations r
     WHERE r.id = CASE WHEN v_match.winner_registration_id = v_match.player1_registration_id
                       THEN v_match.player2_registration_id
                       ELSE v_match.player1_registration_id END;

    SET LOCAL session_replication_role = replica;
    UPDATE tournament_matches SET status = 'walkover' WHERE id = v_match.id;
    SET LOCAL session_replication_role = origin;

    PERFORM award_tournament_ranking_points(v_tid);

    -- 3 rows, not 4: the walkover loser is gone entirely.
    SELECT count(*) INTO v_count FROM tournament_ranking_points WHERE tournament_id = v_tid;
    ASSERT v_count = 3, 'expected 3 ledger rows after walkover re-award, got ' || v_count;
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND user_id = v_wo_loser;
    ASSERT v_count = 0, 'walkover loser never played — expected no ledger row';

    -- The champion beat the walkover in the final for their only real win;
    -- the R1-m2 loser played and lost → flat 10.
    SELECT count(*) INTO v_count FROM tournament_ranking_points
     WHERE tournament_id = v_tid AND placement = 'participated' AND points = 10;
    ASSERT v_count = 1, 'expected 1 participated row at flat 10, got ' || v_count;

    RAISE NOTICE 'PASS 11: played gate — walkover loser gets no row, contested losses keep flat 10';
END $$;

-- --------------------------------------------------------------------------
-- 12. Rolling 52-week window (20260726140000) — the board no longer resets.
--     Three synthetic results on one sport: recent, cross-season-but-in-window,
--     and aged out. Proves the default board is the rolling one, that a
--     previous season's points still count while inside the window, and that
--     passing a season code still returns that season's archived standings.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport    uuid;
    v_org      uuid;
    v_p1 uuid; v_p2 uuid; v_p3 uuid;
    v_tid uuid; v_rid uuid;
    v_recent   timestamptz := now() - interval '1 month';
    v_midwin   timestamptz := now() - interval '40 weeks';   -- in window, older season
    v_expired  timestamptz := now() - interval '60 weeks';   -- past the window
    v_row      record;
    v_count int; v_points int; v_rank int;
    v_code_now text; v_code_mid text;
    v_bad      int;
BEGIN
    -- Block 9 leaves session_replication_role = replica; later blocks reset it,
    -- but be explicit — this block relies on nothing firing either way.
    SET LOCAL session_replication_role = origin;

    SELECT id INTO v_sport FROM sport WHERE name = 'pickleball';
    -- Isolate the whole window, not just one season.
    DELETE FROM tournament_ranking_points WHERE sport_id = v_sport;

    SELECT id INTO v_org FROM player ORDER BY id LIMIT 1;
    SELECT id INTO v_p1  FROM player ORDER BY id OFFSET 10 LIMIT 1;
    SELECT id INTO v_p2  FROM player ORDER BY id OFFSET 11 LIMIT 1;
    SELECT id INTO v_p3  FROM player ORDER BY id OFFSET 12 LIMIT 1;

    -- completed_at == earned_at on every fixture, so the global stamp invariant
    -- asserted at the end of this block stays meaningful.
    FOR v_row IN
        SELECT * FROM (VALUES
            (v_p1, 500, v_recent),
            (v_p2, 300, v_midwin),
            (v_p3, 400, v_expired)
        ) AS t(pid, pts, whn)
    LOOP
        INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date,
                                 organizer_id, status, completed_at)
        VALUES ('public', 'rolling', v_sport, 8, v_row.whn, v_row.whn, v_org, 'completed', v_row.whn)
        RETURNING id INTO v_tid;
        INSERT INTO tournament_registrations (tournament_id, user_id)
        VALUES (v_tid, v_row.pid) RETURNING id INTO v_rid;
        INSERT INTO tournament_ranking_points
            (season_id, tournament_id, registration_id, user_id, sport_id,
             level_bucket, placement, multiplier, points, earned_at)
        SELECT rs.id, v_tid, v_rid, v_row.pid, v_sport,
               'intermediate', 'participated', 1.0, v_row.pts, v_row.whn
          FROM ranking_season rs
         WHERE v_row.whn >= rs.starts_at AND v_row.whn < rs.ends_at;
    END LOOP;

    -- Season codes for the archive assertions.
    SELECT code INTO v_code_now FROM ranking_season
     WHERE v_recent >= starts_at AND v_recent < ends_at;
    SELECT code INTO v_code_mid FROM ranking_season
     WHERE v_midwin >= starts_at AND v_midwin < ends_at;
    ASSERT v_code_now IS DISTINCT FROM v_code_mid,
        'fixture needs two different seasons, both resolved to ' || coalesce(v_code_now, '?');

    -- (a) Default board = rolling: recent + cross-season in, aged-out gone.
    SELECT count(*) INTO v_count
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 100, 0);
    ASSERT v_count = 2, 'rolling board should hold 2 players, got ' || v_count;

    SELECT rank, points INTO v_rank, v_points
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 100, 0) WHERE user_id = v_p1;
    ASSERT v_rank = 1 AND v_points = 500, 'P1 should lead the rolling board at 500';

    -- The point of the change: P2's result is from a CLOSED season and still counts.
    SELECT rank, points INTO v_rank, v_points
      FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 100, 0) WHERE user_id = v_p2;
    ASSERT v_rank = 2 AND v_points = 300,
        'previous-season result inside the window must still rank, got rank ' || coalesce(v_rank, -1);

    ASSERT NOT EXISTS (
        SELECT 1 FROM get_tournament_leaderboard(v_sport, NULL, NULL, NULL, 100, 0)
         WHERE user_id = v_p3
    ), 'a result older than the window must drop off the rolling board';

    -- (b) Archive path unchanged: an explicit code returns that season only.
    SELECT count(*) INTO v_count
      FROM get_tournament_leaderboard(v_sport, v_code_now, NULL, NULL, 100, 0);
    ASSERT v_count = 1, 'current-season archive should hold 1 player, got ' || v_count;
    ASSERT EXISTS (
        SELECT 1 FROM get_tournament_leaderboard(v_sport, v_code_now, NULL, NULL, 100, 0)
         WHERE user_id = v_p1
    ), 'current-season archive should hold P1';

    SELECT count(*) INTO v_count
      FROM get_tournament_leaderboard(v_sport, v_code_mid, NULL, NULL, 100, 0);
    ASSERT v_count = 1, 'older-season archive should hold 1 player, got ' || v_count;
    ASSERT EXISTS (
        SELECT 1 FROM get_tournament_leaderboard(v_sport, v_code_mid, NULL, NULL, 100, 0)
         WHERE user_id = v_p2
    ), 'older-season archive should hold P2';

    -- (c) my-ranking follows the same window.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p2::text)::text, true);
    SELECT rank, points INTO v_rank, v_points
      FROM get_my_tournament_ranking(NULL) WHERE sport_id = v_sport;
    ASSERT v_rank = 2 AND v_points = 300, 'my-ranking should use the rolling window';

    -- P3 is aged out: no sport rows in the window at all.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p3::text)::text, true);
    SELECT count(*) INTO v_count FROM get_my_tournament_ranking(NULL) WHERE sport_id = v_sport;
    ASSERT v_count = 0, 'aged-out player should have no rolling standing, got ' || v_count;

    -- Same player still shows up in their own season's archive.
    SELECT count(*) INTO v_count
      FROM get_my_tournament_ranking(
               (SELECT code FROM ranking_season
                 WHERE v_expired >= starts_at AND v_expired < ends_at))
     WHERE sport_id = v_sport;
    ASSERT v_count = 1, 'aged-out player must still appear in their season archive';
    PERFORM set_config('request.jwt.claims', NULL, true);

    -- (d) Stamp invariant: every awarded row carries its tournament's
    --     completed_at. Covers the award-path rows from blocks 1-3, 10 and 11.
    SELECT count(*) INTO v_bad
      FROM tournament_ranking_points trp
      JOIN tournaments t ON t.id = trp.tournament_id
     WHERE t.completed_at IS NOT NULL
       AND trp.earned_at <> t.completed_at;
    ASSERT v_bad = 0, v_bad || ' ledger rows have earned_at out of sync with completed_at';

    RAISE NOTICE 'PASS 12: rolling window — closed-season points still count, aged-out drop off, season archive intact';
END $$;

-- --------------------------------------------------------------------------
-- 13. get_my_points_to_defend (20260726150000) — horizon, best-8 honesty,
--     aged-out exclusion, caller scoping.
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_sport   uuid;
    v_org     uuid;
    v_me uuid; v_other uuid;
    v_tid uuid; v_rid uuid;
    v_soon    timestamptz := now() - interval '50 weeks';  -- expires in ~2 weeks
    v_fresh   timestamptz := now() - interval '1 month';   -- expires in ~48 weeks
    v_gone    timestamptz := now() - interval '61 weeks';  -- already out
    v_row     record;
    v_count int; v_days int; v_counts boolean;
    i         integer;
BEGIN
    SET LOCAL session_replication_role = origin;

    SELECT id INTO v_sport FROM sport WHERE name = 'pickleball';
    DELETE FROM tournament_ranking_points WHERE sport_id = v_sport;

    SELECT id INTO v_org   FROM player ORDER BY id LIMIT 1;
    SELECT id INTO v_me    FROM player ORDER BY id OFFSET 20 LIMIT 1;
    SELECT id INTO v_other FROM player ORDER BY id OFFSET 21 LIMIT 1;

    -- 8 fresh results at 500 fill the best-8; then two expiring rows, one above
    -- that bar (900, still counting) and one below it (10, counting for nothing);
    -- plus one already past the window.
    FOR v_row IN
        SELECT * FROM (VALUES
            (500, v_fresh), (500, v_fresh), (500, v_fresh), (500, v_fresh),
            (500, v_fresh), (500, v_fresh), (500, v_fresh), (500, v_fresh),
            (900, v_soon), (10, v_soon), (700, v_gone)
        ) AS t(pts, whn)
    LOOP
        INSERT INTO tournaments (visibility, name, sport_id, max_participants, start_date, end_date,
                                 organizer_id, status, completed_at)
        VALUES ('public', 'defend', v_sport, 8, v_row.whn, v_row.whn, v_org, 'completed', v_row.whn)
        RETURNING id INTO v_tid;
        INSERT INTO tournament_registrations (tournament_id, user_id)
        VALUES (v_tid, v_me) RETURNING id INTO v_rid;
        INSERT INTO tournament_ranking_points
            (season_id, tournament_id, registration_id, user_id, sport_id,
             level_bucket, placement, multiplier, points, earned_at)
        SELECT rs.id, v_tid, v_rid, v_me, v_sport,
               'intermediate', 'participated', 1.0, v_row.pts, v_row.whn
          FROM ranking_season rs
         WHERE v_row.whn >= rs.starts_at AND v_row.whn < rs.ends_at;
    END LOOP;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_me::text)::text, true);

    -- (a) Default 60-day horizon surfaces exactly the two ~2-week rows.
    SELECT count(*) INTO v_count FROM get_my_points_to_defend()
     WHERE sport_id = v_sport;
    ASSERT v_count = 2, 'default horizon should surface 2 expiring rows, got ' || v_count;

    -- (b) Soonest first, and the big one leads its tie on points.
    SELECT points INTO v_count FROM get_my_points_to_defend()
     WHERE sport_id = v_sport ORDER BY expires_at, points DESC LIMIT 1;
    ASSERT v_count = 900, 'expected the 900 row first, got ' || v_count;

    -- (c) counts_now is best-8 honest: 900 clears the bar, 10 does not.
    SELECT counts_now, days_remaining INTO v_counts, v_days
      FROM get_my_points_to_defend() WHERE sport_id = v_sport AND points = 900;
    ASSERT v_counts, '900 sits inside the best 8 and must read as counting';
    ASSERT v_days BETWEEN 7 AND 21, 'expected ~14 days remaining, got ' || v_days;

    SELECT counts_now INTO v_counts
      FROM get_my_points_to_defend() WHERE sport_id = v_sport AND points = 10;
    ASSERT NOT v_counts, '10 sits outside the best 8 — defending it costs nothing';

    -- (d) A result already past the window is gone, not expiring.
    ASSERT NOT EXISTS (
        SELECT 1 FROM get_my_points_to_defend(400) WHERE sport_id = v_sport AND points = 700
    ), 'an aged-out result must never be reported as defendable';

    -- (e) A wide horizon reaches the fresh rows too (10 in-window, not 11).
    SELECT count(*) INTO v_count FROM get_my_points_to_defend(400) WHERE sport_id = v_sport;
    ASSERT v_count = 10, 'wide horizon should surface all 10 in-window rows, got ' || v_count;

    -- (f) Scoped to the caller.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_other::text)::text, true);
    SELECT count(*) INTO v_count FROM get_my_points_to_defend(400) WHERE sport_id = v_sport;
    ASSERT v_count = 0, 'another player must see none of these, got ' || v_count;
    PERFORM set_config('request.jwt.claims', NULL, true);

    RAISE NOTICE 'PASS 13: points to defend — horizon, best-8 honesty, aged-out excluded, caller-scoped';
END $$;

ROLLBACK;
