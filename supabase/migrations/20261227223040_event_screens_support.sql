-- What the event screens need: the refund total for whoever may cancel, and a
-- former member's view of a season they signed up for (receipt, late refund).

CREATE OR REPLACE FUNCTION public.lt_cancel_refund_preview(p_tournament_id uuid)
RETURNS TABLE(paid_count integer, card_cents bigint, credit_cents bigint, currency character varying)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (public.is_tournament_organizer(p_tournament_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    -- Same entries and amounts as the tournament leg of lt_cancel_refund_candidates.
    RETURN QUERY
    SELECT COUNT(*)::integer,
           COALESCE(SUM(public.lt_entry_paid_cents(p)), 0)::bigint,
           COALESCE(SUM(p.credit_applied_cents), 0)::bigint,
           MAX(p.currency)::varchar(3)
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
     WHERE r.tournament_id = p_tournament_id
       AND p.status = 'succeeded'
       AND p.entry_cents > 0;
END;
$function$;
REVOKE ALL ON FUNCTION public.lt_cancel_refund_preview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lt_cancel_refund_preview(uuid) TO authenticated, service_role;

-- SECURITY DEFINER: season_members' own policy reads seasons, so a direct
-- lookup here would loop.
CREATE OR REPLACE FUNCTION private.has_season_entry(p_season_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
    SELECT EXISTS (SELECT 1 FROM season_members
                    WHERE season_id = p_season_id AND user_id = auth.uid());
$function$;
REVOKE ALL ON FUNCTION private.has_season_entry(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.has_season_entry(uuid) TO anon, authenticated, service_role;

ALTER POLICY seasons_select ON public.seasons USING (
    (SELECT public.is_admin())
    OR public.is_league_organizer(league_id)
    OR public.is_active_league_member(league_id)
    OR EXISTS (
        SELECT 1 FROM leagues l
         WHERE l.id = seasons.league_id AND l.visibility = 'public'::tournament_visibility
    )
    OR private.has_season_entry(id)
);
