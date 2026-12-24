-- ============================================
-- Event money must not get stuck (unstick_event_money migration)
--
-- Late payments are owed back instead of paid out, the rest of a partly refunded
-- entry is paid out, credit never inflates a refund, one job at a time moves the
-- money of an entry, and each problem is e-mailed to the team once.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_stuck_money_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (org uuid, p uuid[], tid uuid, sid uuid) ON COMMIT DROP;

DO $$
DECLARE v_sport uuid; v_p uuid[]; v_t uuid; v_l uuid; v_s uuid;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_p FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 7) s;
    ASSERT array_length(v_p, 1) = 7, 'need 7 active non-admin tennis players';
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode,
                             visibility, max_participants, start_date, end_date,
                             registration_opens_at, registration_closes_at, entry_fee_cents, currency,
                             refund_policy_kind)
    VALUES ('[TEST-STUCK]', v_sport, v_p[1], 'registration_open', 'singles', 'open', 'private', 8,
            now() + interval '7 days', now() + interval '8 days', now() - interval '1 day',
            now() + interval '5 days', 5000, 'CAD', 'full') RETURNING id INTO v_t;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-STUCK]', v_sport, v_p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 's', 'open', current_date - 90, current_date - 30, 5000, 'CAD') RETURNING id INTO v_s;
    INSERT INTO ctx VALUES (v_p[1], v_p[2:7], v_t, v_s);
END $$;

-- One entry of the test tournament with its ledger row; returns the payment id.
CREATE FUNCTION pg_temp.entry(p_n int, p_slot text, p_status text, p_refund int DEFAULT 0,
                              p_charged int DEFAULT 5287, p_org int DEFAULT 5000) RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_r uuid; v_id uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    INSERT INTO tournament_registrations (tournament_id, user_id, status)
    VALUES (c.tid, c.p[p_n], p_slot::registration_status) RETURNING id INTO v_r;
    INSERT INTO lt_registration_payment (tournament_registration_id, payer_user_id, organizer_id,
        entry_cents, service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents,
        organizer_amount_cents, payout_timing, status, refund_amount_cents, stripe_payment_intent_id)
    VALUES (v_r, c.p[p_n], c.org, 5000, 250, 37, 'player_pays', p_charged, p_org,
            'hold_until_event_end', p_status::lt_payment_status_enum, p_refund, 'pi_stuck_' || p_n)
    RETURNING id INTO v_id;
    RETURN v_id;
END $$;

SET LOCAL session_replication_role = replica;
CREATE TEMP TABLE e ON COMMIT DROP AS SELECT
    pg_temp.entry(1, 'withdrawn', 'pending')                         AS late,
    pg_temp.entry(2, 'payment_pending', 'pending')                   AS ontime,
    pg_temp.entry(3, 'withdrawn', 'partially_refunded', 2000)        AS partial,
    pg_temp.entry(4, 'withdrawn', 'partially_refunded', 5000)        AS nothing_left,
    pg_temp.entry(5, 'registered', 'succeeded', 0, 3032, 2745)       AS credited,
    pg_temp.entry(6, 'registered', 'succeeded', 0, 0, 0)             AS all_credit;
SET LOCAL session_replication_role = DEFAULT;

DO $$
DECLARE c ctx%ROWTYPE; e e%ROWTYPE; f record; p lt_registration_payment; n int; v_err text; v_amt int;
BEGIN
    SELECT * INTO c FROM ctx; SELECT * INTO e FROM e;

    -- ---------------------------------------------------- late payment
    SELECT * INTO f FROM lt_finalize_paid_registration(e.late);
    SELECT * INTO p FROM lt_registration_payment WHERE id = e.late;
    ASSERT NOT f.seated AND NOT f.already_seated AND NOT f.ledger_promoted, 'late payment must not seat';
    ASSERT p.status = 'cancelled' AND p.refund_due_at IS NOT NULL, 'late payment must be owed back, got ' || p.status;

    SELECT * INTO f FROM lt_finalize_paid_registration(e.ontime);
    SELECT * INTO p FROM lt_registration_payment WHERE id = e.ontime;
    ASSERT f.seated AND f.ledger_promoted AND p.status = 'succeeded' AND p.refund_due_at IS NULL, 'on-time payment seats';
    SELECT * INTO f FROM lt_finalize_paid_registration(e.ontime);
    ASSERT f.already_seated AND NOT f.ledger_promoted, 're-delivery is harmless';

    -- Withdrew later with no refund due: a re-delivery must not refund them.
    UPDATE tournament_registrations SET status = 'withdrawn' WHERE id = p.tournament_registration_id;
    PERFORM lt_finalize_paid_registration(e.ontime);
    ASSERT (SELECT status = 'succeeded' AND refund_due_at IS NULL FROM lt_registration_payment WHERE id = e.ontime),
        're-delivery after a withdrawal must not create a refund';

    -- ---------------------------------------------------- claims
    ASSERT lt_claim_payment(e.late, 'late_refund'), 'first claim wins';
    ASSERT NOT lt_claim_payment(e.late, 'late_refund'), 'second claim must lose';
    UPDATE lt_registration_payment SET settling_until = now() - interval '1 second' WHERE id = e.late;
    ASSERT NOT lt_claim_payment(e.late, 'payout'), 'a late payment is never paid out';
    ASSERT NOT lt_claim_payment(e.ontime, 'late_refund'), 'a normal payment is never late-refunded';
    ASSERT NOT lt_claim_payment(e.ontime, 'other'), 'unknown action';

    -- ---------------------------------------------------- refund amounts
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c.p[5])::text, true);
    SELECT refundable_entry_cents INTO v_amt FROM tournament_request_refund(
        (SELECT tournament_registration_id FROM lt_registration_payment WHERE id = e.credited), 1);
    ASSERT v_amt = 2745, 'refund is capped to what the card paid for the entry, got ' || v_amt;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c.p[6])::text, true);
    SELECT refundable_entry_cents INTO v_amt FROM tournament_request_refund(
        (SELECT tournament_registration_id FROM lt_registration_payment WHERE id = e.all_credit), 1);
    ASSERT v_amt = 0 AND (SELECT status FROM lt_registration_payment WHERE id = e.all_credit) = 'refunded',
        'an entry fully paid by credit is closed, which returns the credit';

    -- ---------------------------------------------------- earnings
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c.org)::text, true);
    SELECT net_to_organizer_cents INTO n FROM lt_event_earnings(p_tournament_id => c.tid);
    ASSERT n = 5000 + 3000 + 2745, 'earnings count the kept part of a partial refund, got ' || n;
END $$;

-- ---- the event is over ------------------------------------------------------
SET LOCAL session_replication_role = replica;
UPDATE tournaments SET status = 'in_progress', start_date = now() - interval '12 days', end_date = now() - interval '10 days'
 WHERE id = (SELECT tid FROM ctx);
SET LOCAL session_replication_role = DEFAULT;

DO $$
DECLARE c ctx%ROWTYPE;
BEGIN
    SELECT * INTO c FROM ctx;
    ASSERT NOT EXISTS (SELECT 1 FROM lt_release_candidates() WHERE event_id = c.tid), 'nothing is paid before completion';
    ASSERT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE key = 'event_not_closed:' || c.tid AND remind),
        'an event left open is reported';
END $$;

SET LOCAL session_replication_role = replica;
UPDATE tournaments SET status = 'completed', completed_at = now() - interval '9 days' WHERE id = (SELECT tid FROM ctx);
SET LOCAL session_replication_role = DEFAULT;

DO $$
DECLARE c ctx%ROWTYPE; e e%ROWTYPE; v_err text; v_v int; k text; r record;
BEGIN
    SELECT * INTO c FROM ctx; SELECT * INTO e FROM e;
    ASSERT (SELECT organizer_amount_cents FROM lt_release_candidates() WHERE payment_id = e.partial) = 3000,
        'the rest of a partly refunded entry is paid';
    ASSERT NOT EXISTS (SELECT 1 FROM lt_release_candidates() WHERE payment_id IN (e.nothing_left, e.late, e.all_credit)),
        'nothing left, late and refunded entries are never paid';
    ASSERT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE key = 'payout_blocked:' || c.tid || ':false'),
        'a payout blocked for more than 3 days is reported';

    -- Archiving would hide the unpaid rest.
    UPDATE lt_registration_payment SET stripe_payout_id = 'po_x', released_at = now()
     WHERE organizer_id = c.org AND status = 'succeeded';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', c.org)::text, true);
    SELECT version INTO v_v FROM tournaments WHERE id = c.tid;
    BEGIN
        PERFORM tournament_archive(c.tid, v_v);
        ASSERT false, 'archive must wait for the partial payout';
    EXCEPTION WHEN raise_exception THEN
        GET STACKED DIAGNOSTICS v_err = MESSAGE_TEXT;
        ASSERT v_err = 'SETTLEMENT_PENDING', 'archive: ' || v_err;
    END;
    UPDATE lt_registration_payment SET stripe_payout_id = 'po_y', released_at = now() WHERE id = e.partial;
    ASSERT NOT EXISTS (SELECT 1 FROM lt_release_candidates() WHERE payment_id = e.partial), 'paid once only';
    PERFORM tournament_archive(c.tid, v_v);

    -- ---------------------------------------------------- alerts
    DELETE FROM lt_payment_alert;
    PERFORM lt_payment_alert_raise('k', 'x', 't', 'd');
    PERFORM lt_payment_alert_raise('once', 'x', 't', 'd', false);
    ASSERT (SELECT count(*) FROM lt_payment_alerts_claim()) = 2, 'both are new';
    ASSERT (SELECT count(*) FROM lt_payment_alerts_claim()) = 0, 'a second run gets nothing';
    UPDATE lt_payment_alert SET claimed_until = now() - interval '1 second';
    ASSERT (SELECT count(*) FROM lt_payment_alerts_claim()) = 2, 'offered again when the e-mail failed';
    PERFORM lt_payment_alerts_sent(ARRAY['k', 'once']);
    PERFORM lt_payment_alert_raise('k', 'x', 't', 'd2');
    ASSERT (SELECT count(*) FROM lt_payment_alerts_claim()) = 0, 'the same problem is not repeated';
    UPDATE lt_payment_alert SET notified_at = now() - interval '8 days';
    SELECT string_agg(a.key, ',') INTO k FROM lt_payment_alerts_claim() a WHERE a.is_reminder;
    ASSERT k = 'k', 'weekly reminder for open problems only, got ' || COALESCE(k, 'none');
    PERFORM lt_payment_alerts_sent(ARRAY['k']);
    UPDATE lt_payment_alert SET last_seen_at = now() - interval '4 hours' WHERE lt_payment_alert.key = 'k';
    PERFORM lt_payment_alerts_claim();
    ASSERT (SELECT resolved_at IS NOT NULL FROM lt_payment_alert a WHERE a.key = 'k'), 'closed once it is gone';
    PERFORM lt_payment_alert_raise('k', 'x', 't', 'd');
    ASSERT (SELECT count(*) FROM lt_payment_alerts_claim()) = 0, 'back within a day: quiet';
    UPDATE lt_payment_alert SET resolved_at = now() - interval '2 days' WHERE lt_payment_alert.key = 'k';
    PERFORM lt_payment_alert_raise('k', 'x', 't', 'd');
    ASSERT (SELECT count(*) FROM lt_payment_alerts_claim()) = 1, 'back after a day: told again';

    -- ---------------------------------------------------- server only
    FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p
              WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN (
                'lt_entry_paid_cents', 'lt_unpaid_share_cents', 'lt_release_candidates', 'lt_payout_accounts',
                'lt_claim_payment', 'lt_payment_alert_raise', 'lt_payment_alerts_claim', 'lt_payment_alerts_sent',
                'lt_money_watchlist', 'lt_finalize_paid_registration', 'lt_cancel_refund_candidates')
    LOOP
        ASSERT NOT has_function_privilege('anon', r.f, 'EXECUTE')
           AND NOT has_function_privilege('authenticated', r.f, 'EXECUTE')
           AND has_function_privilege('service_role', r.f, 'EXECUTE'), 'server only: ' || r.f;
    END LOOP;
    ASSERT NOT has_table_privilege('authenticated', 'lt_payment_alert', 'SELECT')
       AND NOT has_table_privilege('anon', 'lt_payment_alert', 'SELECT'), 'alerts are server only';
    RAISE NOTICE 'lt_stuck_money_test: all assertions passed';
END $$;

ROLLBACK;
