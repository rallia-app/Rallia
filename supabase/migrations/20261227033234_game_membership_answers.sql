-- These two are callable with the public key: with the link of a private game,
-- anyone could try player ids until it says who is in it. The rules that use them
-- only ask about the signed-in person, so that is all they answer now.
CREATE OR REPLACE FUNCTION public.is_match_creator(p_match_id uuid, p_player_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT (p_player_id = auth.uid() OR auth.uid() IS NULL) AND EXISTS (
        SELECT 1 FROM public.match
        WHERE id = p_match_id AND created_by = p_player_id
    );
$function$;

CREATE OR REPLACE FUNCTION public.is_match_participant(p_match_id uuid, p_player_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT (p_player_id = auth.uid() OR auth.uid() IS NULL) AND (EXISTS (
        SELECT 1 FROM public.match_participant
        WHERE match_id = p_match_id AND player_id = p_player_id
          AND status IN ('joined', 'pending', 'requested', 'waitlisted')
    ) OR EXISTS (
        SELECT 1 FROM public.tournament_matches tm
          JOIN public.tournament_registrations r ON r.id IN (tm.player1_registration_id, tm.player2_registration_id)
         WHERE tm.match_id = p_match_id AND p_player_id IN (r.user_id, r.partner_user_id)
    ) OR EXISTS (
        SELECT 1 FROM public.session_matches sm
         WHERE sm.match_id = p_match_id AND p_player_id = ANY (sm.team_a_user_ids || sm.team_b_user_ids)
    ));
$function$;

-- Without a session auth.uid() is null, as it is for the server: guests lose the call.
REVOKE ALL ON FUNCTION public.is_match_creator(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_match_participant(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_match_creator(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_match_participant(uuid, uuid) TO authenticated, service_role;
