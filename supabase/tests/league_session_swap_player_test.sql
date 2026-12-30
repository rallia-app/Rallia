-- ============================================
-- Leagues — swapping a player on the match sheet
-- ============================================
-- Covers 20260807340000 and 20260817000000: session_swap_player. Four players
-- make two pairings, so both the paired-for-paired trade and the bye-player
-- substitution have somewhere to happen, and a fifth sits on a bye.
--
-- Block 6 is the multi-round regression: a one-round sheet is the only shape
-- the round-blind version handled, which is exactly why this suite missed it.
--
-- Run against a fresh local stack:
--   npm run db:reset && npm run db:seed
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/league_session_swap_player_test.sql
-- ============================================

BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.as_user(p uuid) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', p::text)::text, true)::void;
$$;

CREATE OR REPLACE FUNCTION pg_temp.tennis_players(n integer) RETURNS uuid[] LANGUAGE sql AS $$
  SELECT array_agg(player_id) FROM (
    SELECT ps.player_id
      FROM player_sport ps JOIN sport s ON s.id = ps.sport_id
     WHERE s.name = 'tennis' AND ps.is_active = true AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT n) t;
$$;

/** The pairing a player sits in, or NULL when they are on a bye. */
CREATE OR REPLACE FUNCTION pg_temp.match_of(p_session uuid, p_user uuid) RETURNS uuid
LANGUAGE sql AS $$
  SELECT id FROM session_matches
   WHERE session_id = p_session AND is_drill = false
     AND (p_user = ANY (team_a_user_ids) OR p_user = ANY (team_b_user_ids))
   LIMIT 1;
$$;

/** Their pairing in one specific round, or NULL when they bye that round. */
CREATE OR REPLACE FUNCTION pg_temp.match_of_round(p_session uuid, p_user uuid, p_round integer)
RETURNS uuid LANGUAGE sql AS $$
  SELECT id FROM session_matches
   WHERE session_id = p_session AND is_drill = false AND round_number = p_round
     AND (p_user = ANY (team_a_user_ids) OR p_user = ANY (team_b_user_ids))
   LIMIT 1;
$$;

/** Any row on the sheet with the same player on both sides. */
CREATE OR REPLACE FUNCTION pg_temp.self_play_rows(p_session uuid) RETURNS bigint
LANGUAGE sql AS $$
  SELECT count(*) FROM session_matches
   WHERE session_id = p_session AND is_drill = false
     AND team_a_user_ids && team_b_user_ids;
$$;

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

DO $$
DECLARE
    v_players uuid[];
    v_org     uuid;
    v_sport   uuid;
    v_league  leagues;
    v_season  seasons;
    v_sess    sessions;
    v_m1      uuid;
    v_m2      uuid;
    v_bye     uuid;
    v_a       uuid;
    v_b       uuid;
    v_match   session_matches;
    i         integer;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    v_players := pg_temp.tennis_players(5);
    v_org := v_players[1];

    PERFORM pg_temp.as_user(v_org);
    PERFORM pg_temp.staff_on(v_org);
    v_league := public.league_create(
        p_name => 'Swap test', p_sport_id => v_sport, p_join_mode => 'open', p_visibility => 'public');
    PERFORM pg_temp.staff_off(v_org);

    FOR i IN 2..5 LOOP
        PERFORM pg_temp.as_user(v_players[i]);
        PERFORM public.league_join(v_league.id);
    END LOOP;

    PERFORM pg_temp.as_user(v_org);
    v_season := public.season_create(v_league.id, 'S', current_date, current_date + 30);
    v_season := public.season_open(v_season.id, v_season.version);
    v_sess   := public.session_create(v_season.id, 'N1', now() + interval '3 days');
    v_sess   := public.session_publish(v_sess.id, NULL, v_sess.version);

    FOR i IN 1..5 LOOP
        PERFORM pg_temp.as_user(v_players[i]);
        PERFORM public.session_confirm_presence(v_sess.id, 'confirmed');
    END LOOP;

    PERFORM pg_temp.as_user(v_org);
    v_sess := public.session_generate_sheet(v_sess.id, v_sess.version);

    -- Five confirmed singles players: two pairings and one bye.
    SELECT user_id INTO v_bye
      FROM session_presence sp
     WHERE sp.session_id = v_sess.id AND sp.status = 'confirmed'
       AND pg_temp.match_of(v_sess.id, sp.user_id) IS NULL
     LIMIT 1;
    IF v_bye IS NULL THEN
        RAISE EXCEPTION 'expected an odd roster to leave someone on a bye';
    END IF;

    -- ------------------------------------------------------------------
    -- 1. a bye player takes the slot of someone who cancelled
    -- ------------------------------------------------------------------
    SELECT team_a_user_ids[1] INTO v_a
      FROM session_matches WHERE session_id = v_sess.id AND is_drill = false LIMIT 1;
    v_m1 := pg_temp.match_of(v_sess.id, v_a);

    v_sess := public.session_swap_player(v_sess.id, v_m1, v_a, v_bye, v_sess.version);

    IF pg_temp.match_of(v_sess.id, v_bye) IS DISTINCT FROM v_m1 THEN
        RAISE EXCEPTION 'the bye player did not take the slot';
    END IF;
    IF pg_temp.match_of(v_sess.id, v_a) IS NOT NULL THEN
        RAISE EXCEPTION 'the replaced player is still on the sheet';
    END IF;
    RAISE NOTICE 'ok 1: a bye player replaces a cancellation';

    -- ------------------------------------------------------------------
    -- 2. two paired players trade places
    -- ------------------------------------------------------------------
    SELECT team_a_user_ids[1] INTO v_a
      FROM session_matches
     WHERE session_id = v_sess.id AND is_drill = false AND id = v_m1;
    SELECT team_a_user_ids[1] INTO v_b
      FROM session_matches
     WHERE session_id = v_sess.id AND is_drill = false AND id <> v_m1 LIMIT 1;
    v_m2 := pg_temp.match_of(v_sess.id, v_b);

    v_sess := public.session_swap_player(v_sess.id, v_m1, v_a, v_b, v_sess.version);

    IF pg_temp.match_of(v_sess.id, v_a) IS DISTINCT FROM v_m2
       OR pg_temp.match_of(v_sess.id, v_b) IS DISTINCT FROM v_m1 THEN
        RAISE EXCEPTION 'the two players did not trade pairings';
    END IF;
    RAISE NOTICE 'ok 2: two paired players trade places';

    -- ------------------------------------------------------------------
    -- 3. a stale version is refused
    -- ------------------------------------------------------------------
    BEGIN
        PERFORM public.session_swap_player(v_sess.id, v_m2, v_a, v_b, v_sess.version - 1);
        RAISE EXCEPTION 'a stale version was accepted';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM <> 'OPTIMISTIC_LOCK_CONFLICT' THEN RAISE; END IF;
        RAISE NOTICE 'ok 3: a stale copy cannot swap';
    END;

    -- ------------------------------------------------------------------
    -- 4. someone who never confirmed cannot be dropped in
    -- ------------------------------------------------------------------
    BEGIN
        PERFORM public.session_swap_player(
            v_sess.id, v_m2, v_a, '00000000-0000-0000-0000-000000000001'::uuid, v_sess.version);
        RAISE EXCEPTION 'an unconfirmed player was accepted';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM <> 'PLAYER_NOT_CONFIRMED' THEN RAISE; END IF;
        RAISE NOTICE 'ok 4: only confirmed players can be swapped in';
    END;

    -- ------------------------------------------------------------------
    -- 5. once a score is in, that pairing is settled
    -- ------------------------------------------------------------------
    SELECT * INTO v_match FROM session_matches WHERE id = v_m2;
    PERFORM public.session_record_score(v_match.id, 'a', '6-4 6-2', 'completed', v_match.version);

    -- Scoring can move the session version; re-read it so the refusal below is
    -- the played-match rule and not a stale copy.
    SELECT * INTO v_sess FROM sessions WHERE id = v_sess.id;

    -- v_b sits in the other, still-unplayed pairing, so this is a genuine
    -- attempt to touch a settled row.
    BEGIN
        PERFORM public.session_swap_player(
            v_sess.id, v_m2, v_match.team_a_user_ids[1], v_b, v_sess.version);
        RAISE EXCEPTION 'a scored pairing was swapped';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM <> 'MATCH_ALREADY_PLAYED' THEN RAISE; END IF;
        RAISE NOTICE 'ok 5: a played pairing is no longer adjustable';
    END;
END $$;

-- ======================================================================
-- 6. multi-round regression: the reported "playing against himself"
-- ======================================================================
-- Five confirmed players over two rounds is the staging shape. Everyone who
-- byes in one round plays in the other, so the round-blind version had a
-- second row to land its reverse write on, and did.
DO $$
DECLARE
    v_players uuid[];
    v_org     uuid;
    v_sport   uuid;
    v_league  leagues;
    v_season  seasons;
    v_sess    sessions;
    v_r1      session_matches;
    v_out     uuid;
    v_in      uuid;
    i         integer;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    v_players := pg_temp.tennis_players(5);
    v_org := v_players[1];

    PERFORM pg_temp.as_user(v_org);
    PERFORM pg_temp.staff_on(v_org);
    v_league := public.league_create(
        p_name => 'Swap test 2 rounds', p_sport_id => v_sport, p_join_mode => 'open', p_visibility => 'public');
    PERFORM pg_temp.staff_off(v_org);

    FOR i IN 2..5 LOOP
        PERFORM pg_temp.as_user(v_players[i]);
        PERFORM public.league_join(v_league.id);
    END LOOP;

    PERFORM pg_temp.as_user(v_org);
    v_season := public.season_create(v_league.id, 'S2', current_date, current_date + 30);
    v_season := public.season_open(v_season.id, v_season.version);
    v_sess   := public.session_create(v_season.id, 'N2', now() + interval '3 days');

    UPDATE sessions SET rounds = 2 WHERE id = v_sess.id;
    SELECT * INTO v_sess FROM sessions WHERE id = v_sess.id;

    v_sess := public.session_publish(v_sess.id, NULL, v_sess.version);

    FOR i IN 1..5 LOOP
        PERFORM pg_temp.as_user(v_players[i]);
        PERFORM public.session_confirm_presence(v_sess.id, 'confirmed');
    END LOOP;

    PERFORM pg_temp.as_user(v_org);
    v_sess := public.session_generate_sheet(v_sess.id, v_sess.version);

    IF (SELECT count(DISTINCT round_number) FROM session_matches
         WHERE session_id = v_sess.id AND is_drill = false) <> 2 THEN
        RAISE EXCEPTION 'expected a two-round sheet';
    END IF;

    -- Take a round-1 pairing, and bring in whoever byes in round 1. That player
    -- is necessarily paired in round 2, which is the second row the old version
    -- reached for.
    SELECT * INTO v_r1
      FROM session_matches
     WHERE session_id = v_sess.id AND is_drill = false AND round_number = 1
     LIMIT 1;
    v_out := v_r1.team_a_user_ids[1];

    SELECT sp.user_id INTO v_in
      FROM session_presence sp
     WHERE sp.session_id = v_sess.id AND sp.status = 'confirmed'
       AND pg_temp.match_of_round(v_sess.id, sp.user_id, 1) IS NULL
     LIMIT 1;
    IF v_in IS NULL THEN
        RAISE EXCEPTION 'expected an odd roster to leave someone on a round-1 bye';
    END IF;
    IF pg_temp.match_of_round(v_sess.id, v_in, 2) IS NULL THEN
        RAISE EXCEPTION 'expected the round-1 bye player to be paired in round 2';
    END IF;

    v_sess := public.session_swap_player(v_sess.id, v_r1.id, v_out, v_in, v_sess.version);

    IF pg_temp.self_play_rows(v_sess.id) <> 0 THEN
        RAISE EXCEPTION 'a player ended up facing himself';
    END IF;
    IF pg_temp.match_of_round(v_sess.id, v_in, 1) IS DISTINCT FROM v_r1.id THEN
        RAISE EXCEPTION 'the arriving player did not take the round-1 slot';
    END IF;
    IF pg_temp.match_of_round(v_sess.id, v_out, 1) IS NOT NULL THEN
        RAISE EXCEPTION 'the replaced player is still paired in round 1';
    END IF;
    -- Round 2 is none of this swap's business and must be untouched.
    IF pg_temp.match_of_round(v_sess.id, v_in, 2) IS NULL THEN
        RAISE EXCEPTION 'round 2 lost the arriving player';
    END IF;
    RAISE NOTICE 'ok 6: a multi-round swap leaves nobody facing himself';

    -- ------------------------------------------------------------------
    -- 7. the named row has to hold the player being taken out
    -- ------------------------------------------------------------------
    BEGIN
        -- Has to be a round-2 row that does NOT hold v_out: an unordered
        -- LIMIT 1 could land on the one that does, where the swap is legal and
        -- the assertion below fires for the wrong reason.
        PERFORM public.session_swap_player(
            v_sess.id,
            (SELECT id FROM session_matches
              WHERE session_id = v_sess.id AND is_drill = false AND round_number = 2
                AND NOT (v_out = ANY (team_a_user_ids || team_b_user_ids))
              ORDER BY id LIMIT 1),
            v_out, v_in, v_sess.version);
        RAISE EXCEPTION 'a swap named a row the leaving player is not in';
    EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM NOT IN ('PLAYER_NOT_ON_SHEET', 'SAME_MATCH') THEN RAISE; END IF;
        RAISE NOTICE 'ok 7: the named pairing must hold the leaving player';
    END;
END $$;

ROLLBACK;
