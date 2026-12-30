-- A private game shared with a group or community is visible to its members until
-- it ends, then only to its players. Games of public events stay visible.
CREATE FUNCTION private.game_is_over(p_date date, p_start time, p_end time, p_timezone text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
  SELECT (p_date + p_end + CASE WHEN p_end < p_start THEN interval '1 day' ELSE interval '0' END)
         AT TIME ZONE COALESCE(p_timezone, 'UTC') <= now()
$function$;
REVOKE ALL ON FUNCTION private.game_is_over(date, time, time, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.game_is_over(date, time, time, text) TO authenticated, service_role;

CREATE FUNCTION private.is_public_event_game(p_match_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.tournament_matches tm
                   JOIN public.tournaments t ON t.id = tm.tournament_id
                  WHERE tm.match_id = p_match_id AND t.visibility = 'public')
      OR EXISTS (SELECT 1 FROM public.session_matches sm
                   JOIN public.sessions ss ON ss.id = sm.session_id
                   JOIN public.seasons s ON s.id = ss.season_id
                   JOIN public.leagues l ON l.id = s.league_id
                  WHERE sm.match_id = p_match_id AND l.visibility = 'public');
$function$;
REVOKE ALL ON FUNCTION private.is_public_event_game(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_public_event_game(uuid) TO authenticated, service_role;

ALTER POLICY match_select_private_in_shared_community ON public.match
  USING (visibility = 'private' AND visible_in_communities = true
         AND public.shares_active_network_of_type(created_by, (SELECT auth.uid()), 'community')
         AND NOT private.is_blocked_with(created_by)
         AND (NOT private.game_is_over(match_date, start_time, end_time, timezone) OR private.is_public_event_game(id)));

ALTER POLICY match_select_private_in_shared_group ON public.match
  USING (visibility = 'private' AND visible_in_groups = true
         AND public.shares_active_network_of_type(created_by, (SELECT auth.uid()), 'player_group')
         AND NOT private.is_blocked_with(created_by)
         AND (NOT private.game_is_over(match_date, start_time, end_time, timezone) OR private.is_public_event_game(id)));

-- Body from 20261227181720, plus the last condition.
CREATE OR REPLACE FUNCTION public.is_network_shared_match(p_match_id uuid, p_viewer uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.match m
        WHERE m.id = p_match_id
          AND m.visibility = 'private'
          AND NOT EXISTS (SELECT 1 FROM public.player_block b
                           WHERE (b.player_id = m.created_by AND b.blocked_player_id = p_viewer)
                              OR (b.player_id = p_viewer AND b.blocked_player_id = m.created_by))
          AND (
                (m.visible_in_communities
                 AND public.shares_active_network_of_type(m.created_by, p_viewer, 'community'))
             OR (m.visible_in_groups
                 AND public.shares_active_network_of_type(m.created_by, p_viewer, 'player_group'))
              )
          AND (NOT private.game_is_over(m.match_date, m.start_time, m.end_time, m.timezone)
               OR private.is_public_event_game(m.id))
    );
$function$;
