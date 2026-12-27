-- ============================================
-- A withdrawal gives the credit back too (partial_refund_returns_credit migration)
--
-- For each refund rule and each mix of card and credit: the card part and the
-- credit part add up to the policy share of the entry, the service fee stays,
-- and the balance of the player rises by exactly the credit part.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_credit_refund_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (org uuid, player uuid, sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT p[1], p[2], s FROM (
    SELECT array_agg(player_id ORDER BY player_id) AS p, min(sport_id::text)::uuid AS s FROM (
        SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
         WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
         ORDER BY ps.player_id LIMIT 2) x) y;

CREATE FUNCTION pg_temp.balance(p uuid) RETURNS int LANGUAGE sql AS $$
    SELECT (COALESCE(sum(c.amount_cents - (SELECT COALESCE(sum(r.amount_cents), 0) FROM player_credit_redemption r
                                            WHERE r.credit_id = c.id AND r.status <> 'released')), 0))::int
      FROM player_credit c WHERE c.player_id = p AND (c.expires_at IS NULL OR c.expires_at > now());
$$;

-- One paid entry of its own event, paid with the given credits, then withdrawn.
-- Returns card refund, credit given back, balance change, and the final status.
CREATE FUNCTION pg_temp.run(p_kind text, p_policy text, p_bps int, p_card int, p_credits int[],
                            p_payer text DEFAULT 'player_pays', p_cutoff timestamptz DEFAULT NULL)
RETURNS TABLE(card int, credit int, gained int, status text, rows_kept int) LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_ev uuid; v_l uuid; v_slot uuid; v_pay uuid; v_credit uuid; v_sum int := 0;
        v_fee int := 287; v_before int; v_after int; v_plan record; a int; i int := 0;
BEGIN
    SELECT * INTO c FROM ctx;
    SELECT COALESCE(sum(x), 0) INTO v_sum FROM unnest(p_credits) x;
    SET LOCAL session_replication_role = replica;
    IF p_kind = 'tournament' THEN
        INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility,
            max_participants, start_date, end_date, registration_opens_at, registration_closes_at,
            entry_fee_cents, currency, refund_policy_kind, refund_partial_bps, refund_cutoff_at)
        VALUES ('[TEST-CREDIT]', c.sport, c.org, 'registration_open', 'singles', 'open', 'private', 8,
            now() + interval '7 days', now() + interval '8 days', now() - interval '1 day', now() + interval '5 days',
            1500, 'CAD', p_policy::refund_policy_kind_enum, p_bps, p_cutoff) RETURNING id INTO v_ev;
        INSERT INTO tournament_registrations (tournament_id, user_id, status)
        VALUES (v_ev, c.player, 'registered') RETURNING id INTO v_slot;
    ELSE
        INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
        VALUES ('[TEST-CREDIT]', c.sport, c.org, 'active', 'open', 'private') RETURNING id INTO v_l;
        INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency,
            refund_policy_kind, refund_partial_bps, refund_cutoff_at)
        VALUES (v_l, 's', 'open', current_date + 7, current_date + 60, 1500, 'CAD',
            p_policy::refund_policy_kind_enum, p_bps, p_cutoff) RETURNING id INTO v_ev;
        INSERT INTO season_members (season_id, user_id, status)
        VALUES (v_ev, c.player, 'enrolled') RETURNING id INTO v_slot;
    END IF;
    INSERT INTO lt_registration_payment (tournament_registration_id, season_user_id, season_id, payer_user_id, organizer_id,
        entry_cents, service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents,
        credit_applied_cents, payout_timing, status, stripe_payment_intent_id)
    VALUES (CASE WHEN p_kind = 'tournament' THEN v_slot END, CASE WHEN p_kind = 'season' THEN v_slot END,
        CASE WHEN p_kind = 'season' THEN v_ev END,
        c.player, c.org, 1500, 250, 37, p_payer::fee_payer_enum, p_card, GREATEST(p_card - v_fee, 0), v_sum,
        'hold_until_event_end', 'succeeded', 'pi_credit_' || gen_random_uuid()) RETURNING id INTO v_pay;
    FOREACH a IN ARRAY p_credits LOOP
        i := i + 1;
        INSERT INTO player_credit (player_id, amount_cents, currency, source, expires_at)
        VALUES (c.player, a, 'CAD', 'test:' || gen_random_uuid(), now() + make_interval(months => i)) RETURNING id INTO v_credit;
        INSERT INTO player_credit_redemption (credit_id, payment_id, amount_cents, status)
        VALUES (v_credit, v_pay, a, 'redeemed');
    END LOOP;
    SET LOCAL session_replication_role = DEFAULT;

    PERFORM set_config('request.jwt.claims', json_build_object('sub', c.player, 'role', 'authenticated')::text, true);
    v_before := pg_temp.balance(c.player);
    IF p_kind = 'tournament' THEN SELECT * INTO v_plan FROM tournament_request_refund(v_slot, 1);
    ELSE SELECT * INTO v_plan FROM season_request_refund(v_slot, 1); END IF;
    card := v_plan.refundable_entry_cents;
    -- What lt-refund-registration records once Stripe accepted the card refund.
    IF card > 0 THEN
        UPDATE lt_registration_payment p SET refund_amount_cents = card, refunded_at = now(),
               status = CASE WHEN card >= v_plan.entry_cents THEN 'refunded' ELSE 'partially_refunded' END::lt_payment_status_enum
         WHERE p.id = v_pay;
    END IF;
    v_after := pg_temp.balance(c.player);
    gained := v_after - v_before;
    SELECT p.credit_refund_cents, p.status::text INTO credit, status FROM lt_registration_payment p WHERE p.id = v_pay;
    SELECT COALESCE(sum(r.amount_cents), 0) INTO rows_kept FROM player_credit_redemption r WHERE r.payment_id = v_pay;
    ASSERT rows_kept = v_sum, 'the credit on record must still add up';
    RETURN NEXT;
END $$;

DO $$
DECLARE k text; r record;
BEGIN
    FOREACH k IN ARRAY ARRAY['tournament', 'season'] LOOP
        -- $15 entry + $2.87 fee. $10 of credit, $7.87 on the card: half of $15 is $7.50.
        SELECT * INTO r FROM pg_temp.run(k, 'partial', 5000, 787, ARRAY[1000]);
        ASSERT (r.card, r.credit, r.gained, r.status) = (250, 500, 500, 'partially_refunded'), k || ' half: ' || r::text;
        -- All on credit ($17.87): half of the entry, never of the fee, and the row is closed.
        SELECT * INTO r FROM pg_temp.run(k, 'partial', 5000, 0, ARRAY[1787]);
        ASSERT (r.card, r.credit, r.gained, r.status) = (0, 750, 750, 'partially_refunded'), k || ' half, all credit: ' || r::text;
        -- Several credits, odd cents: a third of $15.
        SELECT * INTO r FROM pg_temp.run(k, 'partial', 3333, 787, ARRAY[300, 333, 367]);
        ASSERT r.card + r.credit = 500 AND r.gained = r.credit, k || ' third, three credits: ' || r::text;
        -- The organizer absorbs the fee: the entry is the whole $15.
        SELECT * INTO r FROM pg_temp.run(k, 'partial', 5000, 500, ARRAY[1000], 'organizer_absorbs');
        ASSERT r.card + r.credit = 750 AND r.gained = r.credit, k || ' half, fee absorbed: ' || r::text;
        -- Full refund, card and credit, then credit only.
        SELECT * INTO r FROM pg_temp.run(k, 'full', NULL, 787, ARRAY[1000]);
        ASSERT (r.card, r.credit, r.gained, r.status) = (500, 1000, 1000, 'refunded'), k || ' full: ' || r::text;
        SELECT * INTO r FROM pg_temp.run(k, 'full', NULL, 0, ARRAY[1787]);
        ASSERT (r.card, r.credit, r.gained, r.status) = (0, 1787, 1787, 'refunded'), k || ' full, all credit: ' || r::text;
        -- No refund due: nothing comes back, the entry stays paid.
        SELECT * INTO r FROM pg_temp.run(k, 'none', NULL, 787, ARRAY[1000]);
        ASSERT (r.card, r.credit, r.gained, r.status) = (0, 0, 0, 'succeeded'), k || ' none: ' || r::text;
        SELECT * INTO r FROM pg_temp.run(k, 'partial', 5000, 787, ARRAY[1000], 'player_pays', now() - interval '1 hour');
        ASSERT (r.card, r.credit, r.gained, r.status) = (0, 0, 0, 'succeeded'), k || ' after the cutoff: ' || r::text;
        -- No credit used: unchanged.
        SELECT * INTO r FROM pg_temp.run(k, 'partial', 5000, 1787, ARRAY[]::int[]);
        ASSERT (r.card, r.credit, r.gained, r.status) = (750, 0, 0, 'partially_refunded'), k || ' no credit: ' || r::text;
    END LOOP;
END $$;

ROLLBACK;
\echo 'lt_credit_refund_test: all assertions passed'
