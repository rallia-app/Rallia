-- What removing a player from a season gives back, for the organizer's confirmation.
-- Same rows and amounts as the season removed-player leg of lt_cancel_refund_candidates.
CREATE OR REPLACE FUNCTION public.season_removal_refund_preview(p_season_id uuid, p_user_id uuid)
 RETURNS TABLE(card_cents bigint, credit_cents bigint, currency character varying)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (public.is_admin() OR EXISTS (
        SELECT 1 FROM seasons s WHERE s.id = p_season_id AND public.is_league_organizer(s.league_id)
    )) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    RETURN QUERY
    SELECT COALESCE(sum(public.lt_card_back_cents(p)), 0)::bigint,
           COALESCE(sum(public.lt_credit_back_cents(p)), 0)::bigint,
           max(p.currency)::varchar(3)
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
     WHERE sm.season_id = p_season_id
       AND sm.user_id = p_user_id
       AND sm.status IN ('enrolled', 'pending')
       AND p.status = 'succeeded'
       AND p.stripe_payout_id IS NULL;
END;
$function$;

REVOKE ALL ON FUNCTION public.season_removal_refund_preview(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.season_removal_refund_preview(uuid, uuid) TO authenticated, service_role;
