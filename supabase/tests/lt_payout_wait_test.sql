-- ============================================
-- The organizer is paid 24 hours after the event really finished
--
-- Whoever or whatever ends a paid event, its money leaves 24 hours after the later
-- of the planned end and the real finish; for a league season, 24 hours after its
-- close. Undoing the final or reopening the event starts the wait again, and an
-- event with no recorded finish still gets paid.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_payout_wait_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE who ON COMMIT DROP AS
SELECT p[1] AS org, p[2] AS co, p[3] AS staff, p[4:7] AS players, sport
  FROM (SELECT array_agg(s.player_id) AS p, max(s.sport_id::text)::uuid AS sport
          FROM (SELECT ps.player_id, ps.sport_id
                  FROM player_sport ps JOIN sport sp ON sp.id = ps.sport_id
                 WHERE sp.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
                 ORDER BY ps.player_id LIMIT 7) s) x;
GRANT SELECT ON who TO authenticated;

CREATE FUNCTION pg_temp.act_as(p uuid) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
                    CASE WHEN p IS NULL THEN '' ELSE json_build_object('sub', p, 'role', 'authenticated')::text END,
                    true)::void;
$$;

-- A paid tournament of 4 whose planned end was 3 days ago, played up to the final.
CREATE FUNCTION pg_temp.at_final(p_name text, OUT tid uuid, OUT fin uuid, OUT a uuid, OUT b uuid, OUT pay uuid)
LANGUAGE plpgsql AS $$
DECLARE w who%ROWTYPE; t tournaments; m tournament_matches; u uuid;
BEGIN
    SELECT * INTO w FROM who;
    PERFORM pg_temp.act_as(w.org);
    INSERT INTO admin (id, role) VALUES (w.org, 'support');
    SELECT * INTO t FROM tournament_create(
        p_name => '[TEST-WAIT] ' || p_name, p_sport_id => w.sport, p_max_participants => 4::smallint,
        p_start_date => now() + interval '7 days', p_end_date => now() + interval '8 days',
        p_visibility => 'public', p_registration_mode => 'open');
    DELETE FROM admin WHERE id = w.org;
    tid := t.id;
    INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (tid, w.co, w.org);
    SELECT * INTO t FROM tournament_open_registration(tid, t.version);
    FOREACH u IN ARRAY w.players LOOP
        PERFORM pg_temp.act_as(u);
        PERFORM tournament_register(tid);
    END LOOP;
    PERFORM pg_temp.act_as(w.org);
    SELECT * INTO t FROM tournament_close_registration(tid, t.version);
    PERFORM tournament_generate_bracket(tid, t.version);
    FOR m IN SELECT * FROM tournament_matches WHERE tournament_id = tid AND round_number = 1 LOOP
        PERFORM tournament_override_score(m.id, m.player1_registration_id, '6-1 6-1');
    END LOOP;
    SELECT id, player1_registration_id, player2_registration_id INTO fin, a, b
      FROM tournament_matches WHERE tournament_id = tid AND next_match_id IS NULL AND bracket_side = 'main';
    UPDATE tournaments SET start_date = now() - interval '5 days', end_date = now() - interval '3 days',
                           registration_opens_at = now() - interval '9 days',
                           registration_closes_at = now() - interval '6 days'
     WHERE id = tid;
    INSERT INTO lt_registration_payment (tournament_registration_id, payer_user_id, organizer_id,
        entry_cents, service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents,
        organizer_amount_cents, payout_timing, status, stripe_payment_intent_id)
    SELECT a, r.user_id, w.org, 5000, 250, 37, 'player_pays', 5287, 5000, 'hold_until_event_end',
           'succeeded', 'pi_wait_' || left(tid::text, 8)
      FROM tournament_registrations r WHERE r.id = a
    RETURNING id INTO pay;
END $$;

CREATE FUNCTION pg_temp.payable(p_pay uuid) RETURNS boolean LANGUAGE sql AS $$
  SELECT EXISTS (SELECT 1 FROM lt_release_candidates() WHERE payment_id = p_pay);
$$;

-- Just finished: nothing leaves now, nor one minute before 24 hours; it leaves at 24 hours.
CREATE FUNCTION pg_temp.waits_a_day(p_label text, p_tid uuid, p_pay uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE t tournaments;
BEGIN
    SELECT * INTO t FROM tournaments WHERE id = p_tid;
    ASSERT t.status = 'completed' AND t.completed_at = now(),
        format('%s: expected finished just now, got %s at %s', p_label, t.status, t.completed_at);
    ASSERT NOT pg_temp.payable(p_pay), p_label || ': paid out with no wait';
    UPDATE tournaments SET completed_at = now() - interval '23 hours 59 minutes' WHERE id = p_tid;
    ASSERT NOT pg_temp.payable(p_pay), p_label || ': paid out before 24 hours';
    UPDATE tournaments SET completed_at = now() - interval '24 hours' WHERE id = p_tid;
    ASSERT pg_temp.payable(p_pay), p_label || ': still not paid after 24 hours';
    RAISE NOTICE 'PASS %', p_label;
END $$;

-- ---------------------------------------------------------------- every way to finish
DO $$
DECLARE w who%ROWTYPE; f record; v_u uuid;
BEGIN
    SELECT * INTO w FROM who;

    f := pg_temp.at_final('organizer');
    ASSERT NOT pg_temp.payable(f.pay), 'nothing is paid before the final';
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    PERFORM pg_temp.waits_a_day('organizer', f.tid, f.pay);

    f := pg_temp.at_final('co-organizer');
    PERFORM pg_temp.act_as(w.co);
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    PERFORM pg_temp.waits_a_day('co-organizer', f.tid, f.pay);

    f := pg_temp.at_final('staff');
    INSERT INTO admin (id, role) VALUES (w.staff, 'super_admin');
    PERFORM pg_temp.act_as(w.staff);
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    DELETE FROM admin WHERE id = w.staff;
    PERFORM pg_temp.waits_a_day('staff', f.tid, f.pay);

    f := pg_temp.at_final('player');
    SELECT user_id INTO v_u FROM tournament_registrations WHERE id = f.a;
    PERFORM pg_temp.act_as(v_u);
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    PERFORM pg_temp.waits_a_day('player', f.tid, f.pay);

    f := pg_temp.at_final('walkover in the final');
    PERFORM tournament_override_score(f.fin, f.a, NULL, 'walkover');
    PERFORM pg_temp.waits_a_day('walkover in the final', f.tid, f.pay);

    -- The deadline job, with no user behind it: neither finalist answered.
    f := pg_temp.at_final('automatic resolver');
    PERFORM pg_temp.act_as(NULL);
    PERFORM lt_advance_double_walkover(f.fin);
    PERFORM pg_temp.waits_a_day('automatic resolver', f.tid, f.pay);

    f := pg_temp.at_final('direct change on the server');
    UPDATE tournaments SET status = 'completed' WHERE id = f.tid;
    PERFORM pg_temp.waits_a_day('direct change on the server', f.tid, f.pay);
END $$;

-- ---------------------------------------------------------------- planned end, old events, corrections
DO $$
DECLARE f record; v_due timestamptz; v_before timestamptz;
BEGIN
    f := pg_temp.at_final('finished early');
    UPDATE tournaments SET end_date = now() + interval '2 days' WHERE id = f.tid;
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    UPDATE tournaments SET completed_at = now() - interval '4 days' WHERE id = f.tid;
    ASSERT NOT pg_temp.payable(f.pay), 'finished early: the planned end still counts';
    UPDATE tournaments SET end_date = now() - interval '23 hours' WHERE id = f.tid;
    ASSERT NOT pg_temp.payable(f.pay), 'finished early: 24 hours after the planned end';
    UPDATE tournaments SET end_date = now() - interval '25 hours' WHERE id = f.tid;
    SELECT due_at INTO v_due FROM lt_release_candidates() WHERE payment_id = f.pay;
    ASSERT v_due = now() - interval '1 hour', 'due date shown to the team, got ' || COALESCE(v_due::text, 'none');

    -- Finished before the finish time was recorded: must still be paid.
    f := pg_temp.at_final('no finish time');
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    UPDATE tournaments SET completed_at = NULL WHERE id = f.tid;
    ASSERT pg_temp.payable(f.pay), 'no finish time recorded: the payout is stuck';
    SELECT due_at INTO v_due FROM lt_release_candidates() WHERE payment_id = f.pay;
    ASSERT v_due = now() - interval '2 days', 'no finish time: 24 hours after the planned end';

    -- A payout already made is not made again.
    UPDATE lt_registration_payment SET stripe_payout_id = 'po_wait', released_at = now() WHERE id = f.pay;
    ASSERT NOT pg_temp.payable(f.pay), 'paid twice';

    -- Correcting the score during the wait is allowed and does not move the payout.
    f := pg_temp.at_final('correction');
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    UPDATE tournaments SET completed_at = now() - interval '23 hours' WHERE id = f.tid
    RETURNING completed_at INTO v_before;
    PERFORM tournament_override_score(f.fin, f.b, '2-6 2-6');
    ASSERT (SELECT completed_at FROM tournaments WHERE id = f.tid) = v_before, 'a correction moved the finish time';
    ASSERT NOT pg_temp.payable(f.pay), 'corrected during the wait: paid too early';
    UPDATE tournaments SET completed_at = now() - interval '24 hours' WHERE id = f.tid;
    ASSERT pg_temp.payable(f.pay), 'corrected during the wait: never paid';
    RAISE NOTICE 'PASS planned end, no finish time, correction';
END $$;

-- ---------------------------------------------------------------- reopened, undone, archived
DO $$
DECLARE w who%ROWTYPE; f record; v_v int; v_done timestamptz;
BEGIN
    SELECT * INTO w FROM who;

    f := pg_temp.at_final('reopened');
    UPDATE tournaments SET status = 'completed' WHERE id = f.tid;
    UPDATE tournaments SET completed_at = now() - interval '5 days' WHERE id = f.tid;
    UPDATE tournaments SET status = 'in_progress' WHERE id = f.tid;
    ASSERT NOT pg_temp.payable(f.pay), 'reopened: nothing is paid while it runs';
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    PERFORM pg_temp.waits_a_day('reopened then finished again', f.tid, f.pay);

    -- The automatic decision that ended the event is undone, then the final is played.
    f := pg_temp.at_final('final undone');
    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after, occurred_at)
    VALUES ('tournament_match', f.fin, 'auto_double_forfeit', w.org, '{"rule":"both_silent"}', now() - interval '26 hours');
    PERFORM lt_advance_double_walkover(f.fin);
    UPDATE tournaments SET completed_at = now() - interval '26 hours' WHERE id = f.tid;
    ASSERT pg_temp.payable(f.pay), 'final not undone yet: due';
    PERFORM pg_temp.act_as(w.org);
    PERFORM lt_restore_tournament_match(f.fin);
    ASSERT NOT pg_temp.payable(f.pay), 'final undone: the wait must start again';
    UPDATE leagues_tournaments_audit SET occurred_at = now() - interval '24 hours'
     WHERE entity_id = f.fin AND action = 'restore';
    ASSERT pg_temp.payable(f.pay), 'final undone and never played: the payout is stuck';
    UPDATE tournament_matches SET status = 'completed', winner_registration_id = f.a, played_at = now() - interval '1 hour'
     WHERE id = f.fin;
    ASSERT NOT pg_temp.payable(f.pay), 'final played after being undone: 24 hours from then';
    UPDATE tournament_matches SET played_at = now() - interval '24 hours' WHERE id = f.fin;
    ASSERT pg_temp.payable(f.pay), 'final played after being undone: never paid';

    -- Out of the archive: same finish time as before.
    f := pg_temp.at_final('archived');
    PERFORM tournament_override_score(f.fin, f.a, '6-2 6-2');
    UPDATE lt_registration_payment SET stripe_payout_id = 'po_wait2', released_at = now() WHERE id = f.pay;
    UPDATE tournaments SET completed_at = now() - interval '40 days' WHERE id = f.tid
    RETURNING version, completed_at INTO v_v, v_done;
    PERFORM tournament_archive(f.tid, v_v);
    PERFORM tournament_unarchive(f.tid, v_v + 1);
    ASSERT (SELECT status = 'completed' AND completed_at = v_done FROM tournaments WHERE id = f.tid),
        'leaving the archive changed the finish time';
    RAISE NOTICE 'PASS reopened, undone, archived';
END $$;

-- ---------------------------------------------------------------- league season
DO $$
DECLARE v_se uuid; w who%ROWTYPE; v_l uuid; v_s seasons; v_m uuid; v_pay uuid;
BEGIN
    SELECT * INTO w FROM who;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-WAIT]', w.sport, w.org, 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 's', 'open', current_date - 90, current_date - 3, 5000, 'CAD') RETURNING * INTO v_s;
    SET LOCAL session_replication_role = replica;
    INSERT INTO season_members (season_id, user_id, status) VALUES (v_s.id, w.players[1], 'enrolled')
    RETURNING id INTO v_m;
    SET LOCAL session_replication_role = DEFAULT;
    INSERT INTO lt_registration_payment (season_id, season_user_id, payer_user_id, organizer_id,
        entry_cents, service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents,
        organizer_amount_cents, payout_timing, status, stripe_payment_intent_id)
    VALUES (v_s.id, v_m, w.players[1], w.org, 5000, 250, 37, 'player_pays', 5287, 5000,
            'hold_until_event_end', 'succeeded', 'pi_wait_season') RETURNING id INTO v_pay;

    ASSERT NOT pg_temp.payable(v_pay), 'open season: nothing is paid';
    INSERT INTO admin (id, role) VALUES (w.staff, 'super_admin');
    PERFORM pg_temp.act_as(w.staff);
    -- One game played, or closing refunds everyone (lt_event_money_rules_test).
    SET LOCAL session_replication_role = replica;
    INSERT INTO sessions (season_id, name, scheduled_at, timezone, status)
    VALUES (v_s.id, 'w', now() - interval '2 days', 'America/Toronto', 'completed') RETURNING id INTO v_se;
    INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, status, winner_team)
    VALUES (v_se, ARRAY[w.players[1]], ARRAY[w.org], 'completed', 'a');
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM season_close(v_s.id, v_s.version);
    DELETE FROM admin WHERE id = w.staff;
    ASSERT (SELECT closed_at FROM seasons WHERE id = v_s.id) = now(), 'closing records the time';
    ASSERT NOT pg_temp.payable(v_pay), 'season: paid out with no wait';
    UPDATE seasons SET closed_at = now() - interval '23 hours 59 minutes' WHERE id = v_s.id;
    ASSERT NOT pg_temp.payable(v_pay), 'season: paid out before 24 hours';
    UPDATE seasons SET closed_at = now() - interval '24 hours' WHERE id = v_s.id;
    ASSERT pg_temp.payable(v_pay), 'season: still not paid after 24 hours';
    UPDATE seasons SET end_date = current_date + 60 WHERE id = v_s.id;
    ASSERT pg_temp.payable(v_pay), 'season closed early: 24 hours after the close, not after the planned end';
    RAISE NOTICE 'PASS season';
END $$;

-- ---------------------------------------------------------------- no way around it for a signed-in person
CREATE TEMP TABLE door ON COMMIT DROP AS SELECT * FROM pg_temp.at_final('direct request');
SELECT tournament_override_score(fin, a, '6-2 6-2') IS NOT NULL AS finished FROM door;
GRANT SELECT ON door TO authenticated;

DO $$
DECLARE w who%ROWTYPE; d door%ROWTYPE; q text; n int; v_who uuid; v_done boolean;
BEGIN
    SELECT * INTO w FROM who; SELECT * INTO d FROM door;
    INSERT INTO admin (id, role) VALUES (w.staff, 'super_admin');
    FOREACH v_who IN ARRAY ARRAY[w.org, w.co, w.staff] LOOP
        FOREACH q IN ARRAY ARRAY[
            format('UPDATE tournaments SET completed_at = now() - interval ''9 days'' WHERE id = %L', d.tid),
            format('UPDATE tournament_matches SET played_at = now() - interval ''9 days'' WHERE id = %L', d.fin),
            format('DELETE FROM leagues_tournaments_audit WHERE entity_id = %L', d.fin),
            format('UPDATE leagues_tournaments_audit SET occurred_at = now() - interval ''9 days'' WHERE entity_id = %L', d.fin),
            'SELECT * FROM lt_release_candidates()',
            format('SELECT lt_claim_payment(%L, ''payout'')', d.pay)]
        LOOP
            PERFORM pg_temp.act_as(v_who);
            SET LOCAL ROLE authenticated;
            BEGIN
                EXECUTE q;
                GET DIAGNOSTICS n = ROW_COUNT;
                v_done := n > 0;
            EXCEPTION WHEN insufficient_privilege THEN v_done := false;
            END;
            RESET ROLE;
            ASSERT NOT v_done, 'accepted from a signed-in person: ' || q;
        END LOOP;
    END LOOP;
    ASSERT NOT pg_temp.payable(d.pay), 'a direct request skipped the wait';
    ASSERT NOT has_function_privilege('authenticated', 'lt_release_candidates()', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'lt_release_candidates()', 'EXECUTE')
       AND has_function_privilege('service_role', 'lt_release_candidates()', 'EXECUTE'), 'server only';
    RAISE NOTICE 'lt_payout_wait_test: all assertions passed';
END $$;

ROLLBACK;
