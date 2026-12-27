-- ============================================
-- Support for the event screens: the refund total for whoever may cancel a
-- tournament, and a former member's view of a season they signed up for.
--
--   psql "$(npx supabase status -o json | jq -r .DB_URL)" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/event_screens_support_test.sql
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.as_player(p uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', json_build_object('sub', p::text, 'role', 'authenticated')::text, true);
$$;

-- 1. Organizer and co-organizer see the total, nobody else; it equals what the
--    refund job will send.
DO $$
DECLARE v_p uuid[]; v_sport uuid; v_t uuid := gen_random_uuid(); v_r uuid; r record; i int;
        v_card bigint; v_msg text;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_p FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 7) s;
    ASSERT array_length(v_p, 1) = 7, 'need 7 active tennis players';

    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (id, name, sport_id, organizer_id, status, entry_format, registration_mode, visibility,
                             max_participants, start_date, end_date, registration_opens_at, registration_closes_at,
                             entry_fee_cents, currency, refund_policy_kind)
    VALUES (v_t, 'cancel preview', v_sport, v_p[1], 'registration_open', 'singles', 'open', 'private',
            8, now() + interval '7 days', now() + interval '8 days', now() - interval '1 day', now() + interval '5 days',
            1500, 'CAD', 'full');
    INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (v_t, v_p[2], v_p[1]);
    -- card only; card and credit; credit only; still paying; already refunded
    FOR i IN 3..7 LOOP
        INSERT INTO tournament_registrations (tournament_id, user_id, status)
        VALUES (v_t, v_p[i], 'registered') RETURNING id INTO v_r;
        INSERT INTO lt_registration_payment (tournament_registration_id, payer_user_id, organizer_id, entry_cents,
            service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents,
            credit_applied_cents, currency, payout_timing, status)
        VALUES (v_r, v_p[i], v_p[1], 1500, 75, 11, 'player_pays',
                CASE i WHEN 4 THEN 1086 WHEN 5 THEN 0 ELSE 1586 END,
                CASE i WHEN 4 THEN 1000 WHEN 5 THEN 0 ELSE 1500 END,
                CASE i WHEN 4 THEN 500 WHEN 5 THEN 1586 ELSE 0 END, 'CAD', 'hold_until_event_end',
                (CASE i WHEN 6 THEN 'pending' WHEN 7 THEN 'refunded' ELSE 'succeeded' END)::lt_payment_status_enum);
    END LOOP;
    SET LOCAL session_replication_role = origin;

    FOR i IN 1..2 LOOP
        PERFORM pg_temp.as_player(v_p[i]);
        SELECT * INTO r FROM lt_cancel_refund_preview(v_t);
        ASSERT (r.paid_count, r.card_cents, r.credit_cents, r.currency) = (3, 2500, 2086, 'CAD'), 'got ' || r::text;
    END LOOP;

    UPDATE tournaments SET status = 'cancelled' WHERE id = v_t;
    SELECT sum(c.entry_cents) INTO v_card FROM lt_cancel_refund_candidates() c
      JOIN lt_registration_payment p ON p.id = c.payment_id
      JOIN tournament_registrations tr ON tr.id = p.tournament_registration_id WHERE tr.tournament_id = v_t;
    ASSERT v_card = r.card_cents, 'the job must send what was announced, got ' || v_card;

    PERFORM pg_temp.as_player(v_p[3]);
    BEGIN
        PERFORM lt_cancel_refund_preview(v_t);
        RAISE EXCEPTION 'a player must be refused';
    EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'NOT_ORGANIZER', SQLERRM; END;
    ASSERT NOT has_function_privilege('anon', 'public.lt_cancel_refund_preview(uuid)', 'execute'), 'not for guests';
    RAISE NOTICE 'ok 1 refund total for whoever cancels';
END $$;

-- 2. A private league: someone who left still sees the season they were in, and
--    only that one.
DO $$
DECLARE v_p uuid[]; v_sport uuid; v_l uuid; v_mine uuid; v_other uuid; n int;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_p FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 3) s;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('private one', v_sport, v_p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status) VALUES (v_l, v_p[2], 'member', 'inactive');
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 'mine', 'closed', current_date, current_date + 9, 1500, 'CAD') RETURNING id INTO v_mine;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 'other', 'open', current_date, current_date + 9, 1500, 'CAD') RETURNING id INTO v_other;
    INSERT INTO season_members (season_id, user_id, status) VALUES (v_mine, v_p[2], 'enrolled');
    SET LOCAL session_replication_role = origin;

    PERFORM pg_temp.as_player(v_p[2]);
    SET LOCAL ROLE authenticated;
    ASSERT (SELECT array_agg(id) = ARRAY[v_mine] FROM seasons WHERE league_id = v_l), 'their own season only';
    SELECT count(*) INTO n FROM season_members WHERE season_id = v_mine;
    ASSERT n = 1, 'and their own entry';
    RESET ROLE;
    PERFORM pg_temp.as_player(v_p[3]);
    SET LOCAL ROLE authenticated;
    ASSERT NOT EXISTS (SELECT 1 FROM seasons WHERE league_id = v_l), 'a stranger sees nothing';
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', '{}', true);
    SET LOCAL ROLE anon;
    ASSERT NOT EXISTS (SELECT 1 FROM seasons WHERE league_id = v_l), 'nor a guest';
    RESET ROLE;
    RAISE NOTICE 'ok 2 former member sees their season';
END $$;

ROLLBACK;
