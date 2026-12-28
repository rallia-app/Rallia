-- A finished private game is shown only to the people who played it. Games of a
-- public tournament or league are stored as private, and stay visible.
CREATE FUNCTION private.may_see_past_game(p_match_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.match m WHERE m.id = p_match_id AND m.visibility = 'public')
      OR EXISTS (SELECT 1 FROM public.match_participant mp
                  WHERE mp.match_id = p_match_id AND mp.player_id = auth.uid() AND mp.status = 'joined')
      OR EXISTS (SELECT 1 FROM public.tournament_matches tm
                   JOIN public.tournaments t ON t.id = tm.tournament_id
                  WHERE tm.match_id = p_match_id AND t.visibility = 'public')
      OR EXISTS (SELECT 1 FROM public.session_matches sm
                   JOIN public.sessions ss ON ss.id = sm.session_id
                   JOIN public.seasons s ON s.id = ss.season_id
                   JOIN public.leagues l ON l.id = s.league_id
                  WHERE sm.match_id = p_match_id AND l.visibility = 'public');
$function$;
REVOKE ALL ON FUNCTION private.may_see_past_game(uuid) FROM PUBLIC, anon, authenticated;

-- Body from 20260627110000, plus the last condition.
CREATE OR REPLACE FUNCTION public.get_player_match_history(p_player_id uuid, p_sport_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 10, p_offset integer DEFAULT 0)
 RETURNS TABLE(match_id uuid, match_date date, start_time time without time zone, sport_id uuid, sport_name text, sport_icon_url text, format text, player_expectation text, location_name text, target_team_number integer, result_id uuid, winning_team integer, team1_score integer, team2_score integer, is_verified boolean, created_by uuid, participants jsonb, sets jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  SELECT
    m.id,
    m.match_date,
    m.start_time,
    m.sport_id,
    s.name::text,
    s.icon_url::text,
    m.format::text,
    m.player_expectation::text,
    COALESCE(f.name, m.location_name)::text,
    tmp.team_number,
    mr.id,
    mr.winning_team,
    mr.team1_score,
    mr.team2_score,
    mr.is_verified,
    m.created_by,
    -- Both teams' participants, shaped exactly as PlayedMatchDetail expects.
    COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id',          mp.id,
          'player_id',   mp.player_id,
          'team_number', mp.team_number,
          'is_host',     mp.is_host,
          'player', jsonb_build_object(
            'id', mp.player_id,
            'profile', jsonb_build_object(
              'first_name',          p.first_name,
              'last_name',           p.last_name,
              'display_name',        p.display_name,
              'profile_picture_url', p.profile_picture_url
            )
          )
        )
        ORDER BY mp.team_number, mp.created_at
      )
      FROM match_participant mp
      JOIN profile p ON p.id = mp.player_id
      WHERE mp.match_id = m.id
        AND mp.status = 'joined'
    ), '[]'::jsonb),
    -- Ordered set list (empty array when no per-set scores were recorded).
    COALESCE((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id',          ms.id,
          'set_number',  ms.set_number,
          'team1_score', ms.team1_score,
          'team2_score', ms.team2_score
        )
        ORDER BY ms.set_number
      )
      FROM match_set ms
      WHERE ms.match_result_id = mr.id
    ), '[]'::jsonb)
  FROM match m
  JOIN match_participant tmp
    ON tmp.match_id = m.id
   AND tmp.player_id = p_player_id
   AND tmp.status = 'joined'
  JOIN match_result mr ON mr.match_id = m.id
  JOIN sport s ON s.id = m.sport_id
  LEFT JOIN facility f ON f.id = m.facility_id
  WHERE mr.is_verified = TRUE
    AND COALESCE(mr.disputed, FALSE) = FALSE
    AND m.cancelled_at IS NULL
    AND COALESCE(m.mutually_cancelled, FALSE) = FALSE
    AND (p_sport_id IS NULL OR m.sport_id = p_sport_id)
    AND private.may_see_past_game(m.id)
  ORDER BY (m.match_date + m.start_time) DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;
GRANT EXECUTE ON FUNCTION public.get_player_match_history(uuid, uuid, integer, integer) TO authenticated;
COMMENT ON FUNCTION public.get_player_match_history(uuid, uuid, integer, integer) IS
  'Past games of a player with a verified, non-disputed score, with players and sets. Private games are returned only to the people who played them; games of public tournaments and leagues to every signed-in player.';

-- The profile totals keep counting every game. For a private game the caller did
-- not play, only its week is given, and its organizer only if it is that player.
CREATE OR REPLACE FUNCTION public.get_player_played_games(p_player_id uuid)
 RETURNS TABLE(match_date date, duration match_duration_enum, custom_duration_minutes integer, created_by uuid)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE WHEN o.open THEN q.match_date ELSE date_trunc('week', q.match_date)::date END,
         m.duration, m.custom_duration_minutes,
         CASE WHEN o.open OR m.created_by = p_player_id THEN m.created_by END
  FROM public.qualifying_played_game q
  JOIN public.match m ON m.id = q.match_id
  CROSS JOIN LATERAL (SELECT private.may_see_past_game(m.id) AS open) o
  WHERE q.player_id = p_player_id;
$function$;
GRANT EXECUTE ON FUNCTION public.get_player_played_games(uuid) TO authenticated;

-- Set scores follow the result they belong to. The policy may already carry
-- this rule under a new name.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'match_set'
                AND policyname = 'Anyone can view match sets') THEN
    ALTER POLICY "Anyone can view match sets" ON public.match_set TO authenticated
      USING (EXISTS (SELECT 1 FROM public.match_result mr WHERE mr.id = match_set.match_result_id));
  END IF;
END $$;
