-- ============================================
-- Money summary: an entry refunded in part counts as paid, and price, refund and
-- net add up to the cent (tournament and season, fee paid by either side).
--
--   psql "$(npx supabase status -o json | jq -r .DB_URL)" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_event_earnings_partial_refund_test.sql
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

DO $$
DECLARE v_p uuid[]; v_sport uuid; v_t uuid; v_l uuid; v_s uuid; v_r uuid; v_m uuid; r record;
        i int; v_season boolean; v_payer text; v_charged int; v_org_part int; v_kept int;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_p FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 4) s;
    ASSERT array_length(v_p, 1) = 4, 'need 4 active tennis players';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[1]::text, 'role', 'authenticated')::text, true);

    FOREACH v_season IN ARRAY ARRAY[false, true] LOOP
    FOREACH v_payer IN ARRAY ARRAY['player_pays', 'organizer_absorbs'] LOOP
        v_charged  := CASE v_payer WHEN 'player_pays' THEN 1586 ELSE 1500 END;
        v_org_part := CASE v_payer WHEN 'player_pays' THEN 1500 ELSE 1414 END;
        SET LOCAL session_replication_role = replica;
        IF v_season THEN
            INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
            VALUES ('earn', v_sport, v_p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
            INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
            VALUES (v_l, 's', 'open', current_date, current_date + 9, 1500, 'CAD') RETURNING id INTO v_s;
            v_t := NULL;
        ELSE
            INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, max_participants,
                                     start_date, end_date, entry_fee_cents, currency)
            VALUES ('earn', v_sport, v_p[1], 'registration_open', 'singles', 8,
                    now() + interval '7 days', now() + interval '8 days', 1500, 'CAD') RETURNING id INTO v_t;
            v_s := NULL;
        END IF;
        -- 2 stays, 3 left with half, 4 left with everything
        FOR i IN 2..4 LOOP
            v_r := NULL; v_m := NULL;
            IF v_season THEN
                INSERT INTO season_members (season_id, user_id, status)
                VALUES (v_s, v_p[i], CASE i WHEN 2 THEN 'enrolled' ELSE 'withdrawn' END::season_member_status) RETURNING id INTO v_m;
            ELSE
                INSERT INTO tournament_registrations (tournament_id, user_id, status)
                VALUES (v_t, v_p[i], CASE i WHEN 2 THEN 'registered' ELSE 'withdrawn' END::registration_status) RETURNING id INTO v_r;
            END IF;
            INSERT INTO lt_registration_payment (tournament_registration_id, season_id, season_user_id,
                payer_user_id, organizer_id, entry_cents, service_fee_cents, fee_tax_cents, fee_payer,
                amount_charged_cents, organizer_amount_cents, currency, payout_timing, status, refund_amount_cents)
            VALUES (v_r, v_s, v_m, v_p[i], v_p[1], 1500, 75, 11, v_payer::fee_payer_enum, v_charged, v_org_part,
                    'CAD', 'hold_until_event_end',
                    (CASE i WHEN 2 THEN 'succeeded' WHEN 3 THEN 'partially_refunded' ELSE 'refunded' END)::lt_payment_status_enum,
                    CASE i WHEN 2 THEN 0 WHEN 3 THEN 750 ELSE 1500 END);
        END LOOP;
        SET LOCAL session_replication_role = origin;

        SELECT * INTO r FROM lt_event_earnings(v_t, v_s);
        v_kept := 2 * v_org_part - 750;
        ASSERT (r.paid_count, r.refunded_count) = (2, 1), 'counts: ' || r::text;
        ASSERT (r.entry_cents, r.service_fee_cents, r.fee_tax_cents, r.charged_cents)
             = (3000, 150, 22, 2 * v_charged), 'totals: ' || r::text;
        ASSERT (r.refunded_cents, r.net_to_organizer_cents) = (2250, v_kept), 'refund and net: ' || r::text;
        ASSERT r.entry_cents - (r.refunded_cents - 1500)
             - CASE v_payer WHEN 'player_pays' THEN 0 ELSE r.service_fee_cents + r.fee_tax_cents END
             = r.net_to_organizer_cents, 'price - refund - fee = net';
    END LOOP;
    END LOOP;
END $$;

ROLLBACK;
