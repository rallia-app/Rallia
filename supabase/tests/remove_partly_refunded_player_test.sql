-- ============================================
-- Removing a player whose entry was partly refunded by hand in Stripe
-- (remove_partly_refunded_player migration)
--
--   1. Season and tournament: they can be removed, and get the rest, once.
--   2. Other hand refunds, before or during the job, never add up to more.
--   3. Bank dispute, entry already paid out: same as any removal.
--   4. Left with a partial refund: full price to come back. Removed then, only
--      the new payment goes back.
--   5. Removed from the whole league: same.
--   6. Rights.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/remove_partly_refunded_player_test.sql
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
    VALUES ('[TEST-REST]', c.sport, c.p[1], p_status::tournament_status, 'singles', 'open', 'public', 4, p_start,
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
    VALUES ('[TEST-REST]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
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
        payout_timing, status, refund_amount_cents, stripe_payment_intent_id, created_at)
    VALUES (CASE WHEN NOT v_season THEN v_slot END, CASE WHEN v_season THEN v_slot END, CASE WHEN v_season THEN p_ev END,
        p_user, c.p[1], 1500, 75, 11, 'player_pays', 1586, 1500, 'hold_until_event_end', p_pay::lt_payment_status_enum,
        p_refunded, 'pi_rest_' || gen_random_uuid(), now() - interval '1 day') RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.owed(p_pay uuid) RETURNS int LANGUAGE sql AS $$
    SELECT entry_cents FROM lt_cancel_refund_candidates() WHERE payment_id = p_pay;
$$;

UPDATE profile SET preferred_locale = 'en-US' WHERE id = ANY ((SELECT p FROM ctx)::uuid[]);

CREATE FUNCTION pg_temp.event(p_season boolean) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
    PERFORM pg_temp.act_as(NULL);
    v := CASE WHEN p_season THEN pg_temp.new_season() ELSE pg_temp.new_tournament(now() + interval '9 days', 'registration_open') END;
    RETURN v;
END $$;

-- What the organizer is shown before confirming.
CREATE FUNCTION pg_temp.shown(p_ev uuid, p_user uuid)
RETURNS TABLE(card_cents bigint, credit_cents bigint, refunded_cents bigint, currency varchar) LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.act_as((SELECT p[1] FROM ctx));
    IF EXISTS (SELECT 1 FROM seasons WHERE id = p_ev) THEN
        RETURN QUERY SELECT * FROM season_removal_refund_preview(p_ev, p_user);
    ELSE
        RETURN QUERY SELECT x.* FROM tournament_registrations r, tournament_removal_refund_preview(r.id) x
                      WHERE r.tournament_id = p_ev AND r.user_id = p_user;
    END IF;
END $$;

-- Remove as the organizer; the notice the player gets.
CREATE FUNCTION pg_temp.remove(p_ev uuid, p_user uuid) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_body text; v_n int;
BEGIN
    PERFORM pg_temp.act_as((SELECT p[1] FROM ctx));
    DELETE FROM notification WHERE user_id = p_user;
    PERFORM season_remove_member(id, version) FROM season_members WHERE season_id = p_ev AND user_id = p_user;
    PERFORM tournament_remove_registration(id, version) FROM tournament_registrations WHERE tournament_id = p_ev AND user_id = p_user;
    SELECT count(*), min(body) INTO v_n, v_body FROM notification
     WHERE user_id = p_user AND type IN ('season_member_removed', 'tournament_registration_removed');
    ASSERT v_n = 1, format('one notice, got %s', v_n);
    PERFORM pg_temp.act_as(NULL);
    RETURN v_body;
END $$;

-- What the hourly job writes once Stripe has sent the money.
CREATE FUNCTION pg_temp.job_done(p_pay uuid) RETURNS void LANGUAGE sql AS $$
    UPDATE lt_registration_payment SET status = 'refunded', refund_amount_cents = pg_temp.owed(p_pay), refunded_at = now()
     WHERE id = p_pay;
$$;

-- ------------------------------------------------------------ 1 and 2. the rest, once
DO $$
DECLARE c ctx%ROWTYPE; v_season boolean; v_ev uuid; v_pay uuid; v_body text; v_sh record;
BEGIN
    SELECT * INTO c FROM ctx;
    FOREACH v_season IN ARRAY ARRAY[true, false] LOOP
        v_ev := pg_temp.event(v_season);
        v_pay := pg_temp.entry(v_ev, c.p[2], CASE WHEN v_season THEN 'enrolled' ELSE 'registered' END);
        PERFORM lt_record_outside_refund(v_pay, 500);
        ASSERT (SELECT status = 'partially_refunded' FROM lt_registration_payment WHERE id = v_pay), 'partly refunded, still in';
        ASSERT pg_temp.owed(v_pay) IS NULL, 'still in: nothing is sent';

        SELECT * INTO v_sh FROM pg_temp.shown(v_ev, c.p[2]);
        ASSERT v_sh.card_cents = 1000 AND v_sh.refunded_cents = 500 AND v_sh.currency = 'CAD', format('season %s: shown %s', v_season, v_sh);
        v_body := pg_temp.remove(v_ev, c.p[2]);
        ASSERT v_body ~ '^Refund: .*10\.00' AND v_body !~ '15\.00', format('season %s: the notice names the rest: %s', v_season, v_body);
        -- The job takes the total and subtracts what Stripe says is already back.
        ASSERT pg_temp.owed(v_pay) = 1500, format('season %s: whole entry in total, got %s', v_season, pg_temp.owed(v_pay));
        ASSERT (SELECT count(*) FROM lt_cancel_refund_candidates() WHERE payment_id = v_pay) = 1, 'listed once';
        ASSERT (SELECT card_cents FROM pg_temp.shown(v_ev, c.p[2])) = 0, 'removed: nothing more to announce';
        PERFORM pg_temp.act_as(NULL);

        -- Another hand refund before the job: only what is left changes.
        PERFORM lt_record_outside_refund(v_pay, 700);
        ASSERT pg_temp.owed(v_pay) = 1500 AND (SELECT lt_card_back_cents(p) FROM lt_registration_payment p WHERE id = v_pay) = 800,
            'the total owed never grows';

        ASSERT lt_claim_payment(v_pay, 'cancel_refund'), 'the job takes it';
        ASSERT NOT lt_claim_payment(v_pay, 'cancel_refund'), 'a second run cannot';
        ASSERT NOT EXISTS (SELECT 1 FROM lt_record_outside_refund(v_pay, 900)), 'no other record while the job has it';
        PERFORM pg_temp.job_done(v_pay);
        ASSERT pg_temp.owed(v_pay) IS NULL, 'done: never sent again';
        UPDATE lt_registration_payment SET settling_until = NULL WHERE id = v_pay;
        ASSERT NOT lt_claim_payment(v_pay, 'cancel_refund'), 'nor claimed again';

        -- Finished by hand after the removal: the job has nothing to do.
        v_pay := pg_temp.entry(v_ev, c.p[3], CASE WHEN v_season THEN 'enrolled' ELSE 'registered' END, 'partially_refunded', 500);
        PERFORM pg_temp.remove(v_ev, c.p[3]);
        PERFORM lt_record_outside_refund(v_pay, 1500);
        ASSERT pg_temp.owed(v_pay) IS NULL, 'finished by hand';

        -- Rallia credit in the entry goes back too.
        v_pay := pg_temp.entry(v_ev, c.p[4], CASE WHEN v_season THEN 'enrolled' ELSE 'registered' END, 'partially_refunded', 300);
        UPDATE lt_registration_payment SET credit_applied_cents = 500, amount_charged_cents = 1086 WHERE id = v_pay;
        SELECT * INTO v_sh FROM pg_temp.shown(v_ev, c.p[4]);
        ASSERT v_sh.card_cents = 700 AND v_sh.credit_cents = 500, format('credit: %s', v_sh);
    END LOOP;
END $$;

-- ------------------------------------------------------------ 3. dispute, already paid out
DO $$
DECLARE c ctx%ROWTYPE; v_season boolean; v_ev uuid; v_open uuid; v_lost uuid; v_out uuid; v_body text; v_slot text;
BEGIN
    SELECT * INTO c FROM ctx;
    FOREACH v_season IN ARRAY ARRAY[true, false] LOOP
        v_slot := CASE WHEN v_season THEN 'enrolled' ELSE 'registered' END;
        v_ev := pg_temp.event(v_season);
        v_open := pg_temp.entry(v_ev, c.p[2], v_slot, 'partially_refunded', 500);
        v_lost := pg_temp.entry(v_ev, c.p[3], v_slot, 'partially_refunded', 500);
        UPDATE lt_registration_payment SET dispute_status = 'open' WHERE id = v_open;
        UPDATE lt_registration_payment SET dispute_status = 'lost' WHERE id = v_lost;
        v_body := pg_temp.remove(v_ev, c.p[2]);
        ASSERT v_body !~* 'refund', format('the bank decides, nothing is promised: %s', v_body);
        v_body := pg_temp.remove(v_ev, c.p[3]);
        ASSERT v_body !~* 'refund' AND pg_temp.owed(v_lost) = 500, format('taken back by the bank: nothing more: %s', v_body);
    END LOOP;

    v_ev := pg_temp.event(true);
    v_out := pg_temp.entry(v_ev, c.p[4], 'enrolled', 'partially_refunded', 500);
    UPDATE lt_registration_payment SET stripe_payout_id = 'po_rest', released_at = now() WHERE id = v_out;
    ASSERT (SELECT card_cents FROM pg_temp.shown(v_ev, c.p[4])) = 0, 'organizer already paid: nothing announced';
    v_body := pg_temp.remove(v_ev, c.p[4]);
    ASSERT v_body !~* 'refund' AND pg_temp.owed(v_out) IS NULL, format('organizer already paid: nothing goes back: %s', v_body);
END $$;

-- ------------------------------------------------------------ 4. back after a partial refund
DO $$
DECLARE c ctx%ROWTYPE; v_season boolean; v_ev uuid; v_old uuid; v record; v_body text; v_sh record;
BEGIN
    SELECT * INTO c FROM ctx;
    FOREACH v_season IN ARRAY ARRAY[true, false] LOOP
        v_ev := pg_temp.event(v_season);
        v_old := pg_temp.entry(v_ev, c.p[2], 'withdrawn', 'partially_refunded', 500);
        PERFORM pg_temp.act_as(c.p[2]);
        IF v_season THEN SELECT * INTO v FROM season_begin_paid_enrollment(v_ev, (SELECT max(version) FROM lt_participation_terms));
        ELSE SELECT * INTO v FROM tournament_begin_paid_registration(v_ev, NULL, (SELECT max(version) FROM lt_participation_terms)); END IF;
        ASSERT v.payment_id <> v_old AND v.amount_charged_cents > 1500, format('full price again: %s', v);
        PERFORM pg_temp.act_as(NULL);
        PERFORM lt_finalize_paid_registration(v.payment_id);

        SELECT * INTO v_sh FROM pg_temp.shown(v_ev, c.p[2]);
        ASSERT v_sh.card_cents = 1500 AND v_sh.refunded_cents = 0, format('only the payment for this place: %s', v_sh);
        v_body := pg_temp.remove(v_ev, c.p[2]);
        ASSERT v_body ~ '^Refund: .*15\.00', format('the notice too: %s', v_body);
        ASSERT pg_temp.owed(v.payment_id) = 1500, 'the new payment goes back';
        ASSERT pg_temp.owed(v_old) IS NULL, 'the first refund stands';
        PERFORM pg_temp.job_done(v.payment_id);
        ASSERT pg_temp.owed(v_old) IS NULL, 'and still does once the new one is refunded';
    END LOOP;
END $$;

-- ------------------------------------------------------------ 5. out of the league
DO $$
DECLARE c ctx%ROWTYPE; v_ev uuid; v_pay uuid; v_body text;
BEGIN
    SELECT * INTO c FROM ctx;
    v_ev := pg_temp.event(true);
    v_pay := pg_temp.entry(v_ev, c.p[2], 'enrolled', 'partially_refunded', 500);
    DELETE FROM notification WHERE user_id = c.p[2];
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM league_remove_member(m.id, m.version) FROM league_members m JOIN seasons s ON s.league_id = m.league_id
      WHERE s.id = v_ev AND m.user_id = c.p[2];
    ASSERT (SELECT status = 'disqualified' FROM season_members WHERE season_id = v_ev AND user_id = c.p[2]), 'out of the season too';
    ASSERT pg_temp.owed(v_pay) = 1500, 'and the rest goes back';
    SELECT body INTO v_body FROM notification WHERE user_id = c.p[2] AND type = 'league_member_rejected';
    ASSERT v_body ~ '^Refund: .*10\.00.*removed you from', format('league notice: %s', v_body);
END $$;

-- ------------------------------------------------------------ 6. rights
DO $$
DECLARE c ctx%ROWTYPE; v_ev uuid; v_reg uuid; v_err text; f text;
BEGIN
    SELECT * INTO c FROM ctx;
    v_ev := pg_temp.event(false);
    PERFORM pg_temp.entry(v_ev, c.p[2], 'registered', 'partially_refunded', 500);
    SELECT id INTO v_reg FROM tournament_registrations WHERE tournament_id = v_ev AND user_id = c.p[2];
    PERFORM pg_temp.act_as(c.p[3]);
    BEGIN
        PERFORM * FROM tournament_removal_refund_preview(v_reg);
    EXCEPTION WHEN raise_exception THEN v_err := SQLERRM;
    END;
    ASSERT v_err = 'NOT_ORGANIZER', format('another player reads the amounts: %s', v_err);
    PERFORM pg_temp.act_as(NULL);
    FOREACH f IN ARRAY ARRAY['season_removal_refund_preview(uuid, uuid)', 'tournament_removal_refund_preview(uuid)'] LOOP
        ASSERT NOT has_function_privilege('anon', 'public.' || f, 'EXECUTE'), f || ': no guests';
        ASSERT has_function_privilege('authenticated', 'public.' || f, 'EXECUTE'), f || ': signed-in';
    END LOOP;
    FOREACH f IN ARRAY ARRAY['lt_owed_on_removal(public.lt_registration_payment)', 'lt_refund_text(uuid, uuid[])', 'lt_removal_refund_text(uuid, uuid, uuid)'] LOOP
        ASSERT NOT has_function_privilege('authenticated', 'private.' || f, 'EXECUTE'), f || ': server only';
    END LOOP;
END $$;

ROLLBACK;

\echo remove_partly_refunded_player_test: OK
