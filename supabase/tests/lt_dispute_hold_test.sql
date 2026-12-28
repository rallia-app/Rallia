-- ============================================
-- An open card dispute holds that entry's money (hold_disputed_payouts migration)
--
-- A lost dispute is never paid and never refunded a second time, a closed one is
-- paid as usual, and the organizer's summary adds up in every case.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_dispute_hold_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (org uuid, p uuid[], tid uuid) ON COMMIT DROP;
CREATE TEMP TABLE e (k text PRIMARY KEY, id uuid) ON COMMIT DROP;

DO $$
DECLARE v_sport uuid; v_p uuid[]; v_t uuid; v_r uuid; v_id uuid; r record;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO v_p FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 7) s;
    ASSERT array_length(v_p, 1) = 7, 'need 7 active non-admin tennis players';
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility,
                             max_participants, start_date, end_date, registration_opens_at, registration_closes_at,
                             completed_at, entry_fee_cents, currency)
    VALUES ('[TEST-DISPUTE]', v_sport, v_p[1], 'completed', 'singles', 'open', 'private', 8,
            now() - interval '9 days', now() - interval '8 days', now() - interval '20 days',
            now() - interval '10 days', now() - interval '7 days', 5000, 'CAD') RETURNING id INTO v_t;
    INSERT INTO ctx VALUES (v_p[1], v_p[2:7], v_t);
    FOR r IN SELECT * FROM (VALUES (1, 'clean', NULL, 'succeeded', 0, NULL), (2, 'open', 'open', 'succeeded', 0, NULL),
                                   (3, 'cleared', 'cleared', 'succeeded', 0, NULL), (4, 'lost', 'lost', 'succeeded', 0, NULL),
                                   (5, 'open_partial', 'open', 'partially_refunded', 2000, NULL),
                                   (6, 'lost_paid', 'lost', 'succeeded', 0, 'po_1')) v(n, k, d, st, refund, payout)
    LOOP
        INSERT INTO tournament_registrations (tournament_id, user_id, status)
        VALUES (v_t, v_p[r.n + 1], 'registered') RETURNING id INTO v_r;
        INSERT INTO lt_registration_payment (tournament_registration_id, payer_user_id, organizer_id, entry_cents,
            service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents, payout_timing,
            status, refund_amount_cents, dispute_status, stripe_payout_id, released_at, stripe_payment_intent_id)
        VALUES (v_r, v_p[r.n + 1], v_p[1], 5000, 250, 37, 'player_pays', 5287, 5000, 'hold_until_event_end',
            r.st::lt_payment_status_enum, r.refund, r.d, r.payout, CASE WHEN r.payout IS NOT NULL THEN now() END,
            'pi_dispute_' || r.k) RETURNING id INTO v_id;
        INSERT INTO e VALUES (r.k, v_id);
    END LOOP;
    SET LOCAL session_replication_role = DEFAULT;
END $$;

DO $$
DECLARE c ctx%ROWTYPE; s record; v text[]; b boolean; f text;
BEGIN
    SELECT * INTO c FROM ctx;
    -- Open entries stay on the list: the job asks Stripe again before each payout.
    SELECT array_agg(e.k ORDER BY e.k) INTO v FROM lt_release_candidates() x JOIN e ON e.id = x.payment_id;
    ASSERT v = ARRAY['clean', 'cleared', 'open', 'open_partial'], 'candidates: ' || v::text;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', c.org)::text, true);
    SELECT * INTO s FROM lt_event_earnings(p_tournament_id => c.tid);
    ASSERT s.net_to_organizer_cents = 4 * 5000 + 3000, 'net: ' || s.net_to_organizer_cents;
    ASSERT s.held_cents = 5000 + 3000, 'held: ' || s.held_cents;
    ASSERT s.dispute_lost_cents = 5000, 'lost: ' || s.dispute_lost_cents;
    ASSERT s.net_to_organizer_cents + s.dispute_lost_cents + 2000 = 6 * 5000, 'every entry is accounted for';

    -- Late payouts are reported, an entry held on purpose is not.
    ASSERT (SELECT detail LIKE 'Entries: 2. Total: 100.00 CAD%' FROM lt_money_watchlist()
             WHERE key LIKE 'payout_blocked:' || c.tid || '%'), 'only the 2 entries that should have left are blocked';

    SELECT x.owed_back INTO b FROM lt_payments_by_intent(ARRAY['pi_dispute_lost']) x;
    ASSERT NOT b, 'a finished event owes no refund';
    ASSERT (SELECT share_cents FROM lt_payments_by_intent(ARRAY['pi_dispute_lost'])) = 5000, 'share at stake';

    -- The event is called off: the bank already gave the lost one back.
    SET LOCAL session_replication_role = replica;
    UPDATE tournaments SET status = 'cancelled' WHERE id = c.tid;
    SET LOCAL session_replication_role = DEFAULT;
    ASSERT (SELECT entry_cents FROM lt_cancel_refund_candidates() x JOIN e ON e.id = x.payment_id WHERE e.k = 'lost') = 0,
        'nothing more goes to the card after a lost dispute';
    ASSERT (SELECT entry_cents FROM lt_cancel_refund_candidates() x JOIN e ON e.id = x.payment_id WHERE e.k = 'open') = 5000,
        'an open dispute does not cancel the refund';
    ASSERT (SELECT owed_back FROM lt_payments_by_intent(ARRAY['pi_dispute_open'])), 'now a refund is owed';

    -- Server functions stay server functions.
    FOREACH f IN ARRAY ARRAY['lt_unpaid_share_cents(public.lt_registration_payment)', 'lt_cancel_refund_candidates()',
                             'lt_payments_by_intent(text[])', 'lt_money_watchlist()', 'lt_release_candidates()'] LOOP
        ASSERT NOT has_function_privilege('authenticated', 'public.' || f, 'EXECUTE')
           AND NOT has_function_privilege('anon', 'public.' || f, 'EXECUTE')
           AND has_function_privilege('service_role', 'public.' || f, 'EXECUTE'), f;
    END LOOP;
    ASSERT has_function_privilege('authenticated', 'public.lt_event_earnings(uuid, uuid)', 'EXECUTE')
       AND NOT has_function_privilege('anon', 'public.lt_event_earnings(uuid, uuid)', 'EXECUTE'), 'earnings grants';
END $$;

ROLLBACK;
\echo 'lt_dispute_hold_test: all assertions passed'
