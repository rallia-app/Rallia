-- ============================================
-- An open card dispute holds that entry's money, a lost one is not paid
-- ============================================

ALTER TABLE public.lt_registration_payment
    ADD COLUMN dispute_status text
        CONSTRAINT lt_registration_payment_dispute_status_chk
        CHECK (dispute_status IN ('open', 'cleared', 'lost'));
COMMENT ON COLUMN public.lt_registration_payment.dispute_status IS
    'Card dispute on this payment, read from Stripe by lt-settle-event-payments. NULL = never disputed.';

-- Same as 20261224202841, except that a lost dispute leaves nothing to pay.
CREATE OR REPLACE FUNCTION public.lt_unpaid_share_cents(p public.lt_registration_payment)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN p.stripe_payout_id IS NOT NULL OR p.refund_due_at IS NOT NULL OR p.dispute_status = 'lost' THEN 0
        WHEN p.status = 'succeeded' THEN p.organizer_amount_cents
        WHEN p.status = 'partially_refunded'
            THEN GREATEST(p.organizer_amount_cents - p.refund_amount_cents, 0)
        ELSE 0 END;
$function$;

-- Same as 20261224202841, except that after a lost dispute the bank already gave
-- the card part back: only the credit is left to return.
CREATE OR REPLACE FUNCTION public.lt_cancel_refund_candidates()
 RETURNS TABLE(payment_id uuid, stripe_payment_intent_id text, stripe_charge_id text, entry_cents integer, currency character varying, payout_timing payout_timing_enum, released_transfer_id text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    -- Tournament leg: the organizer called the whole event off.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN 0 ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND t.status = 'cancelled'
    UNION ALL
    -- Tournament removed-player leg. forfeited_at excludes the mid-pool exit:
    -- that player had their window, so the entry stays with the event.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN 0 ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND r.status = 'disqualified'
       AND r.forfeited_at IS NULL
       AND t.status <> 'cancelled'
    UNION ALL
    -- Season cancel leg.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN 0 ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND s.status = 'cancelled'
    UNION ALL
    -- Season removed-player leg. payout_id IS NULL keeps an already-settled entry
    -- (removed after the season closed and paid out) from being clawed back.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN 0 ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND sm.status = 'disqualified'
       AND p.stripe_payout_id IS NULL
       AND s.status <> 'cancelled';   -- cancel leg already covers these
$function$;

-- What the settle job needs to know about the payments behind Stripe objects.
CREATE FUNCTION public.lt_payments_by_intent(p_intents text[])
 RETURNS TABLE(id uuid, stripe_payment_intent_id text, dispute_status text, stripe_payout_id text, share_cents integer, owed_back boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT p.id, p.stripe_payment_intent_id, p.dispute_status, p.stripe_payout_id,
           -- The share at stake, whatever the dispute decided so far.
           public.lt_unpaid_share_cents(jsonb_populate_record(p, '{"dispute_status": null}')),
           p.id IN (SELECT c.payment_id FROM lt_cancel_refund_candidates() c)
      FROM lt_registration_payment p
     WHERE p.stripe_payment_intent_id = ANY (p_intents);
$function$;

-- Same as 20261224202841, plus the money on hold and the money lost to a dispute.
DROP FUNCTION public.lt_event_earnings(uuid, uuid);
CREATE FUNCTION public.lt_event_earnings(p_tournament_id uuid DEFAULT NULL::uuid, p_season_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(paid_count integer, pending_count integer, refunded_count integer, entry_cents bigint, service_fee_cents bigint, fee_tax_cents bigint, charged_cents bigint, refunded_cents bigint, net_to_organizer_cents bigint, released_count integer, currency character varying, held_cents bigint, dispute_lost_cents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_org uuid;
BEGIN
    IF (p_tournament_id IS NULL) = (p_season_id IS NULL) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ONE_EVENT_ID_REQUIRED';
    END IF;

    IF p_tournament_id IS NOT NULL THEN
        SELECT t.organizer_id INTO v_org FROM tournaments t WHERE t.id = p_tournament_id;
        IF v_org IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
        END IF;
    ELSE
        SELECT l.organizer_id INTO v_org
          FROM seasons s JOIN leagues l ON l.id = s.league_id
         WHERE s.id = p_season_id;
        IF v_org IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
        END IF;
    END IF;

    -- The money view is the organizer's (or an admin's). Participants have
    -- their own RLS-scoped ledger rows; this aggregate is not for them.
    IF v_org IS DISTINCT FROM auth.uid() AND NOT public.is_admin() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    RETURN QUERY
    SELECT
        COUNT(*) FILTER (WHERE p.status = 'succeeded')::integer,
        COUNT(*) FILTER (WHERE p.status = 'pending')::integer,
        COUNT(*) FILTER (WHERE p.status = 'refunded')::integer,
        COALESCE(SUM(p.entry_cents)          FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.service_fee_cents)    FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.fee_tax_cents)        FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.amount_charged_cents) FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.refund_amount_cents), 0)::bigint,
        COALESCE(SUM(GREATEST(p.organizer_amount_cents - p.refund_amount_cents, 0))
                 FILTER (WHERE p.status IN ('succeeded', 'partially_refunded') AND NOT x.lost), 0)::bigint,
        COUNT(*) FILTER (WHERE p.released_at IS NOT NULL)::integer,
        MAX(p.currency)::varchar(3),
        COALESCE(SUM(public.lt_unpaid_share_cents(p)) FILTER (WHERE p.dispute_status = 'open'), 0)::bigint,
        COALESCE(SUM(GREATEST(p.organizer_amount_cents - p.refund_amount_cents, 0))
                 FILTER (WHERE p.status IN ('succeeded', 'partially_refunded') AND x.lost), 0)::bigint
    FROM lt_registration_payment p
    -- Lost after the payout: the organizer keeps the money, so it still counts.
    CROSS JOIN LATERAL (SELECT COALESCE(p.dispute_status = 'lost', false) AND p.stripe_payout_id IS NULL AS lost) x
    LEFT JOIN tournament_registrations r ON r.id = p.tournament_registration_id
    WHERE (p_tournament_id IS NOT NULL AND r.tournament_id = p_tournament_id)
       OR (p_season_id IS NOT NULL AND p.season_id = p_season_id);
END;
$function$;

-- Same as 20261224202841, except that an entry held by a dispute is not "blocked".
CREATE OR REPLACE FUNCTION public.lt_money_watchlist()
 RETURNS TABLE(key text, kind text, title text, detail text, remind boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH unpaid AS (
        SELECT p.*, public.lt_unpaid_share_cents(p) AS share_cents
          FROM lt_registration_payment p
         WHERE public.lt_unpaid_share_cents(p) > 0
    )
    SELECT 'payout_blocked:' || c.event_id || ':' || c.organizer_onboarded,
           'payout_blocked',
           'Organizer not paid for more than 3 days: ' || c.event_name,
           format('Entries: %s. Total: %s %s, due since %s. ',
                  count(*), to_char(sum(c.organizer_amount_cents) / 100.0, 'FM999999990.00'),
                  c.currency, to_char(min(c.due_at), 'YYYY-MM-DD'))
           || CASE WHEN c.organizer_onboarded
                   THEN 'The payout has not gone through yet. Check the organizer''s balance in Stripe.'
                   ELSE 'The organizer''s payment account is not complete. Ask them to finish it in the app.'
              END,
           true
      FROM lt_release_candidates() c
      JOIN lt_registration_payment d ON d.id = c.payment_id
     WHERE c.due_at < now() - interval '3 days'
       -- Held on purpose: the dispute has its own alert.
       AND d.dispute_status IS DISTINCT FROM 'open'
     GROUP BY c.event_id, c.event_name, c.organizer_onboarded, c.currency
    UNION ALL
    SELECT 'event_not_closed:' || t.id, 'event_not_closed',
           CASE WHEN t.status = 'archived' THEN 'Tournament archived with unpaid money: '
                ELSE 'Tournament over but never completed: ' END || t.name,
           format('Entries: %s. Total: %s %s, waiting for the organizer. Planned end: %s. '
                  || CASE WHEN t.status = 'archived' THEN 'Unarchive the tournament to release it.'
                          ELSE 'They are paid only once the tournament is completed.' END,
                  count(*), to_char(sum(u.share_cents) / 100.0, 'FM999999990.00'), u.currency,
                  to_char(t.end_date, 'YYYY-MM-DD')),
           true
      FROM unpaid u
      JOIN tournament_registrations r ON r.id = u.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE t.end_date < now() - interval '7 days'
       AND (t.status IN ('registration_open', 'registration_closed', 'in_progress')
            OR (t.status = 'archived' AND t.cancelled_at IS NULL))
     GROUP BY t.id, t.name, t.status, t.end_date, u.currency
    UNION ALL
    SELECT 'event_not_closed:' || s.id, 'event_not_closed',
           'League season over but never closed: ' || l.name || ' · ' || s.name,
           format('Entries: %s. Total: %s %s, waiting for the organizer. Planned end: %s. They are paid only once the season is closed.',
                  count(*), to_char(sum(u.share_cents) / 100.0, 'FM999999990.00'), u.currency,
                  to_char(s.end_date, 'YYYY-MM-DD')),
           true
      FROM unpaid u
      JOIN seasons s ON s.id = u.season_id
      JOIN leagues l ON l.id = s.league_id
     WHERE s.status = 'open' AND s.end_date < current_date - 7
     GROUP BY s.id, s.name, l.name, s.end_date, u.currency
    UNION ALL
    -- Kept part of a partial refund, then the whole event was called off.
    SELECT 'cancelled_leftover:' || u.id, 'cancelled_leftover',
           'Cancelled event, part of an entry still with the organizer: ' || COALESCE(t.name, l.name || ' · ' || s.name),
           format('The player withdrew with a partial refund before the event was cancelled. %s %s stays in the organizer''s Stripe balance and nothing pays it out or returns it. Payment %s.',
                  to_char(u.share_cents / 100.0, 'FM999999990.00'), u.currency, u.id),
           false
      FROM unpaid u
      LEFT JOIN tournament_registrations r ON r.id = u.tournament_registration_id
      LEFT JOIN tournaments t ON t.id = r.tournament_id
      LEFT JOIN seasons s ON s.id = u.season_id
      LEFT JOIN leagues l ON l.id = s.league_id
     WHERE u.status = 'partially_refunded' AND (t.status = 'cancelled' OR s.status = 'cancelled')
    UNION ALL
    -- The refund job reports its own failures; this covers the job not running.
    SELECT 'late_refund:' || p.id, 'late_refund',
           'Player charged without a place, not refunded yet',
           format('%s %s owed back since %s. Payment %s, Stripe %s.',
                  to_char(p.amount_charged_cents / 100.0, 'FM999999990.00'), p.currency,
                  to_char(p.refund_due_at, 'YYYY-MM-DD HH24:MI') || ' UTC', p.id, p.stripe_payment_intent_id),
           true
      FROM lt_registration_payment p
     WHERE p.refund_due_at < now() - interval '1 hour'
       AND p.status IN ('failed', 'cancelled')
       AND NOT EXISTS (SELECT 1 FROM lt_payment_alert a
                        WHERE a.key = 'late_refund:' || p.id
                          AND a.last_seen_at > now() - interval '1 hour');
$function$;

DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['lt_unpaid_share_cents(public.lt_registration_payment)', 'lt_cancel_refund_candidates()',
                             'lt_payments_by_intent(text[])', 'lt_money_watchlist()']
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
    END LOOP;
END $$;
REVOKE ALL ON FUNCTION public.lt_event_earnings(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lt_event_earnings(uuid, uuid) TO authenticated, service_role;
