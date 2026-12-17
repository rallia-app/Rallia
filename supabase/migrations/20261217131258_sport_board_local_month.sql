-- Monthly challenge: "this month" follows the viewer's local time zone (device,
-- then market) instead of America/Toronto, so SF does not flip at 9 PM.
-- Bodies from 20261217115555 (get_sport_leaderboard) and 20261217035736
-- (get_my_sport_rank); changes: p_month defaults to NULL and resolves through
-- sport_board_month. Signatures are unchanged, so existing grants carry over.

CREATE OR REPLACE FUNCTION public.sport_board_month(
  p_viewer_id uuid,
  p_market_id uuid,
  p_at timestamptz DEFAULT now()
)
 RETURNS date
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT date_trunc('month', p_at AT TIME ZONE COALESCE(
    (SELECT public.resolve_timezone(p.timezone, p.market_id) FROM public.player p WHERE p.id = p_viewer_id),
    public.resolve_timezone(NULL, p_market_id)
  ))::date;
$function$;

REVOKE ALL ON FUNCTION public.sport_board_month(uuid, uuid, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sport_board_month(uuid, uuid, timestamptz) TO service_role;

CREATE OR REPLACE FUNCTION public.get_sport_leaderboard(p_sport_id uuid, p_month date DEFAULT NULL::date, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0, p_market_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(rank integer, player_id uuid, display_name text, avatar_url text, games integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH viewer AS (
    SELECT
      COALESCE((SELECT p.market_id FROM public.player p WHERE p.id = auth.uid()), p_market_id) AS market_id,
      COALESCE(date_trunc('month', p_month)::date, public.sport_board_month(auth.uid(), p_market_id)) AS month
  ),
  board AS (
    SELECT (rank() OVER (ORDER BY b.rank))::integer AS rank, b.player_id, b.games
    FROM public.sport_ranked_board(p_sport_id, (SELECT month FROM viewer)) b
    LEFT JOIN public.player pl ON pl.id = b.player_id
    WHERE (SELECT market_id FROM viewer) IS NULL
       OR pl.market_id = (SELECT market_id FROM viewer)
  )
  SELECT
    b.rank,
    b.player_id,
    COALESCE(
      NULLIF(trim(COALESCE(pr.first_name, '') || ' ' || COALESCE(pr.last_name, '')), ''),
      pr.display_name,
      'Player'
    ) AS display_name,
    pr.profile_picture_url AS avatar_url,
    b.games
  FROM board b
  JOIN public.profile pr ON pr.id = b.player_id
  ORDER BY b.games DESC, b.player_id
  LIMIT p_limit OFFSET p_offset;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_sport_rank(p_sport_id uuid, p_month date DEFAULT NULL::date)
 RETURNS TABLE(rank integer, games integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH viewer AS (
    SELECT
      (SELECT p.market_id FROM public.player p WHERE p.id = auth.uid()) AS market_id,
      COALESCE(date_trunc('month', p_month)::date, public.sport_board_month(auth.uid(), NULL)) AS month
  ),
  board AS (
    SELECT (rank() OVER (ORDER BY b.rank))::integer AS rank, b.player_id, b.games
    FROM public.sport_ranked_board(p_sport_id, (SELECT month FROM viewer)) b
    LEFT JOIN public.player pl ON pl.id = b.player_id
    WHERE (SELECT market_id FROM viewer) IS NULL
       OR pl.market_id = (SELECT market_id FROM viewer)
  )
  SELECT b.rank, b.games
  FROM board b
  WHERE b.player_id = auth.uid();
$function$;
