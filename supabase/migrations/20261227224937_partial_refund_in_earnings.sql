-- An entry refunded in part was in neither count and its price was in no total,
-- while its refund and what the organizer keeps were. It counts as paid: price,
-- refund and net now add up. Same signature, so the grants stay.
CREATE OR REPLACE FUNCTION public.lt_event_earnings(p_tournament_id uuid DEFAULT NULL::uuid, p_season_id uuid DEFAULT NULL::uuid)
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
        COUNT(*) FILTER (WHERE p.status IN ('succeeded', 'partially_refunded'))::integer,
        COUNT(*) FILTER (WHERE p.status = 'pending')::integer,
        COUNT(*) FILTER (WHERE p.status = 'refunded')::integer,
        COALESCE(SUM(p.entry_cents)          FILTER (WHERE p.status IN ('succeeded', 'partially_refunded')), 0)::bigint,
        COALESCE(SUM(p.service_fee_cents)    FILTER (WHERE p.status IN ('succeeded', 'partially_refunded')), 0)::bigint,
        COALESCE(SUM(p.fee_tax_cents)        FILTER (WHERE p.status IN ('succeeded', 'partially_refunded')), 0)::bigint,
        COALESCE(SUM(p.amount_charged_cents) FILTER (WHERE p.status IN ('succeeded', 'partially_refunded')), 0)::bigint,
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
