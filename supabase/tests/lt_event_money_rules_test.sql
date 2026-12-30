-- ============================================
-- Four rules on event money (event_money_rules migration)
--
--   1. A paid tournament with no draw is cancelled 7 days after its start, or
--      after the switch was turned on if later. Never before, never twice.
--   2. A paid season closed with nothing played is cancelled, so it refunds.
--   3. A player who left without a refund takes the place back for free.
--   4. A cancelled event gives back the rest of a partly refunded entry.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_event_money_rules_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 5) x;

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub', u, 'role', 'authenticated')::text END, true);
$$;

CREATE FUNCTION pg_temp.new_tournament(p_start timestamptz, p_status text, p_policy text DEFAULT 'none')
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility,
        max_participants, start_date, end_date, registration_opens_at, registration_closes_at, entry_fee_cents, currency, refund_policy_kind)
    VALUES ('[TEST-RULES]', c.sport, c.p[1], p_status::tournament_status, 'singles', 'open', 'private', 4, p_start,
        p_start + interval '1 day', p_start - interval '9 days', p_start - interval '1 day', 1500, 'CAD', p_policy::refund_policy_kind_enum)
    RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.new_season(p_policy text DEFAULT 'none') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_l uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-RULES]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE WHEN u = c.p[1] THEN 'organizer' ELSE 'member' END)::league_role, 'active' FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency, refund_policy_kind)
    VALUES (v_l, 's', 'open', current_date, current_date + 60, 1500, 'CAD', p_policy::refund_policy_kind_enum) RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

-- A paid entry in the given state.
CREATE FUNCTION pg_temp.entry(p_ev uuid, p_user uuid, p_slot text, p_pay text DEFAULT 'succeeded', p_refunded int DEFAULT 0)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_season boolean; v_slot uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    v_season := EXISTS (SELECT 1 FROM seasons WHERE id = p_ev);
    SET LOCAL session_replication_role = replica;
    IF v_season THEN
        INSERT INTO season_members (season_id, user_id, status) VALUES (p_ev, p_user, p_slot::season_member_status) RETURNING id INTO v_slot;
    ELSE
        INSERT INTO tournament_registrations (tournament_id, user_id, status)
        VALUES (p_ev, p_user, p_slot::registration_status) RETURNING id INTO v_slot;
    END IF;
    INSERT INTO lt_registration_payment (tournament_registration_id, season_user_id, season_id, payer_user_id, organizer_id,
        entry_cents, service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents,
        payout_timing, status, refund_amount_cents, stripe_payment_intent_id)
    VALUES (CASE WHEN NOT v_season THEN v_slot END, CASE WHEN v_season THEN v_slot END, CASE WHEN v_season THEN p_ev END,
        p_user, c.p[1], 1500, 75, 11, 'player_pays', 1586, 1500, 'hold_until_event_end', p_pay::lt_payment_status_enum,
        p_refunded, 'pi_rules_' || gen_random_uuid()) RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.owed(p_pay uuid) RETURNS int LANGUAGE sql AS $$
    SELECT entry_cents FROM lt_cancel_refund_candidates() WHERE payment_id = p_pay;
$$;

-- ------------------------------------------------------------ 1. no draw
DO $$
DECLARE c ctx%ROWTYPE; v_due uuid; v_early uuid; v_paid uuid; v_n int;
BEGIN
    SELECT * INTO c FROM ctx;
    -- Whatever this database already holds must not count.
    SET LOCAL session_replication_role = replica;
    UPDATE tournaments SET status = 'archived' WHERE status = 'registration_closed';
    SET LOCAL session_replication_role = DEFAULT;
    v_due   := pg_temp.new_tournament(now() - interval '7 days', 'registration_closed');
    v_early := pg_temp.new_tournament(now() - interval '6 days 23 hours', 'registration_closed');
    v_paid  := pg_temp.entry(v_due, c.p[2], 'registered');

    ASSERT (SELECT enabled FROM feature_switch WHERE key = 'cancel_undrawn_tournaments'), 'the switch exists and is on';
    UPDATE feature_switch SET updated_at = now() - interval '6 days' WHERE key = 'cancel_undrawn_tournaments';
    ASSERT lt_cancel_undrawn_tournaments() = 0, 'stuck before the release: 7 days from the release';
    UPDATE feature_switch SET updated_at = now() - interval '30 days', enabled = false WHERE key = 'cancel_undrawn_tournaments';
    ASSERT lt_cancel_undrawn_tournaments() = 0, 'switch off: nothing';
    UPDATE feature_switch SET enabled = true WHERE key = 'cancel_undrawn_tournaments';

    -- The organizer moved the start.
    UPDATE tournaments SET start_date = now() - interval '1 day', end_date = now() WHERE id = v_due;
    ASSERT lt_cancel_undrawn_tournaments() = 0, 'a moved start counts from the new start';
    UPDATE tournaments SET start_date = now() - interval '7 days' WHERE id = v_due;

    v_n := lt_cancel_undrawn_tournaments();
    ASSERT v_n = 1, format('one tournament cancelled, got %s', v_n);
    ASSERT (SELECT status FROM tournaments WHERE id = v_due) = 'cancelled', 'cancelled';
    ASSERT (SELECT status FROM tournaments WHERE id = v_early) = 'registration_closed', 'a day early: untouched';
    ASSERT lt_cancel_undrawn_tournaments() = 0, 'the second run does nothing';
    ASSERT pg_temp.owed(v_paid) = 1500, 'the whole entry is owed back, the service fee is not';
    ASSERT EXISTS (SELECT 1 FROM notification WHERE user_id = c.p[2] AND target_id = v_due
                    AND type = 'tournament_cancelled' AND body ~ '15[.,]00'), 'the player is told the amount';
    ASSERT EXISTS (SELECT 1 FROM notification WHERE user_id = c.p[1] AND target_id = v_due
                    AND type = 'tournament_cancelled' AND body ~ '15[.,]00'), 'the organizer is told the amount';
END $$;

-- ------------------------------------------------------------ 2. nothing played
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_paid uuid; v_left uuid; v_se uuid; v_pv record; v_row seasons;
BEGIN
    SELECT * INTO c FROM ctx;
    v_s := pg_temp.new_season();
    v_paid := pg_temp.entry(v_s, c.p[2], 'enrolled');
    v_left := pg_temp.entry(v_s, c.p[3], 'withdrawn', 'partially_refunded', 500);
    PERFORM pg_temp.act_as(c.p[1]);
    SELECT * INTO v_pv FROM season_close_preview(v_s);
    ASSERT v_pv.will_refund AND v_pv.paid_count = 2 AND v_pv.card_cents = 2500, format('preview %s', v_pv);
    v_row := season_close(v_s, 1);
    ASSERT v_row.status = 'cancelled', 'closing an unplayed paid season cancels it';
    ASSERT pg_temp.owed(v_paid) = 1500 AND pg_temp.owed(v_left) = 1500, 'both are owed the whole entry in total';
    ASSERT NOT EXISTS (SELECT 1 FROM lt_release_candidates() r WHERE r.payment_id IN (v_paid, v_left)), 'the organizer is not paid';
    ASSERT (SELECT count(*) FROM notification WHERE target_id = v_s AND type = 'season_cancelled'
             AND user_id IN (c.p[1], c.p[2], c.p[3])) = 3, 'organizer and both players are told';

    -- One game played: closes as before.
    v_s := pg_temp.new_season();
    v_paid := pg_temp.entry(v_s, c.p[2], 'enrolled');
    INSERT INTO sessions (season_id, name, scheduled_at, timezone, status)
    VALUES (v_s, 'w', now() - interval '2 days', 'America/Toronto', 'completed') RETURNING id INTO v_se;
    SET LOCAL session_replication_role = replica;
    INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, status, winner_team)
    VALUES (v_se, ARRAY[c.p[2]], ARRAY[c.p[3]], 'completed', 'a');
    SET LOCAL session_replication_role = DEFAULT;
    ASSERT NOT (SELECT will_refund FROM season_close_preview(v_s)), 'one game: no refund announced';
    ASSERT (season_close(v_s, 1)).status = 'closed', 'one game: the season closes';
    ASSERT pg_temp.owed(v_paid) IS NULL, 'one game: nobody is refunded';

    PERFORM pg_temp.act_as(c.p[2]);
    BEGIN
        PERFORM * FROM season_close_preview(v_s);
        RAISE EXCEPTION 'a player can read the money of the season';
    EXCEPTION WHEN raise_exception THEN
        ASSERT SQLERRM = 'NOT_ORGANIZER', SQLERRM;
    END;
    PERFORM pg_temp.act_as(NULL);
END $$;

-- ------------------------------------------------------------ 3. back after leaving
DO $$
DECLARE c ctx%ROWTYPE; v_ev uuid; v_paid uuid; v_slot uuid; v record; v_total int; v_season boolean;
BEGIN
    SELECT * INTO c FROM ctx;
    FOREACH v_season IN ARRAY ARRAY[false, true] LOOP
        v_ev := CASE WHEN v_season THEN pg_temp.new_season() ELSE pg_temp.new_tournament(now() + interval '9 days', 'registration_open') END;
        v_paid := pg_temp.entry(v_ev, c.p[2], 'withdrawn');
        SELECT COALESCE(season_user_id, tournament_registration_id) INTO v_slot FROM lt_registration_payment WHERE id = v_paid;
        PERFORM pg_temp.act_as(c.p[2]);
        IF v_season THEN
            SELECT total_cents INTO v_total FROM season_fee_quote(v_ev);
            SELECT * INTO v FROM season_begin_paid_enrollment(v_ev);
            ASSERT (SELECT status FROM season_members WHERE id = v_slot) = 'enrolled', 'season: seated again';
        ELSE
            SELECT total_cents INTO v_total FROM tournament_fee_quote(v_ev);
            SELECT * INTO v FROM tournament_begin_paid_registration(v_ev, NULL, (SELECT max(version) FROM lt_participation_terms));
            ASSERT (SELECT status FROM tournament_registrations WHERE id = v_slot) = 'registered', 'tournament: seated again';
        END IF;
        ASSERT v_total = 0 AND v.payment_id = v_paid AND v.amount_charged_cents = 0, format('no second charge: %s', v);
        ASSERT (SELECT count(*) FROM lt_registration_payment WHERE COALESCE(season_user_id, tournament_registration_id) = v_slot) = 1, 'one payment';

        -- A refund was granted, even if it has not reached Stripe: the price is due again.
        PERFORM pg_temp.act_as(NULL);
        v_paid := pg_temp.entry(v_ev, c.p[3], 'withdrawn');
        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        SELECT (CASE WHEN v_season THEN 'membership' ELSE 'registration' END)::audit_scope, COALESCE(season_user_id, tournament_registration_id),
               'withdraw_refund', c.p[3], jsonb_build_object('payment_id', v_paid, 'refundable_entry_cents', 1500)
          FROM lt_registration_payment WHERE id = v_paid;
        IF NOT v_season THEN
            -- A private event: without a paid entry, coming back takes an invitation.
            PERFORM pg_temp.act_as(c.p[3]);
            BEGIN
                PERFORM * FROM tournament_begin_paid_registration(v_ev, NULL, (SELECT max(version) FROM lt_participation_terms));
                RAISE EXCEPTION 'back in a private event without an invitation';
            EXCEPTION WHEN raise_exception THEN
                ASSERT SQLERRM = 'PAID_REG_MODE_UNSUPPORTED', SQLERRM;
            END;
            PERFORM pg_temp.act_as(NULL);
            SET LOCAL session_replication_role = replica;
            UPDATE tournaments SET visibility = 'public' WHERE id = v_ev;
            SET LOCAL session_replication_role = DEFAULT;
        END IF;
        PERFORM pg_temp.act_as(c.p[3]);
        IF v_season THEN SELECT * INTO v FROM season_begin_paid_enrollment(v_ev);
        ELSE SELECT * INTO v FROM tournament_begin_paid_registration(v_ev, NULL, (SELECT max(version) FROM lt_participation_terms)); END IF;
        ASSERT v.payment_id <> v_paid AND v.amount_charged_cents > 1500, 'refund granted: pays again';
        PERFORM pg_temp.act_as(NULL);
    END LOOP;
END $$;

-- ------------------------------------------------------------ 4. cancelled after a partial refund
DO $$
DECLARE c ctx%ROWTYPE; v_ev uuid; v_part uuid; v_full uuid; v_lost uuid; v_open uuid; v_pv record;
BEGIN
    SELECT * INTO c FROM ctx;
    v_ev := pg_temp.new_tournament(now() + interval '9 days', 'registration_open', 'full');
    v_part := pg_temp.entry(v_ev, c.p[2], 'withdrawn', 'partially_refunded', 750);
    v_full := pg_temp.entry(v_ev, c.p[3], 'withdrawn', 'refunded', 1500);
    v_lost := pg_temp.entry(v_ev, c.p[4], 'withdrawn', 'partially_refunded', 750);
    UPDATE lt_registration_payment SET dispute_status = 'lost' WHERE id = v_lost;
    ASSERT pg_temp.owed(v_part) IS NULL, 'event still on: the partial refund stands';

    PERFORM pg_temp.act_as(c.p[1]);
    SELECT * INTO v_pv FROM lt_cancel_refund_preview(v_ev);
    ASSERT v_pv.paid_count = 1 AND v_pv.card_cents = 750, format('preview counts what is left: %s', v_pv);
    PERFORM tournament_cancel(v_ev, NULL, 1);
    ASSERT pg_temp.owed(v_part) = 1500, 'total owed is the whole entry, so the job sends the rest';
    ASSERT pg_temp.owed(v_full) IS NULL, 'already whole: nothing';
    ASSERT pg_temp.owed(v_lost) = 750, 'taken back by the bank: nothing more';
    ASSERT lt_claim_payment(v_part, 'cancel_refund'), 'the job may take it';
    ASSERT NOT lt_claim_payment(v_part, 'cancel_refund'), 'only once at a time';
    BEGIN
        PERFORM tournament_archive(v_ev, 2);
        RAISE EXCEPTION 'archived with money still owed';
    EXCEPTION WHEN raise_exception THEN
        ASSERT SQLERRM = 'SETTLEMENT_PENDING', SQLERRM;
    END;
    PERFORM pg_temp.act_as(NULL);
END $$;

-- ------------------------------------------------------------ rights
DO $$
BEGIN
    ASSERT NOT has_function_privilege('authenticated', 'public.lt_cancel_undrawn_tournaments()', 'EXECUTE'), 'the job is server only';
    ASSERT NOT has_function_privilege('anon', 'public.season_close_preview(uuid)', 'EXECUTE'), 'guests cannot read the preview';
    ASSERT has_function_privilege('authenticated', 'public.season_close_preview(uuid)', 'EXECUTE'), 'organizers can';
END $$;

ROLLBACK;

\echo lt_event_money_rules_test: OK
