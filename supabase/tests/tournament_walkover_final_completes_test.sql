-- ============================================================================
-- Tournaments — a final settled by walkover or retirement completes the event
-- ============================================================================
-- Covers 20260928202227_lt_walkover_final_completes_tournament.
--
-- lt_advance_tournament_winner only recognised a final whose status was
-- 'completed'. The organizer override and the deadline ladder both write
-- 'walkover' / 'retired' and then call it, so a final settled that way left the
-- tournament 'in_progress' forever (Série 2 Montréal Intermédiaire, 2026-09-18).
--
--   * final settled as walkover -> tournament completed, completed_at stamped,
--     the ranking ledger written, the champion announcement queued
--   * final settled as retired  -> same
--   * a decided final still completes (the original path is untouched)
--
-- Run against a fresh local stack:
--   npm run db:reset && npm run db:seed
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/tournament_walkover_final_completes_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.staff_on(p uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER AS $$
  INSERT INTO admin (id, role) VALUES (p, 'support') ON CONFLICT (id) DO NOTHING;
$$;

CREATE OR REPLACE FUNCTION pg_temp.staff_off(p uuid) RETURNS void
LANGUAGE sql SECURITY DEFINER AS $$
  DELETE FROM admin WHERE id = p;
$$;

-- --------------------------------------------------------------------------
-- Helper: a 4-player singles tournament played up to a filled final, the final
-- left undecided. Returns the organizer, the final, and its two registrations.
-- The organizer is certified so the award function actually writes a ledger.
-- --------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION pg_temp.mk_tournament_at_final(
    p_name text,
    OUT o_org uuid,
    OUT o_tid uuid,
    OUT o_final_id uuid,
    OUT o_reg_a uuid,
    OUT o_reg_b uuid
)
LANGUAGE plpgsql AS $$
DECLARE
    v_sport   uuid;
    v_players uuid[];
    v_t       tournaments;
    v_p       uuid;
    v_m       tournament_matches;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_players FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active = true AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 5) s;
    ASSERT array_length(v_players, 1) = 5, 'need 5 active non-admin tennis players';
    o_org := v_players[1];

    UPDATE player SET is_certified_organizer = true WHERE id = o_org;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', o_org::text)::text, true);
    PERFORM pg_temp.staff_on(o_org);
    SELECT * INTO v_t FROM tournament_create(
        p_name => p_name, p_sport_id => v_sport, p_max_participants => 4::smallint,
        p_start_date => now() + interval '7 days', p_end_date => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open');
    PERFORM pg_temp.staff_off(o_org);
    o_tid := v_t.id;
    SELECT * INTO v_t FROM tournament_open_registration(o_tid, v_t.version);

    FOREACH v_p IN ARRAY v_players[2:5] LOOP
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p::text)::text, true);
        PERFORM tournament_register(o_tid);
    END LOOP;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', o_org::text)::text, true);
    SELECT * INTO v_t FROM tournament_close_registration(o_tid, v_t.version);
    PERFORM tournament_generate_bracket(o_tid, v_t.version);

    FOR v_m IN
        SELECT * FROM tournament_matches
         WHERE tournament_id = o_tid AND round_number = 1
         ORDER BY match_position
    LOOP
        PERFORM tournament_override_score(v_m.id, v_m.player1_registration_id, '6-1 6-1');
    END LOOP;

    SELECT * INTO v_m FROM tournament_matches
     WHERE tournament_id = o_tid AND next_match_id IS NULL AND bracket_side = 'main'
     LIMIT 1;
    o_final_id := v_m.id;
    o_reg_a    := v_m.player1_registration_id;
    o_reg_b    := v_m.player2_registration_id;
    ASSERT o_reg_a IS NOT NULL AND o_reg_b IS NOT NULL, 'final must have both slots filled';

    SELECT * INTO v_t FROM tournaments WHERE id = o_tid;
    ASSERT v_t.status = 'in_progress', 'fixture: tournament must still be in progress';
END $$;

-- Shared assertions once the final has been settled one way or another.
CREATE OR REPLACE FUNCTION pg_temp.assert_completed(
    p_tid uuid, p_final_id uuid, p_champion uuid, p_label text
) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    v_t      tournaments;
    v_m      tournament_matches;
    v_ledger integer;
    v_champ  text;
    v_notif  integer;
BEGIN
    SELECT * INTO v_t FROM tournaments WHERE id = p_tid;
    ASSERT v_t.status = 'completed',
        p_label || ': tournament is ' || v_t.status || ', expected completed';
    ASSERT v_t.completed_at IS NOT NULL, p_label || ': completed_at must be stamped';

    SELECT * INTO v_m FROM tournament_matches WHERE id = p_final_id;
    ASSERT v_m.winner_registration_id = p_champion, p_label || ': final winner is wrong';

    SELECT count(*), max(placement) FILTER (WHERE registration_id = p_champion)
      INTO v_ledger, v_champ
      FROM tournament_ranking_points WHERE tournament_id = p_tid;
    ASSERT v_ledger > 0, p_label || ': ranking ledger is empty, award trigger did not fire';
    ASSERT v_champ = 'champion',
        p_label || ': final winner placed as ' || coalesce(v_champ, '<none>') || ', expected champion';

    SELECT count(*) INTO v_notif
      FROM notification WHERE type = 'tournament_completed' AND target_id = p_tid;
    ASSERT v_notif > 0, p_label || ': no champion announcement was queued';
END $$;

-- --------------------------------------------------------------------------
-- 1. walkover on the final completes the tournament
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_org uuid; v_tid uuid; v_fid uuid; v_a uuid; v_b uuid;
    v_row tournament_matches;
BEGIN
    SELECT o_org, o_tid, o_final_id, o_reg_a, o_reg_b
      INTO v_org, v_tid, v_fid, v_a, v_b
      FROM pg_temp.mk_tournament_at_final('Walkover final');

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    v_row := tournament_override_score(v_fid, v_a, NULL, 'walkover');
    ASSERT v_row.status = 'walkover', 'walkover: row status is ' || v_row.status;

    PERFORM pg_temp.assert_completed(v_tid, v_fid, v_a, 'walkover');
    RAISE NOTICE 'PASS 1: a walkover final completes the tournament';
END $$;

-- --------------------------------------------------------------------------
-- 2. retirement in the final completes the tournament
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_org uuid; v_tid uuid; v_fid uuid; v_a uuid; v_b uuid;
    v_row tournament_matches;
BEGIN
    SELECT o_org, o_tid, o_final_id, o_reg_a, o_reg_b
      INTO v_org, v_tid, v_fid, v_a, v_b
      FROM pg_temp.mk_tournament_at_final('Retired final');

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    v_row := tournament_override_score(v_fid, v_b, '2-6 6-3 1-0', 'retired');
    ASSERT v_row.status = 'retired', 'retired: row status is ' || v_row.status;

    PERFORM pg_temp.assert_completed(v_tid, v_fid, v_b, 'retired');
    RAISE NOTICE 'PASS 2: a retired final completes the tournament';
END $$;

-- --------------------------------------------------------------------------
-- 3. a decided final still completes (regression guard on the original path)
-- --------------------------------------------------------------------------
DO $$
DECLARE
    v_org uuid; v_tid uuid; v_fid uuid; v_a uuid; v_b uuid;
BEGIN
    SELECT o_org, o_tid, o_final_id, o_reg_a, o_reg_b
      INTO v_org, v_tid, v_fid, v_a, v_b
      FROM pg_temp.mk_tournament_at_final('Decided final');

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_org::text)::text, true);
    PERFORM tournament_override_score(v_fid, v_a, '6-4 6-4');

    PERFORM pg_temp.assert_completed(v_tid, v_fid, v_a, 'completed');
    RAISE NOTICE 'PASS 3: a decided final still completes the tournament';
END $$;

ROLLBACK;
