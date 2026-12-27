-- ============================================
-- The organizer is paid 24 hours after the event really finished
-- ============================================

-- The one rule for every paid event. A missing date is ignored, so an event with
-- no recorded finish is still paid 24 hours after its planned end.
CREATE FUNCTION private.event_payout_due_at(p_planned_end timestamptz, p_finished_at timestamptz)
 RETURNS timestamptz
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    SELECT GREATEST(p_planned_end, p_finished_at) + interval '24 hours';
$function$;

-- Undoing the final counts as unfinished: from the undo, then from the new result.
CREATE FUNCTION private.tournament_finished_at(t public.tournaments)
 RETURNS timestamptz
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    SELECT GREATEST(t.completed_at, max(GREATEST(a.occurred_at, m.played_at)))
      FROM public.tournament_matches m
      JOIN public.leagues_tournaments_audit a
        ON a.scope = 'tournament_match' AND a.entity_id = m.id AND a.action = 'restore'
     WHERE m.tournament_id = t.id
       AND m.bracket_side = 'main'
       AND m.next_match_id IS NULL
       AND a.occurred_at >= t.completed_at;
$function$;

REVOKE ALL ON FUNCTION private.event_payout_due_at(timestamptz, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.tournament_finished_at(public.tournaments) FROM PUBLIC, anon, authenticated;

-- Finishing again after a reopening is a new finish. Leaving the archive is not.
CREATE OR REPLACE FUNCTION public.tournaments_set_completed_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
    IF NEW.status = 'completed'
       AND OLD.status IS DISTINCT FROM 'completed'
       AND (NEW.completed_at IS NULL
            OR (OLD.status <> 'archived' AND NEW.completed_at IS NOT DISTINCT FROM OLD.completed_at)) THEN
        NEW.completed_at := now();
    END IF;
    RETURN NEW;
END;
$function$;

-- Same as 20261224202841, except that due_at now decides what is payable.
CREATE OR REPLACE FUNCTION public.lt_release_candidates()
 RETURNS TABLE(payment_id uuid, stripe_charge_id text, organizer_id uuid, organizer_amount_cents integer, currency character varying, organizer_stripe_account_id text, organizer_onboarded boolean, stripe_payment_intent_id text, refund_amount_cents integer, event_id uuid, event_name text, due_at timestamptz)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH finished AS (
        SELECT p.id, p.stripe_charge_id, p.organizer_id, public.lt_unpaid_share_cents(p) AS share_cents, p.currency,
               psa.stripe_account_id, COALESCE(psa.onboarding_completed, false) AS onboarded,
               p.stripe_payment_intent_id, p.refund_amount_cents, t.id AS event_id, t.name::text AS event_name,
               private.event_payout_due_at(t.end_date, private.tournament_finished_at(t)) AS due_at
          FROM lt_registration_payment p
          JOIN tournament_registrations r ON r.id = p.tournament_registration_id
          JOIN tournaments t ON t.id = r.tournament_id
          LEFT JOIN player_stripe_account psa ON psa.player_id = p.organizer_id
         WHERE public.lt_unpaid_share_cents(p) > 0
           AND t.status = 'completed'
           AND (r.status <> 'disqualified' OR r.forfeited_at IS NOT NULL)
        UNION ALL
        -- Season leg: a season ends when it is closed, whatever its planned end.
        -- Removed (disqualified) members are refunded, not paid out.
        SELECT p.id, p.stripe_charge_id, p.organizer_id, public.lt_unpaid_share_cents(p), p.currency,
               psa.stripe_account_id, COALESCE(psa.onboarding_completed, false),
               p.stripe_payment_intent_id, p.refund_amount_cents, s.id, l.name || ' · ' || s.name,
               private.event_payout_due_at(NULL, s.closed_at)
          FROM lt_registration_payment p
          JOIN season_members sm ON sm.id = p.season_user_id
          JOIN seasons s ON s.id = p.season_id
          JOIN leagues l ON l.id = s.league_id
          LEFT JOIN player_stripe_account psa ON psa.player_id = p.organizer_id
         WHERE public.lt_unpaid_share_cents(p) > 0
           AND s.status = 'closed'
           AND sm.status <> 'disqualified'
    )
    SELECT * FROM finished f WHERE f.due_at <= now();
$function$;

REVOKE ALL ON FUNCTION public.lt_release_candidates() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lt_release_candidates() TO service_role;
