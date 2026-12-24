-- ============================================================================
-- Games respect player blocks
--
-- When A blocks B, B could still find A's public games and join them, and A
-- still saw B's. Suggestions, invites and messages already honour player_block
-- in both directions; games did not.
--
--   1. private.blocked_player_ids: both sides of a player's blocks. Lives in
--      `private` with no client grant, so nobody can learn who blocked them.
--   2. match_participant_block_guard: the database refuses any way into a game
--      hosted by the other half of a blocked pair. Players already in keep
--      their seat, and official league / tournament games are exempt.
--   3. Public game lists and counts leave those games out. A guest or a
--      service-role caller has no auth.uid(), so nothing is filtered for them.
--   4. filter_games_by_block: the same rule for the map and the community
--      feed, which read `match` directly.
--
-- Function bodies are copied from their latest migration (named above each)
-- with only the block lines added. Signatures are unchanged, so existing
-- grants are kept.
-- ============================================================================

CREATE OR REPLACE FUNCTION private.blocked_player_ids(p_player_id uuid)
RETURNS uuid[]
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT COALESCE(array_agg(b.other_id), '{}'::uuid[])
  FROM (
    SELECT blocked_player_id AS other_id FROM public.player_block WHERE player_id = p_player_id
    UNION
    SELECT player_id FROM public.player_block WHERE blocked_player_id = p_player_id
  ) b;
$$;

REVOKE ALL ON FUNCTION private.blocked_player_ids(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.match_participant_block_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_host uuid;
BEGIN
    IF NEW.status NOT IN ('pending', 'requested', 'waitlisted', 'joined') THEN
        RETURN NEW;
    END IF;

    -- Only a new way in is checked: a seat already held is never questioned.
    IF TG_OP = 'UPDATE'
       AND NEW.match_id = OLD.match_id
       AND NEW.player_id = OLD.player_id
       AND (OLD.status = NEW.status OR OLD.status = 'joined') THEN
        RETURN NEW;
    END IF;

    SELECT m.created_by INTO v_host FROM public.match m WHERE m.id = NEW.match_id;
    IF v_host IS NULL OR v_host = NEW.player_id THEN
        RETURN NEW;
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.player_block b
         WHERE (b.player_id = v_host AND b.blocked_player_id = NEW.player_id)
            OR (b.player_id = NEW.player_id AND b.blocked_player_id = v_host)
    ) THEN
        RETURN NEW;
    END IF;

    -- The draw, not the players, decides who meets in an official game.
    IF COALESCE(current_setting('rallia.official_game', true), '') = 'on'
       OR EXISTS (SELECT 1 FROM public.tournament_matches tm WHERE tm.match_id = NEW.match_id)
       OR EXISTS (SELECT 1 FROM public.session_matches sm WHERE sm.match_id = NEW.match_id) THEN
        RETURN NEW;
    END IF;

    -- Invitations go out in batches: skip this one, keep the others.
    IF NEW.status = 'pending' THEN
        RETURN NULL;
    END IF;

    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
END;
$$;

COMMENT ON FUNCTION public.match_participant_block_guard() IS
'Refuses a join, request, waitlist entry or accepted invitation when the player and the host have blocked each other (either direction), and silently skips a new invitation. The error never mentions the block.';

DROP TRIGGER IF EXISTS match_participant_block_guard ON public.match_participant;
CREATE TRIGGER match_participant_block_guard
    BEFORE INSERT OR UPDATE OF status, match_id, player_id ON public.match_participant
    FOR EACH ROW EXECUTE FUNCTION public.match_participant_block_guard();

-- search_public_matches (body from 20261217035736_market_scoped_discovery.sql)
CREATE OR REPLACE FUNCTION public.search_public_matches(p_latitude double precision, p_longitude double precision, p_max_distance_km double precision, p_sport_id uuid DEFAULT NULL::uuid, p_search_query text DEFAULT NULL::text, p_format text DEFAULT NULL::text, p_match_type text DEFAULT NULL::text, p_date_range text DEFAULT NULL::text, p_time_of_day text DEFAULT NULL::text, p_skill_level text DEFAULT NULL::text, p_gender text DEFAULT NULL::text, p_cost text DEFAULT NULL::text, p_join_mode text DEFAULT NULL::text, p_duration text DEFAULT NULL::text, p_court_status text DEFAULT NULL::text, p_specific_date date DEFAULT NULL::date, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_user_gender text DEFAULT NULL::text, p_facility_id uuid DEFAULT NULL::uuid, p_match_tier text DEFAULT NULL::text, p_spots_available text DEFAULT NULL::text, p_specific_time time without time zone DEFAULT NULL::time without time zone, p_reputation_tier text DEFAULT NULL::text, p_rating_score_ids uuid[] DEFAULT NULL::uuid[], p_favorites_only boolean DEFAULT false)
 RETURNS TABLE(match_id uuid, distance_meters double precision)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_point extensions.geography;
  v_time_start TIME;
  v_time_end TIME;
  v_has_distance_filter BOOLEAN;
  v_has_facility_filter BOOLEAN;
  v_market UUID;
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  v_point := extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography;
  v_market := public.derive_market_id(v_point);
  v_has_distance_filter := p_max_distance_km IS NOT NULL;
  v_has_facility_filter := p_facility_id IS NOT NULL;

  IF p_specific_time IS NOT NULL THEN
    v_time_start := p_specific_time - INTERVAL '1 hour';
    v_time_end := p_specific_time + INTERVAL '1 hour';
    IF v_time_start < '00:00:00'::TIME THEN
      v_time_start := '00:00:00'::TIME;
    END IF;
    IF v_time_end > '23:59:59'::TIME THEN
      v_time_end := '23:59:59'::TIME;
    END IF;
  ELSIF p_time_of_day = 'morning' THEN
    v_time_start := '06:00:00'::TIME;
    v_time_end := '12:00:00'::TIME;
  ELSIF p_time_of_day = 'afternoon' THEN
    v_time_start := '12:00:00'::TIME;
    v_time_end := '18:00:00'::TIME;
  ELSIF p_time_of_day = 'evening' THEN
    v_time_start := '18:00:00'::TIME;
    v_time_end := '23:59:59'::TIME;
  ELSE
    v_time_start := NULL;
    v_time_end := NULL;
  END IF;

  RETURN QUERY
  WITH match_distances AS (
    SELECT
      m.id,
      CASE
        WHEN m.location_type = 'facility' AND f.location IS NOT NULL AND f.is_active = TRUE THEN
          extensions.ST_Distance(v_point, f.location::extensions.geography)
        WHEN m.location_type = 'custom' AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL THEN
          extensions.ST_Distance(
            v_point,
            extensions.ST_SetSRID(
              extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude),
              4326
            )::extensions.geography
          )
        ELSE NULL
      END AS dist_meters
    FROM match m
    LEFT JOIN facility f ON m.facility_id = f.id AND f.is_active = TRUE
    WHERE
      m.visibility = 'public'
      AND m.cancelled_at IS NULL
      AND m.created_by <> ALL (v_blocked)
      AND (p_sport_id IS NULL OR m.sport_id = p_sport_id)
      AND (NOT v_has_facility_filter OR m.facility_id = p_facility_id)
      AND (v_has_facility_filter OR v_market IS NULL OR m.market_id = v_market)
      AND (
        v_has_facility_filter
        OR NOT v_has_distance_filter
        OR (
          (m.location_type = 'facility' AND f.location IS NOT NULL AND f.is_active = TRUE)
          OR
          (m.location_type = 'custom' AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL)
        )
      )
  ),
  filtered_matches AS (
    SELECT
      m.id,
      md.dist_meters,
      m.match_date,
      m.start_time,
      m.end_time,
      m.timezone,
      m.format,
      m.duration,
      m.player_expectation,
      m.location_type,
      m.location_name,
      m.location_address,
      m.is_court_free,
      m.estimated_cost,
      m.join_mode,
      m.court_status,
      m.created_by,
      m.preferred_opponent_gender,
      m.min_rating_score_id,
      m.notes,
      m.sport_id,
      (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE AS match_local_today
    FROM match m
    INNER JOIN match_distances md ON m.id = md.id
    WHERE
      (
        v_has_facility_filter
        OR NOT v_has_distance_filter
        OR (md.dist_meters IS NOT NULL AND md.dist_meters <= p_max_distance_km * 1000)
      )
      AND (m.match_date + m.start_time) > (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))
      -- Date range filter
      AND (
        CASE
          WHEN p_specific_date IS NOT NULL THEN m.match_date = p_specific_date
          WHEN p_date_range = 'today' THEN m.match_date = (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
          WHEN p_date_range = 'tomorrow' THEN m.match_date = (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE + 1
          WHEN p_date_range = 'week' THEN
            m.match_date >= (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
            AND m.match_date <= (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE + INTERVAL '7 days'
          WHEN p_date_range = 'weekend' THEN
            m.match_date BETWEEN
              ((NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
                + (6 - EXTRACT(DOW FROM (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE))::INT)
              AND
              ((NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
                + (6 - EXTRACT(DOW FROM (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE))::INT
                + 1)
          ELSE m.match_date >= (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
        END
      )
      AND (p_format IS NULL OR m.format::TEXT = p_format)
      AND (
        p_match_type IS NULL
        OR (p_match_type = 'casual' AND m.player_expectation::TEXT IN ('casual', 'both'))
        OR (p_match_type = 'competitive' AND m.player_expectation::TEXT IN ('competitive', 'both'))
      )
      AND (
        v_time_start IS NULL
        OR (m.start_time >= v_time_start AND m.start_time < v_time_end)
      )
      -- Cost filter: per-player cost = estimated_cost / total_spots
      AND (
        p_cost IS NULL
        OR (p_cost = 'free' AND m.is_court_free = TRUE)
        OR (p_cost = 'under_5' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
            AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) < 5)
        OR (p_cost = 'under_10' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
            AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) < 10)
        OR (p_cost = 'under_20' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
            AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) < 20)
        OR (p_cost = '20_plus' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
            AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) >= 20)
      )
      AND (p_join_mode IS NULL OR m.join_mode::TEXT = p_join_mode)
      AND (
        p_duration IS NULL
        OR (p_duration = '30' AND m.duration::TEXT = '30')
        OR (p_duration = '60' AND m.duration::TEXT = '60')
        OR (p_duration = '90' AND m.duration::TEXT = '90')
        OR (p_duration = '120+' AND m.duration::TEXT IN ('120', 'custom'))
      )
      AND (p_court_status IS NULL OR m.court_status::TEXT = p_court_status)
      AND (
        m.preferred_opponent_gender IS NULL
        OR p_user_gender IS NULL
        OR m.preferred_opponent_gender = p_user_gender::gender_enum
      )
      AND (
        p_gender IS NULL
        OR p_gender = 'all'
        OR m.preferred_opponent_gender = p_gender::gender_enum
      )
      -- Reputation filter: filter by match host's reputation tier
      AND (
        p_reputation_tier IS NULL
        OR EXISTS (
          SELECT 1 FROM player_reputation pr
          WHERE pr.player_id = m.created_by
            AND pr.reputation_tier::TEXT = p_reputation_tier
        )
      )
      -- Rating filter: filter by match's min_rating_score_id
      AND (
        p_rating_score_ids IS NULL
        OR m.min_rating_score_id = ANY(p_rating_score_ids)
      )
      -- Favorites filter: games at the caller's favourite courts or hosted by favourite players
      AND (
        NOT COALESCE(p_favorites_only, FALSE)
        OR m.facility_id IN (
          SELECT pff.facility_id FROM player_favorite_facility pff WHERE pff.player_id = auth.uid()
        )
        OR m.created_by IN (
          SELECT pf.favorite_player_id FROM player_favorite pf WHERE pf.player_id = auth.uid()
        )
      )
      -- Search query filter
      AND (
        p_search_query IS NULL OR LENGTH(TRIM(p_search_query)) = 0
        OR NOT EXISTS (
          SELECT 1
          FROM unnest(string_to_array(
            btrim(regexp_replace(p_search_query, '\s+', ' ', 'g')), ' '
          )) AS word
          WHERE word <> ''
          AND NOT (
            extensions.unaccent(COALESCE(m.location_name, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(m.location_address, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(m.notes, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR EXISTS (
              SELECT 1 FROM profile p
              WHERE p.id = m.created_by
              AND extensions.unaccent(COALESCE(p.display_name, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
            )
          )
        )
      )
  ),
  match_counts AS (
    SELECT
      fm.id,
      fm.dist_meters,
      fm.match_date,
      fm.start_time,
      fm.format,
      fm.court_status,
      CASE fm.format
        WHEN 'doubles' THEN 4
        ELSE 2
      END AS total_spots,
      (
        SELECT COUNT(*)
        FROM match_participant mp
        WHERE mp.match_id = fm.id AND mp.status = 'joined'
      ) AS filled_spots,
      CASE WHEN p_sport_id IS NOT NULL THEN (
        SELECT COUNT(*)
        FROM match_participant mp
        JOIN player_reputation pr ON mp.player_id = pr.player_id
        WHERE mp.match_id = fm.id AND mp.status = 'joined'
          AND pr.reputation_score >= 90
          AND EXISTS (
            SELECT 1 FROM player_rating_score prs
            JOIN rating_score rs ON prs.rating_score_id = rs.id
            JOIN rating_system rsys ON rs.rating_system_id = rsys.id
            WHERE prs.player_id = mp.player_id
              AND rsys.sport_id = p_sport_id
              AND prs.badge_status = 'certified'
          )
      ) ELSE 0 END AS coveted_count
    FROM filtered_matches fm
  )
  SELECT
    mc.id AS match_id,
    mc.dist_meters AS distance_meters
  FROM match_counts mc
  WHERE
    (
      p_match_tier IS NULL
      OR (p_match_tier = 'mostWanted'
          AND mc.court_status = 'reserved'
          AND mc.coveted_count >= CASE WHEN mc.format = 'doubles' THEN 2 ELSE 1 END)
      OR (p_match_tier = 'covetedPlayers'
          AND mc.coveted_count >= CASE WHEN mc.format = 'doubles' THEN 2 ELSE 1 END)
      OR (p_match_tier = 'courtBooked'
          AND mc.court_status = 'reserved')
    )
    AND (
      p_spots_available IS NULL
      OR (p_spots_available = '1' AND mc.total_spots - mc.filled_spots = 1)
      OR (p_spots_available = '2' AND mc.total_spots - mc.filled_spots = 2)
      OR (p_spots_available = '3' AND mc.total_spots - mc.filled_spots >= 3)
      -- 'any' means "not full": the only spots predicate that is about
      -- joinability rather than a specific headcount.
      OR (p_spots_available = 'any' AND mc.total_spots - mc.filled_spots >= 1)
    )
  ORDER BY
    mc.match_date ASC,
    mc.start_time ASC,
    COALESCE(mc.dist_meters, 999999999) ASC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

-- search_public_matches_count (body from 20261217035736_market_scoped_discovery.sql)
CREATE OR REPLACE FUNCTION public.search_public_matches_count(p_latitude double precision, p_longitude double precision, p_max_distance_km double precision DEFAULT NULL::double precision, p_sport_id uuid DEFAULT NULL::uuid, p_search_query text DEFAULT NULL::text, p_format text DEFAULT NULL::text, p_match_type text DEFAULT NULL::text, p_date_range text DEFAULT NULL::text, p_time_of_day text DEFAULT NULL::text, p_skill_level text DEFAULT NULL::text, p_gender text DEFAULT NULL::text, p_cost text DEFAULT NULL::text, p_join_mode text DEFAULT NULL::text, p_duration text DEFAULT NULL::text, p_court_status text DEFAULT NULL::text, p_specific_date date DEFAULT NULL::date, p_user_gender text DEFAULT NULL::text, p_facility_id uuid DEFAULT NULL::uuid, p_match_tier text DEFAULT NULL::text, p_spots_available text DEFAULT NULL::text, p_specific_time time without time zone DEFAULT NULL::time without time zone, p_reputation_tier text DEFAULT NULL::text, p_rating_score_ids uuid[] DEFAULT NULL::uuid[], p_favorites_only boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_point extensions.geography;
  v_time_start TIME;
  v_time_end TIME;
  v_has_distance_filter BOOLEAN;
  v_has_facility_filter BOOLEAN;
  v_market UUID;
  v_count INTEGER;
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  v_point := extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography;
  v_market := public.derive_market_id(v_point);
  v_has_distance_filter := p_max_distance_km IS NOT NULL;
  v_has_facility_filter := p_facility_id IS NOT NULL;

  IF p_specific_time IS NOT NULL THEN
    v_time_start := p_specific_time - INTERVAL '1 hour';
    v_time_end := p_specific_time + INTERVAL '1 hour';
    IF v_time_start < '00:00:00'::TIME THEN
      v_time_start := '00:00:00'::TIME;
    END IF;
    IF v_time_end > '23:59:59'::TIME THEN
      v_time_end := '23:59:59'::TIME;
    END IF;
  ELSIF p_time_of_day = 'morning' THEN
    v_time_start := '06:00:00'::TIME;
    v_time_end := '12:00:00'::TIME;
  ELSIF p_time_of_day = 'afternoon' THEN
    v_time_start := '12:00:00'::TIME;
    v_time_end := '18:00:00'::TIME;
  ELSIF p_time_of_day = 'evening' THEN
    v_time_start := '18:00:00'::TIME;
    v_time_end := '23:59:59'::TIME;
  ELSE
    v_time_start := NULL;
    v_time_end := NULL;
  END IF;

  SELECT COUNT(*) INTO v_count
  FROM (
    WITH match_distances AS (
      SELECT
        m.id,
        CASE
          WHEN m.location_type = 'facility' AND f.location IS NOT NULL AND f.is_active = TRUE THEN
            extensions.ST_Distance(v_point, f.location::extensions.geography)
          WHEN m.location_type = 'custom' AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL THEN
            extensions.ST_Distance(
              v_point,
              extensions.ST_SetSRID(
                extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude),
                4326
              )::extensions.geography
            )
          ELSE NULL
        END AS dist_meters
      FROM match m
      LEFT JOIN facility f ON m.facility_id = f.id AND f.is_active = TRUE
      WHERE
        m.visibility = 'public'
        AND m.cancelled_at IS NULL
        AND m.created_by <> ALL (v_blocked)
        AND m.sport_id = p_sport_id
        AND (NOT v_has_facility_filter OR m.facility_id = p_facility_id)
        AND (v_has_facility_filter OR v_market IS NULL OR m.market_id = v_market)
        AND (
          v_has_facility_filter
          OR NOT v_has_distance_filter
          OR (
            (m.location_type = 'facility' AND f.location IS NOT NULL AND f.is_active = TRUE)
            OR
            (m.location_type = 'custom' AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL)
          )
        )
    ),
    filtered_matches AS (
      SELECT
        m.id,
        md.dist_meters,
        m.format,
        m.court_status
      FROM match m
      INNER JOIN match_distances md ON m.id = md.id
      WHERE
        (
          v_has_facility_filter
          OR NOT v_has_distance_filter
          OR (md.dist_meters IS NOT NULL AND md.dist_meters <= p_max_distance_km * 1000)
        )
        AND (m.match_date + m.start_time) > (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))
        AND (
          CASE
            WHEN p_specific_date IS NOT NULL THEN m.match_date = p_specific_date
            WHEN p_date_range = 'today' THEN m.match_date = (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
            WHEN p_date_range = 'tomorrow' THEN m.match_date = (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE + 1
            WHEN p_date_range = 'week' THEN
              m.match_date >= (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
              AND m.match_date <= (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE + INTERVAL '7 days'
            WHEN p_date_range = 'weekend' THEN
              m.match_date BETWEEN
                ((NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
                  + (6 - EXTRACT(DOW FROM (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE))::INT)
                AND
                ((NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
                  + (6 - EXTRACT(DOW FROM (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE))::INT
                  + 1)
            ELSE m.match_date >= (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::DATE
          END
        )
        AND (p_format IS NULL OR m.format::TEXT = p_format)
        AND (
          p_match_type IS NULL
          OR (p_match_type = 'casual' AND m.player_expectation::TEXT IN ('casual', 'both'))
          OR (p_match_type = 'competitive' AND m.player_expectation::TEXT IN ('competitive', 'both'))
        )
        AND (
          v_time_start IS NULL
          OR (m.start_time >= v_time_start AND m.start_time < v_time_end)
        )
        -- Cost filter: per-player cost = estimated_cost / total_spots
        AND (
          p_cost IS NULL
          OR (p_cost = 'free' AND m.is_court_free = TRUE)
          OR (p_cost = 'under_5' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
              AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) < 5)
          OR (p_cost = 'under_10' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
              AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) < 10)
          OR (p_cost = 'under_20' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
              AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) < 20)
          OR (p_cost = '20_plus' AND m.is_court_free = FALSE AND m.estimated_cost IS NOT NULL
              AND (m.estimated_cost / CASE m.format WHEN 'doubles' THEN 4.0 ELSE 2.0 END) >= 20)
        )
        AND (p_join_mode IS NULL OR m.join_mode::TEXT = p_join_mode)
        AND (
          p_duration IS NULL
          OR (p_duration = '30' AND m.duration::TEXT = '30')
          OR (p_duration = '60' AND m.duration::TEXT = '60')
          OR (p_duration = '90' AND m.duration::TEXT = '90')
          OR (p_duration = '120+' AND m.duration::TEXT IN ('120', 'custom'))
        )
        AND (p_court_status IS NULL OR m.court_status::TEXT = p_court_status)
        AND (
          m.preferred_opponent_gender IS NULL
          OR p_user_gender IS NULL
          OR m.preferred_opponent_gender = p_user_gender::gender_enum
        )
        AND (
          p_gender IS NULL
          OR p_gender = 'all'
          OR m.preferred_opponent_gender = p_gender::gender_enum
        )
        -- Reputation filter: filter by match host's reputation tier
        AND (
          p_reputation_tier IS NULL
          OR EXISTS (
            SELECT 1 FROM player_reputation pr
            WHERE pr.player_id = m.created_by
              AND pr.reputation_tier::TEXT = p_reputation_tier
          )
        )
        -- Rating filter: filter by match's min_rating_score_id
        AND (
          p_rating_score_ids IS NULL
          OR m.min_rating_score_id = ANY(p_rating_score_ids)
        )
        -- Favorites filter: games at the caller's favourite courts or hosted by favourite players
        AND (
          NOT COALESCE(p_favorites_only, FALSE)
          OR m.facility_id IN (
            SELECT pff.facility_id FROM player_favorite_facility pff WHERE pff.player_id = auth.uid()
          )
          OR m.created_by IN (
            SELECT pf.favorite_player_id FROM player_favorite pf WHERE pf.player_id = auth.uid()
          )
        )
        -- Search query filter
        AND (
          p_search_query IS NULL OR LENGTH(TRIM(p_search_query)) = 0
          OR NOT EXISTS (
            SELECT 1
            FROM unnest(string_to_array(
              btrim(regexp_replace(p_search_query, '\s+', ' ', 'g')), ' '
            )) AS word
            WHERE word <> ''
            AND NOT (
              extensions.unaccent(COALESCE(m.location_name, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
              OR extensions.unaccent(COALESCE(m.location_address, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
              OR extensions.unaccent(COALESCE(m.notes, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
              OR EXISTS (
                SELECT 1 FROM profile p
                WHERE p.id = m.created_by
                AND extensions.unaccent(COALESCE(p.display_name, '')::text) ILIKE '%' || extensions.unaccent(word) || '%'
              )
            )
          )
        )
    ),
    match_counts AS (
      SELECT
        fm.id,
        fm.format,
        fm.court_status,
        CASE fm.format
          WHEN 'doubles' THEN 4
          ELSE 2
        END AS total_spots,
        (
          SELECT COUNT(*)
          FROM match_participant mp
          WHERE mp.match_id = fm.id AND mp.status = 'joined'
        ) AS filled_spots,
        (
          SELECT COUNT(*)
          FROM match_participant mp
          JOIN player_reputation pr ON mp.player_id = pr.player_id
          WHERE mp.match_id = fm.id AND mp.status = 'joined'
            AND pr.reputation_score >= 90
            AND EXISTS (
              SELECT 1 FROM player_rating_score prs
              JOIN rating_score rs ON prs.rating_score_id = rs.id
              JOIN rating_system rsys ON rs.rating_system_id = rsys.id
              WHERE prs.player_id = mp.player_id
                AND rsys.sport_id = p_sport_id
                AND prs.badge_status = 'certified'
            )
        ) AS coveted_count
      FROM filtered_matches fm
    )
    SELECT mc.id
    FROM match_counts mc
    WHERE
      (
        p_match_tier IS NULL
        OR (p_match_tier = 'mostWanted'
            AND mc.court_status = 'reserved'
            AND mc.coveted_count >= CASE WHEN mc.format = 'doubles' THEN 2 ELSE 1 END)
        OR (p_match_tier = 'covetedPlayers'
            AND mc.coveted_count >= CASE WHEN mc.format = 'doubles' THEN 2 ELSE 1 END)
        OR (p_match_tier = 'courtBooked'
            AND mc.court_status = 'reserved')
      )
      AND (
        p_spots_available IS NULL
        OR (p_spots_available = '1' AND mc.total_spots - mc.filled_spots = 1)
        OR (p_spots_available = '2' AND mc.total_spots - mc.filled_spots = 2)
        OR (p_spots_available = '3' AND mc.total_spots - mc.filled_spots >= 3)
      -- 'any' means "not full": the only spots predicate that is about
      -- joinability rather than a specific headcount.
      OR (p_spots_available = 'any' AND mc.total_spots - mc.filled_spots >= 1)
      )
  ) AS matching_matches;

  RETURN v_count;
END;
$function$;

-- search_matches_nearby (body from 20260306230000_fix_timezone_aware_date_filtering.sql)
CREATE OR REPLACE FUNCTION public.search_matches_nearby(
  p_latitude DOUBLE PRECISION,
  p_longitude DOUBLE PRECISION,
  p_max_distance_km DOUBLE PRECISION,
  p_sport_id UUID,
  p_limit INT DEFAULT 20,
  p_offset INT DEFAULT 0,
  p_user_gender TEXT DEFAULT NULL
)
RETURNS TABLE (
  match_id UUID,
  distance_meters DOUBLE PRECISION
)
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_point extensions.geography;
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  v_point := extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography;

  RETURN QUERY
  WITH match_distances AS (
    SELECT
      m.id,
      CASE
        WHEN m.location_type = 'facility' AND f.location IS NOT NULL THEN
          extensions.ST_Distance(v_point, f.location::extensions.geography)
        WHEN m.location_type = 'custom' AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL THEN
          extensions.ST_Distance(
            v_point,
            extensions.ST_SetSRID(extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude), 4326)::extensions.geography
          )
        ELSE
          NULL
      END AS dist_meters,
      m.match_date,
      m.start_time
    FROM match m
    LEFT JOIN facility f ON m.facility_id = f.id
    WHERE
      m.visibility = 'public'
      AND m.cancelled_at IS NULL
      AND m.created_by <> ALL (v_blocked)
      -- Filter out matches that have already started, timezone-aware:
      -- Combine match_date + start_time into a timestamp interpreted in the match's timezone,
      -- then compare against the current moment.
      AND (m.match_date + m.start_time) > (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))
      AND m.sport_id = p_sport_id
      AND (
        (m.location_type = 'facility' AND f.is_active = TRUE AND f.location IS NOT NULL)
        OR (m.location_type = 'custom' AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL)
      )
      AND (
        (m.location_type = 'facility' AND extensions.ST_Distance(v_point, f.location::extensions.geography) <= p_max_distance_km * 1000)
        OR (m.location_type = 'custom' AND extensions.ST_Distance(
          v_point,
          extensions.ST_SetSRID(extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude), 4326)::extensions.geography
        ) <= p_max_distance_km * 1000)
      )
      AND (
        m.preferred_opponent_gender IS NULL
        OR p_user_gender IS NULL
        OR m.preferred_opponent_gender::text = p_user_gender
      )
  )
  SELECT
    md.id AS match_id,
    md.dist_meters AS distance_meters
  FROM match_distances md
  ORDER BY
    md.match_date ASC,
    md.start_time ASC
  LIMIT p_limit
  OFFSET p_offset;
END;
$$;

-- get_nearby_public_matches (body from 20260609220000_retire_effective_rating_fallback.sql)
CREATE OR REPLACE FUNCTION public.get_nearby_public_matches(p_sport_id uuid, p_latitude double precision, p_longitude double precision, p_max_distance_km double precision, p_user_gender text DEFAULT NULL::text, p_limit integer DEFAULT 5)
 RETURNS TABLE(score numeric, match_payload jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET jit TO 'off'
AS $function$
DECLARE
  v_point extensions.geography;
  v_now   TIMESTAMPTZ := NOW();
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  IF p_sport_id IS NULL OR p_latitude IS NULL OR p_longitude IS NULL THEN
    RETURN;
  END IF;

  v_point :=
    extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography;

  RETURN QUERY
  WITH
  -- ── Per-player effective rating for this sport (cert > self > disputed;
  --    recency tiebreak). Caller-independent — needed only to fill the
  --    sportRating* fields in the JSONB payload. ──────────────────────────
  effective_rating AS (
    SELECT
      prs.player_id,
      rs.value::DOUBLE PRECISION AS rating_value,
      rs.label::TEXT             AS rating_label,
      prs.badge_status           AS badge_status
    FROM player_sport eps
    JOIN player_rating_score prs ON prs.id = eps.active_rating_score_id
    JOIN rating_score rs ON rs.id = prs.rating_score_id
    WHERE eps.sport_id = p_sport_id
  ),

  -- ── Nearby joinable public matches (mirrors search_matches_nearby's
  --    visibility/location/gender filter; future start with a 30-min lead
  --    to match isMatchStillJoinable's default). ─────────────────────────
  candidate_matches AS (
    SELECT
      m.id         AS m_id,
      m.match_date AS m_date,
      extensions.ST_Distance(
        CASE
          WHEN m.location_type = 'facility' AND f.location IS NOT NULL THEN f.location
          WHEN m.location_type = 'custom'
            AND m.custom_latitude IS NOT NULL
            AND m.custom_longitude IS NOT NULL THEN
            extensions.ST_SetSRID(
              extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude), 4326
            )::extensions.geography
          ELSE NULL
        END,
        v_point
      ) AS m_distance_meters,
      (
        (CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END)
        - COALESCE((
            SELECT COUNT(*) FROM match_participant pp
             WHERE pp.match_id = m.id AND pp.status = 'joined'
          ), 0)
      ) AS spots_left
    FROM match m
    LEFT JOIN facility f ON f.id = m.facility_id
    WHERE m.visibility = 'public'
      AND m.cancelled_at IS NULL
      AND m.created_by <> ALL (v_blocked)
      AND m.sport_id    = p_sport_id
      AND (
        CASE
          WHEN m.timezone IS NOT NULL THEN
            timezone(m.timezone, (m.match_date + m.start_time)::timestamp)
          ELSE
            (m.match_date + m.start_time) AT TIME ZONE 'UTC'
        END
      ) > v_now + INTERVAL '30 minutes'
      AND (
        (m.location_type = 'facility' AND f.is_active = TRUE AND f.location IS NOT NULL)
        OR (m.location_type = 'custom'
            AND m.custom_latitude IS NOT NULL
            AND m.custom_longitude IS NOT NULL)
      )
      AND extensions.ST_DWithin(
        CASE
          WHEN m.location_type = 'facility' THEN f.location
          ELSE extensions.ST_SetSRID(
            extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude), 4326
          )::extensions.geography
        END,
        v_point,
        p_max_distance_km * 1000
      )
      AND (
        p_user_gender IS NULL
        OR m.preferred_opponent_gender IS NULL
        OR m.preferred_opponent_gender = p_user_gender::gender_enum
      )
  ),

  -- ── Rank + cap to p_limit BEFORE building the (expensive) JSONB. ────────
  top_matches AS (
    SELECT
      cm.m_id,
      cm.m_distance_meters,
      (
          0.45 * GREATEST(0::numeric,
                   1.0 - cm.m_distance_meters::numeric / NULLIF(p_max_distance_km * 1000, 0))
        + 0.35 * (CASE
                    WHEN cm.m_date <= CURRENT_DATE     THEN 1.00
                    WHEN cm.m_date  = CURRENT_DATE + 1 THEN 0.85
                    WHEN cm.m_date  = CURRENT_DATE + 2 THEN 0.70
                    WHEN cm.m_date  = CURRENT_DATE + 3 THEN 0.55
                    WHEN cm.m_date <= CURRENT_DATE + 7 THEN 0.40
                    ELSE 0.25
                  END)
        + 0.20 * (CASE
                    WHEN cm.spots_left <= 0 THEN 0.10
                    WHEN cm.spots_left  = 1 THEN 1.00
                    WHEN cm.spots_left  = 2 THEN 0.80
                    WHEN cm.spots_left  = 3 THEN 0.60
                    ELSE 0.40
                  END)
      )::DECIMAL(8,4) AS final_score
    FROM candidate_matches cm
    ORDER BY final_score DESC, cm.m_distance_meters ASC NULLS LAST
    LIMIT p_limit
  ),

  -- ── Full MatchWithDetails JSONB (byte-shape mirror of get_just_for_you's
  --    match_payloads builder, which mirrors getMatchWithDetails). The
  --    caller-scoped score fields are null in anon mode. ────────────────────
  match_payloads AS (
    SELECT
      tm.final_score AS score,
      to_jsonb(m.*)
        || jsonb_build_object(
          'distance_meters', tm.m_distance_meters,
          'player_compatibility', NULL::numeric,
          'facility_affinity', NULL::numeric,
          'score_history', NULL::numeric,
          'sport', to_jsonb(sp.*),
          'facility', CASE WHEN f.id IS NULL THEN NULL ELSE to_jsonb(f.*) END,
          'court', CASE WHEN c.id IS NULL THEN NULL ELSE to_jsonb(c.*) END,
          'min_rating_score', CASE WHEN mrs.id IS NULL THEN NULL ELSE to_jsonb(mrs.*) END,
          'created_by_player', (
            SELECT jsonb_build_object(
              'id', cp.id,
              'gender', cp.gender,
              'playing_hand', cp.playing_hand,
              'max_travel_distance', cp.max_travel_distance,
              'notification_match_requests', cp.notification_match_requests,
              'notification_messages', cp.notification_messages,
              'notification_reminders', cp.notification_reminders,
              'privacy_show_age', cp.privacy_show_age,
              'privacy_show_location', cp.privacy_show_location,
              'privacy_show_stats', cp.privacy_show_stats,
              'profile', to_jsonb(cprof.*),
              'player_reputation', CASE WHEN crep.player_id IS NULL THEN NULL
                                        ELSE jsonb_build_object(
                                          'reputation_score', crep.reputation_score,
                                          'total_events', crep.total_events
                                        ) END,
              'sportRatingLabel', cer.rating_label,
              'sportRatingValue', cer.rating_value,
              'sportCertificationStatus', cer.badge_status
            )
            FROM player cp
            LEFT JOIN profile cprof ON cprof.id = cp.id
            LEFT JOIN player_reputation crep ON crep.player_id = cp.id
            LEFT JOIN effective_rating cer ON cer.player_id = cp.id
            WHERE cp.id = m.created_by
          ),
          'participants', COALESCE((
            SELECT jsonb_agg(
              jsonb_build_object(
                'id', mp.id,
                'match_id', mp.match_id,
                'player_id', mp.player_id,
                'status', mp.status,
                'is_host', mp.is_host,
                'score', mp.score,
                'team_number', mp.team_number,
                'feedback_completed', mp.feedback_completed,
                'has_paid', mp.has_paid,
                'payment_intent_id', mp.payment_intent_id,
                'checked_in_at', mp.checked_in_at,
                'joined_at', mp.joined_at,
                'created_at', mp.created_at,
                'updated_at', mp.updated_at,
                'player', jsonb_build_object(
                  'id', pp.id,
                  'gender', pp.gender,
                  'playing_hand', pp.playing_hand,
                  'max_travel_distance', pp.max_travel_distance,
                  'notification_match_requests', pp.notification_match_requests,
                  'notification_messages', pp.notification_messages,
                  'notification_reminders', pp.notification_reminders,
                  'privacy_show_age', pp.privacy_show_age,
                  'privacy_show_location', pp.privacy_show_location,
                  'privacy_show_stats', pp.privacy_show_stats,
                  'profile', to_jsonb(pprof.*),
                  'player_reputation', CASE WHEN prep2.player_id IS NULL THEN NULL
                                            ELSE jsonb_build_object(
                                              'reputation_score', prep2.reputation_score,
                                              'total_events', prep2.total_events
                                            ) END,
                  'sportRatingLabel', per.rating_label,
                  'sportRatingValue', per.rating_value,
                  'sportCertificationStatus', per.badge_status
                )
              )
            )
            FROM match_participant mp
            LEFT JOIN player pp ON pp.id = mp.player_id
            LEFT JOIN profile pprof ON pprof.id = mp.player_id
            LEFT JOIN player_reputation prep2 ON prep2.player_id = mp.player_id
            LEFT JOIN effective_rating per ON per.player_id = mp.player_id
            WHERE mp.match_id = m.id
          ), '[]'::jsonb),
          'result', (
            SELECT jsonb_build_object(
              'id', mr.id,
              'winning_team', mr.winning_team,
              'team1_score', mr.team1_score,
              'team2_score', mr.team2_score,
              'is_verified', mr.is_verified,
              'disputed', mr.disputed,
              'submitted_by', mr.submitted_by,
              'confirmation_deadline', mr.confirmation_deadline,
              'confirmed_by', mr.confirmed_by,
              'verified_at', mr.verified_at,
              'created_at', mr.created_at,
              'updated_at', mr.updated_at,
              'rebuttal_team1_score', mr.rebuttal_team1_score,
              'rebuttal_team2_score', mr.rebuttal_team2_score,
              'rebuttal_winning_team', mr.rebuttal_winning_team,
              'rebuttal_sets', mr.rebuttal_sets,
              'rebuttal_submitted_by', mr.rebuttal_submitted_by,
              'rebuttal_submitted_at', mr.rebuttal_submitted_at,
              'rebuttal_deadline', mr.rebuttal_deadline,
              'sets', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                  'set_number', ms.set_number,
                  'team1_score', ms.team1_score,
                  'team2_score', ms.team2_score
                ) ORDER BY ms.set_number)
                FROM match_set ms WHERE ms.match_result_id = mr.id
              ), '[]'::jsonb),
              'confirmations', COALESCE((
                SELECT jsonb_agg(jsonb_build_object(
                  'player_id', sc.player_id,
                  'action', sc.action
                ))
                FROM score_confirmation sc WHERE sc.match_result_id = mr.id
              ), '[]'::jsonb)
            )
            FROM match_result mr WHERE mr.match_id = m.id
            LIMIT 1
          )
        ) AS payload
    FROM top_matches tm
    JOIN match m               ON m.id   = tm.m_id
    LEFT JOIN sport sp         ON sp.id  = m.sport_id
    LEFT JOIN facility f       ON f.id   = m.facility_id
    LEFT JOIN court c          ON c.id   = m.court_id
    LEFT JOIN rating_score mrs ON mrs.id = m.min_rating_score_id
  )

  SELECT mp.score::numeric, mp.payload
  FROM match_payloads mp
  ORDER BY mp.score DESC
  LIMIT p_limit;

END;
$function$;

-- get_checkin_match_opportunities (body from 20260713160000_checkin_sport_scoped.sql)
CREATE OR REPLACE FUNCTION public.get_checkin_match_opportunities(
  p_slots    jsonb,
  p_timezone text DEFAULT NULL,
  p_limit    int  DEFAULT 20,
  p_sport_id uuid DEFAULT NULL
)
RETURNS TABLE (
  match_id        uuid,
  distance_meters double precision
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_caller uuid := auth.uid();
  v_tz     text;
  v_today  date;
  v_loc    extensions.geography;
  v_gender gender_enum;
  v_max_km numeric;
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  IF v_caller IS NULL THEN
    RETURN;
  END IF;

  SELECT COALESCE(NULLIF(p.timezone, ''), NULLIF(p_timezone, ''), 'UTC'),
         p.location, p.gender, COALESCE(p.max_travel_distance, 25)
    INTO v_tz, v_loc, v_gender, v_max_km
    FROM public.player p
   WHERE p.id = v_caller;

  IF v_tz IS NULL THEN
    v_tz := 'UTC';
  END IF;
  v_today := (now() AT TIME ZONE v_tz)::date;

  RETURN QUERY
  WITH
  caller_sports AS (
    SELECT ps.sport_id,
           prs.rating_score_id AS active_rating
      FROM public.player_sport ps
      LEFT JOIN public.player_rating_score prs ON prs.id = ps.active_rating_score_id
     WHERE ps.player_id = v_caller
       AND ps.is_active = TRUE
       AND (p_sport_id IS NULL OR ps.sport_id = p_sport_id)
  ),
  slots AS (
    SELECT s.day AS day, s.hour AS hour
      FROM jsonb_to_recordset(COALESCE(p_slots, '[]'::jsonb)) AS s(day text, hour int)
  ),
  cand AS (
    SELECT
      m.id,
      m.match_date,
      m.start_time,
      m.format,
      m.facility_id,
      m.sport_id,
      CASE
        WHEN m.location_type = 'facility' AND f.location IS NOT NULL THEN f.location
        WHEN m.location_type = 'custom'
             AND m.custom_latitude IS NOT NULL AND m.custom_longitude IS NOT NULL THEN
          extensions.ST_SetSRID(
            extensions.ST_MakePoint(m.custom_longitude, m.custom_latitude), 4326
          )::extensions.geography
        ELSE NULL
      END AS match_loc
    FROM public.match m
    JOIN caller_sports cs
      ON cs.sport_id = m.sport_id
     AND m.min_rating_score_id = cs.active_rating
    LEFT JOIN public.facility f ON f.id = m.facility_id AND f.is_active = TRUE
    WHERE m.visibility = 'public'
      AND m.cancelled_at IS NULL
      AND m.min_rating_score_id IS NOT NULL
      AND m.created_by <> v_caller
      AND m.created_by <> ALL (v_blocked)
      AND m.match_date BETWEEN v_today AND v_today + 3
      AND (m.match_date + m.start_time) > (now() AT TIME ZONE COALESCE(m.timezone, v_tz))
      AND (m.preferred_opponent_gender IS NULL OR m.preferred_opponent_gender = v_gender)
      AND EXISTS (
        SELECT 1 FROM slots s
        WHERE s.day = (CASE EXTRACT(isodow FROM m.match_date)::int
                         WHEN 1 THEN 'monday'    WHEN 2 THEN 'tuesday'
                         WHEN 3 THEN 'wednesday' WHEN 4 THEN 'thursday'
                         WHEN 5 THEN 'friday'    WHEN 6 THEN 'saturday'
                         WHEN 7 THEN 'sunday' END)
          AND s.hour = EXTRACT(hour FROM m.start_time)::int
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.match_participant mp
        WHERE mp.match_id = m.id
          AND mp.player_id = v_caller
          AND mp.status IN ('joined', 'requested', 'pending', 'waitlisted')
      )
      AND (
        SELECT count(*) FROM public.match_participant mp
        WHERE mp.match_id = m.id AND mp.status = 'joined'
      ) < CASE m.format WHEN 'doubles' THEN 4 ELSE 2 END
  )
  SELECT
    c.id AS match_id,
    CASE WHEN v_loc IS NOT NULL AND c.match_loc IS NOT NULL
         THEN extensions.ST_Distance(v_loc, c.match_loc) END AS distance_meters
  FROM cand c
  WHERE
    EXISTS (
      SELECT 1 FROM public.player_favorite_facility pff
      WHERE pff.player_id = v_caller
        AND pff.facility_id = c.facility_id
        AND (pff.sport_id = c.sport_id OR pff.sport_id IS NULL)
    )
    OR (
      v_loc IS NOT NULL AND c.match_loc IS NOT NULL
      AND extensions.ST_Distance(v_loc, c.match_loc) <= v_max_km * 1000
    )
  ORDER BY c.match_date ASC, c.start_time ASC, distance_meters ASC NULLS LAST
  LIMIT GREATEST(p_limit, 0);
END;
$$;

-- get_upcoming_games_from_co_players (body from 20260828123000_upcoming_games_from_co_players.sql)
CREATE OR REPLACE FUNCTION public.get_upcoming_games_from_co_players(
  p_match_id uuid,
  p_limit    integer DEFAULT 5
)
RETURNS TABLE (
  match_id       uuid,
  match_date     date,
  start_time     time,
  end_time       time,
  timezone       text,
  format         match_format_enum,
  sport_id       uuid,
  sport_name     text,
  location_type  location_type_enum,
  facility_id    uuid,
  location_label text,
  court_status   court_status_enum,
  join_mode      match_join_mode_enum,
  is_recurring   boolean,
  spots_open     integer,
  host_id        uuid,
  host_name      text,
  host_avatar_url text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller        uuid := auth.uid();
  v_caller_gender gender_enum;
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;

  -- The caller has to have been on the game they are giving feedback for.
  IF NOT EXISTS (
    SELECT 1 FROM public.match_participant mp
    WHERE mp.match_id = p_match_id
      AND mp.player_id = v_caller
      AND mp.status = 'joined'
  ) THEN
    RAISE EXCEPTION 'Caller is not a participant of this match' USING ERRCODE = '42501';
  END IF;

  SELECT p.gender INTO v_caller_gender
  FROM public.player p
  WHERE p.id = v_caller;

  RETURN QUERY
  WITH co_players AS (
    SELECT mp.player_id
    FROM public.match_participant mp
    WHERE mp.match_id = p_match_id
      AND mp.status = 'joined'
      AND mp.player_id <> v_caller
  ),
  -- DISTINCT ON: a game several co-players are on still shows once.
  candidates AS (
  SELECT DISTINCT ON (m.id)
    m.id                                          AS c_match_id,
    m.match_date                                  AS c_match_date,
    m.start_time                                  AS c_start_time,
    m.end_time                                    AS c_end_time,
    m.timezone::text                              AS c_timezone,
    m.format                                      AS c_format,
    m.sport_id                                    AS c_sport_id,
    sp.name::text                                 AS c_sport_name,
    m.location_type                               AS c_location_type,
    m.facility_id                                 AS c_facility_id,
    COALESCE(f.name, m.location_name)::text       AS c_location_label,
    m.court_status                                AS c_court_status,
    m.join_mode                                   AS c_join_mode,
    (m.recurrence_id IS NOT NULL)                 AS c_is_recurring,
    (CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END - joined.n)::integer AS c_spots_open,
    m.created_by                                  AS c_host_id,
    COALESCE(hp.display_name, hp.first_name)::text AS c_host_name,
    hp.profile_picture_url::text                  AS c_host_avatar_url
  FROM public.match m
  JOIN public.match_participant cop
    ON cop.match_id = m.id
   AND cop.status = 'joined'
   AND cop.player_id IN (SELECT player_id FROM co_players)
  JOIN public.sport sp ON sp.id = m.sport_id
  JOIN public.profile hp ON hp.id = m.created_by
  LEFT JOIN public.facility f ON f.id = m.facility_id
  LEFT JOIN public.rating_score mrs ON mrs.id = m.min_rating_score_id
  JOIN LATERAL (
    SELECT COUNT(*)::integer AS n
    FROM public.match_participant mp2
    WHERE mp2.match_id = m.id
      AND mp2.status = 'joined'
  ) joined ON TRUE
  WHERE m.id <> p_match_id
    AND m.cancelled_at IS NULL
    AND m.closed_at IS NULL
    AND m.visibility = 'public'
    AND m.created_by <> ALL (v_blocked)
    AND (m.match_date + m.start_time) AT TIME ZONE COALESCE(m.timezone, 'UTC') > now()
    -- Still has room.
    AND joined.n < CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END
    -- Caller isn't already on it, in any state.
    AND NOT EXISTS (
      SELECT 1 FROM public.match_participant mine
      WHERE mine.match_id = m.id AND mine.player_id = v_caller
    )
    -- Same gates the public search applies, so nothing surfaces that the
    -- caller would be turned away from.
    AND (
      m.preferred_opponent_gender IS NULL
      OR v_caller_gender IS NULL
      OR m.preferred_opponent_gender = v_caller_gender
    )
    AND (
      m.min_rating_score_id IS NULL
      OR EXISTS (
        SELECT 1
        FROM public.player_sport ps
        JOIN public.player_rating_score prs ON prs.id = ps.active_rating_score_id
        JOIN public.rating_score rs ON rs.id = prs.rating_score_id
        WHERE ps.player_id = v_caller
          AND ps.sport_id = m.sport_id
          AND rs.value >= mrs.value - 0.5
      )
    )
  ORDER BY m.id, m.match_date, m.start_time
  )
  SELECT
    c.c_match_id, c.c_match_date, c.c_start_time, c.c_end_time, c.c_timezone,
    c.c_format, c.c_sport_id, c.c_sport_name, c.c_location_type, c.c_facility_id,
    c.c_location_label, c.c_court_status, c.c_join_mode, c.c_is_recurring,
    c.c_spots_open, c.c_host_id, c.c_host_name, c.c_host_avatar_url
  FROM candidates c
  ORDER BY c.c_match_date, c.c_start_time
  LIMIT p_limit;
END;
$$;

-- search_facilities_nearby (body from 20261217035736_market_scoped_discovery.sql)
CREATE OR REPLACE FUNCTION public.search_facilities_nearby(p_sport_ids uuid[], p_latitude double precision, p_longitude double precision, p_search_query text DEFAULT NULL::text, p_max_distance_km double precision DEFAULT NULL::double precision, p_facility_types text[] DEFAULT NULL::text[], p_surface_types text[] DEFAULT NULL::text[], p_court_types text[] DEFAULT NULL::text[], p_has_lighting boolean DEFAULT NULL::boolean, p_membership_required boolean DEFAULT NULL::boolean, p_has_availabilities boolean DEFAULT NULL::boolean, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_user_gender text DEFAULT NULL::text, p_player_id uuid DEFAULT NULL::uuid, p_favorites_only boolean DEFAULT NULL::boolean, p_organization_nature text DEFAULT NULL::text, p_has_open_slots boolean DEFAULT NULL::boolean, p_slot_date date DEFAULT NULL::date, p_min_hour integer DEFAULT NULL::integer, p_max_hour integer DEFAULT NULL::integer)
 RETURNS TABLE(id uuid, name character varying, city character varying, address character varying, distance_meters double precision, facility_type text, organization_nature text, data_provider_id uuid, data_provider_type text, booking_url_template text, external_provider_id text, timezone text, sport_ids uuid[], is_first_come_first_serve boolean, membership_required boolean, court_count integer, upcoming_match_count integer, latitude double precision, longitude double precision, is_favorite boolean, availability_slots jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET jit TO 'off'
AS $function$
DECLARE
  v_market UUID := public.derive_market_id(CASE WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography END);
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  RETURN QUERY
  SELECT sub.id, sub.name, sub.city, sub.address, sub.distance_meters,
         sub.facility_type, sub.organization_nature,
         sub.data_provider_id, sub.data_provider_type,
         sub.booking_url_template, sub.external_provider_id, sub.timezone,
         sub.sport_ids, sub.is_first_come_first_serve, sub.membership_required,
         sub.court_count, sub.upcoming_match_count,
         sub.latitude, sub.longitude,
         sub.is_favorite,
         COALESCE(slots.availability_slots, '[]'::jsonb) AS availability_slots
  FROM (
    SELECT
      f.id,
      f.name,
      f.city,
      f.address,
      extensions.ST_Distance(
        f.location,
        extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography
      ) AS distance_meters,
      f.facility_type::TEXT AS facility_type,
      o.nature::TEXT AS organization_nature,
      COALESCE(f.data_provider_id, o.data_provider_id) AS data_provider_id,
      COALESCE(fp.provider_type, op.provider_type) AS data_provider_type,
      COALESCE(fp.booking_url_template, op.booking_url_template) AS booking_url_template,
      f.external_provider_id,
      f.timezone,
      ARRAY(
        SELECT fs2.sport_id
        FROM facility_sport fs2
        WHERE fs2.facility_id = f.id
          AND fs2.sport_id = ANY(p_sport_ids)
      ) AS sport_ids,
      f.is_first_come_first_serve,
      f.membership_required,
      (
        SELECT COUNT(*)::INT
        FROM court c
        INNER JOIN court_sport cs ON cs.court_id = c.id
        WHERE c.facility_id = f.id
          AND c.is_active = TRUE
          AND cs.sport_id = ANY(p_sport_ids)
      ) AS court_count,
      (
        SELECT COUNT(*)::INT
        FROM match m
        WHERE m.facility_id = f.id
          AND m.sport_id = ANY(p_sport_ids)
          AND m.visibility = 'public'
          AND m.created_by <> ALL (v_blocked)
          AND m.cancelled_at IS NULL
          AND (m.match_date + m.start_time) > (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))
          AND (
            m.preferred_opponent_gender IS NULL
            OR p_user_gender IS NULL
            OR m.preferred_opponent_gender = p_user_gender::gender_enum
          )
      ) AS upcoming_match_count,
      f.latitude::DOUBLE PRECISION AS latitude,
      f.longitude::DOUBLE PRECISION AS longitude,
      (p_player_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM player_favorite_facility pff
        WHERE pff.facility_id = f.id
          AND pff.player_id = p_player_id
          AND pff.sport_id = ANY(p_sport_ids)
      )) AS is_favorite
    FROM facility f
    INNER JOIN facility_sport fs ON fs.facility_id = f.id
    LEFT JOIN organization o ON o.id = f.organization_id
    LEFT JOIN data_provider fp ON fp.id = f.data_provider_id
    LEFT JOIN data_provider op ON op.id = o.data_provider_id
    WHERE fs.sport_id = ANY(p_sport_ids)
      AND f.is_active = TRUE
      AND (v_market IS NULL OR f.market_id = v_market OR p_favorites_only IS TRUE)
      AND (
        p_search_query IS NULL
        OR NOT EXISTS (
          SELECT 1
          FROM unnest(string_to_array(
            btrim(regexp_replace(p_search_query, '\s+', ' ', 'g')), ' '
          )) AS word
          WHERE word <> ''
          AND NOT (
            extensions.unaccent(f.name::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(f.city::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(f.address::text, '')) ILIKE '%' || extensions.unaccent(word) || '%'
          )
        )
      )
      AND (
        p_max_distance_km IS NULL
        OR extensions.ST_DWithin(
          f.location,
          extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography,
          p_max_distance_km * 1000
        )
      )
      AND (
        p_facility_types IS NULL
        OR f.facility_type::TEXT = ANY(p_facility_types)
      )
      AND (
        p_surface_types IS NULL
        OR EXISTS (
          SELECT 1 FROM court c
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND c.surface_type::TEXT = ANY(p_surface_types)
        )
      )
      AND (
        p_court_types IS NULL
        OR EXISTS (
          SELECT 1 FROM court c
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND (
              ('indoor' = ANY(p_court_types) AND c.indoor = TRUE)
              OR ('outdoor' = ANY(p_court_types) AND c.indoor = FALSE)
            )
        )
      )
      AND (
        p_has_lighting IS NULL
        OR EXISTS (
          SELECT 1 FROM court c
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND c.lighting = p_has_lighting
        )
      )
      AND (
        p_membership_required IS NULL
        OR f.membership_required = p_membership_required
      )
      AND (
        p_has_availabilities IS NOT TRUE
        OR f.external_provider_id IS NOT NULL
        OR EXISTS (
          SELECT 1 FROM court_slot cs
          JOIN court c ON c.id = cs.court_id
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND cs.is_available = TRUE
        )
        OR EXISTS (
          SELECT 1 FROM court_one_time_availability cota
          WHERE cota.facility_id = f.id
            AND cota.is_available = TRUE
            AND cota.availability_date >= CURRENT_DATE
        )
      )
      AND (
        p_has_open_slots IS NOT TRUE
        OR EXISTS (
          SELECT 1 FROM public.facility_availability_snapshot fas
          WHERE fas.facility_id = f.id
            AND fas.is_available = TRUE
            AND fas.slot_start > now()
            AND fas.sport_id = ANY(p_sport_ids)
        )
      )
      -- Day + time-of-day availability filter. When any bound is set, require a
      -- matching open snapshot slot; the day and hour are read in the facility's
      -- local timezone so they line up with what the card displays.
      AND (
        (p_slot_date IS NULL AND p_min_hour IS NULL AND p_max_hour IS NULL)
        OR EXISTS (
          SELECT 1 FROM public.facility_availability_snapshot fas
          WHERE fas.facility_id = f.id
            AND fas.is_available = TRUE
            AND fas.slot_start > now()
            AND fas.sport_id = ANY(p_sport_ids)
            AND (
              p_slot_date IS NULL
              OR (fas.slot_start AT TIME ZONE COALESCE(f.timezone, 'UTC'))::date = p_slot_date
            )
            AND (
              p_min_hour IS NULL
              OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(f.timezone, 'UTC'))) >= p_min_hour
            )
            AND (
              p_max_hour IS NULL
              OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(f.timezone, 'UTC'))) <= p_max_hour
            )
        )
      )
      AND (
        p_favorites_only IS NOT TRUE
        OR (p_player_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM player_favorite_facility pff
          WHERE pff.facility_id = f.id
            AND pff.player_id = p_player_id
            AND pff.sport_id = ANY(p_sport_ids)
        ))
      )
      AND (
        p_organization_nature IS NULL
        OR o.nature::TEXT = p_organization_nature
      )
    GROUP BY f.id, f.name, f.city, f.address, f.location, f.facility_type,
             f.data_provider_id, f.external_provider_id, f.timezone,
             f.is_first_come_first_serve, f.membership_required,
             f.latitude, f.longitude,
             o.nature, o.data_provider_id,
             fp.provider_type, op.provider_type,
             fp.booking_url_template, op.booking_url_template
  ) sub
  -- Inline availability slots from the snapshot. Runs only for paginated
  -- rows (after LIMIT/OFFSET). Uses idx_fas_facility_sport_window for the
  -- (facility_id, sport_id, slot_start) lookup. When a day/time filter is
  -- active the slots are scoped to the same window so the card shows the
  -- matching openings rather than the whole snapshot week.
  LEFT JOIN LATERAL (
    SELECT jsonb_agg(
      jsonb_build_object(
        'external_court_id', fas.external_court_id,
        'slot_start',        fas.slot_start,
        'slot_end',          fas.slot_end,
        'external_slot_id',  fas.external_slot_id,
        'court_name',        fas.court_name,
        'court_number',      fas.court_number,
        'price_cents',       fas.price_cents,
        'currency',          fas.currency,
        'source',            fas.source,
        'sport_id',          fas.sport_id,
        'booking_url',       fas.booking_url
      )
      ORDER BY fas.slot_start, fas.external_court_id
    ) AS availability_slots
    FROM public.facility_availability_snapshot fas
    WHERE fas.facility_id = sub.id
      AND fas.is_available = TRUE
      AND fas.slot_start > now()
      AND fas.sport_id = ANY(p_sport_ids)
      AND (
        p_slot_date IS NULL
        OR (fas.slot_start AT TIME ZONE COALESCE(sub.timezone, 'UTC'))::date = p_slot_date
      )
      AND (
        p_min_hour IS NULL
        OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(sub.timezone, 'UTC'))) >= p_min_hour
      )
      AND (
        p_max_hour IS NULL
        OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(sub.timezone, 'UTC'))) <= p_max_hour
      )
  ) slots ON TRUE
  ORDER BY sub.distance_meters ASC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

-- create_casual_match (body from 20261215190415_toronto_timezone_fallbacks.sql)
CREATE OR REPLACE FUNCTION public.create_casual_match(
  p_sport_id          uuid,
  p_slot_start        timestamptz,
  p_player_ids        uuid[],
  p_format            match_format_enum default 'singles',
  p_facility_id       uuid default null,
  p_duration_minutes  int  default 60,
  p_source_message_id uuid default null,
  p_option_index      int  default null,
  p_location_name     text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_caller       uuid := auth.uid();
  v_match_id     uuid;
  v_existing     uuid;
  v_pid          uuid;
  v_tz           text;
  v_local_start  timestamp;
  v_conv_id      uuid;
  v_conv_tm_id   uuid;
  v_conv_sm_id   uuid;
  v_conv_match   uuid;
  v_place        text := nullif(btrim(coalesce(p_location_name, '')), '');
begin
  if v_caller is null then
    raise exception using errcode = 'P0001', message = 'NOT_AUTHENTICATED';
  end if;

  -- Idempotency: if this organizer card already produced a match, return it.
  if p_source_message_id is not null then
    perform 1 from public.message where id = p_source_message_id for update;
    select (metadata ->> 'created_match_id')::uuid into v_existing
    from public.message where id = p_source_message_id;
    if v_existing is not null then
      return v_existing;
    end if;
  end if;

  -- Resolve the facility's local wall-clock from the absolute instant.
  if p_facility_id is not null then
    select f.timezone into v_tz from public.facility f where f.id = p_facility_id;
  end if;
  v_tz := coalesce(v_tz, public.player_timezone(v_caller));
  v_local_start := p_slot_start at time zone v_tz;

  insert into public.match (
    sport_id, created_by, match_date, start_time, end_time, timezone,
    format, facility_id, location_type, location_name,
    join_mode, visibility, visible_in_groups, visible_in_communities
  ) values (
    p_sport_id, v_caller,
    v_local_start::date, v_local_start::time,
    (v_local_start + make_interval(mins => coalesce(p_duration_minutes, 60)))::time,
    v_tz, p_format, p_facility_id,
    case when p_facility_id is not null then 'facility'::location_type_enum
         when v_place is not null       then 'custom'::location_type_enum
         else 'tbd'::location_type_enum end,
    case when p_facility_id is null then v_place else null end,
    'direct', 'private', false, false
  )
  returning id into v_match_id;

  -- If posted from a tournament ROUND chat or a league session PAIRING chat,
  -- make that chat THE match chat (set match_id BEFORE the opponent join below,
  -- so sync_match_chat_participant reuses it rather than creating a second
  -- conversation) and attach the new match to the bracket round / pairing.
  if p_source_message_id is not null then
    select m.conversation_id, c.tournament_match_id, c.session_match_id, c.match_id
      into v_conv_id, v_conv_tm_id, v_conv_sm_id, v_conv_match
    from public.message m
    join public.conversation c on c.id = m.conversation_id
    where m.id = p_source_message_id;

    if v_conv_match is null and (v_conv_tm_id is not null or v_conv_sm_id is not null) then
      update public.conversation set match_id = v_match_id, updated_at = now()
      where id = v_conv_id;

      if v_conv_tm_id is not null then
        perform public.tournament_attach_match_pre_play(v_conv_tm_id, v_match_id);
      else
        perform public.session_attach_match_pre_play(v_conv_sm_id, v_match_id);
      end if;
    end if;
  end if;

  -- Host (caller) is added by the create_host_participant trigger; add the rest.
  foreach v_pid in array coalesce(p_player_ids, array[]::uuid[]) loop
    if v_pid <> v_caller then
      -- Rebooking a cancelled official game links it only after this insert,
      -- so tell the block guard here. Both players must be in that chat.
      perform set_config('rallia.official_game',
        case when (v_conv_tm_id is not null or v_conv_sm_id is not null)
              and (select count(*) from public.conversation_participant cp
                    where cp.conversation_id = v_conv_id
                      and cp.player_id in (v_caller, v_pid)) = 2
             then 'on' else '' end, true);
      insert into public.match_participant (match_id, player_id, status)
      values (v_match_id, v_pid, 'joined')
      on conflict (match_id, player_id) do nothing;
    end if;
  end loop;
  perform set_config('rallia.official_game', '', true);

  -- Flip the organizer card to its "game created" state.
  if p_source_message_id is not null then
    update public.message
    set metadata = coalesce(metadata, '{}'::jsonb)
      || jsonb_build_object('created_match_id', v_match_id, 'confirmed_option_index', p_option_index)
    where id = p_source_message_id;
  end if;

  return v_match_id;
end;
$fn$;

CREATE OR REPLACE FUNCTION public.filter_games_by_block(p_match_ids uuid[])
RETURNS SETOF uuid
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_blocked uuid[] := private.blocked_player_ids(auth.uid());
BEGIN
  RETURN QUERY
  SELECT m.id FROM public.match m
   WHERE m.id = ANY (p_match_ids)
     AND m.created_by <> ALL (v_blocked);
END;
$$;

COMMENT ON FUNCTION public.filter_games_by_block(uuid[]) IS
'Keeps the ids of games whose host is not in a block pair with the caller.';

GRANT EXECUTE ON FUNCTION public.filter_games_by_block(uuid[]) TO authenticated;
