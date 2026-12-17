-- ============================================================================
-- Migration: discovery follows the viewer's market
-- Description:
--   With San Francisco and San Diego in the app, every discovery list mixed
--   cities: an SF player saw Montreal tournaments, players 2,500 mi away and
--   Toronto games. Each list now resolves the viewer's market (from the point
--   it already receives, else the caller's player row) and keeps rows of that
--   market. A viewer outside every market keeps today's unfiltered lists.
--
--   1. search_public_matches(_count): games in the viewer's market.
--   2. search_facilities_nearby(_count): facilities in the viewer's market
--      (favorites always shown).
--   3. search_players_nearby: players in the viewer's market (name search,
--      favorites and blocked lists stay global). Built on the is_demo version.
--   4. get_public_communities: communities of the caller's market, plus the
--      ones they already belong to.
--   5. Ranking boards (Circuit + monthly challenge, and "my rank"): players of
--      the caller's market, re-ranked within it. Guests keep the global board.
--   6. match_set_market_id: a game at a facility outside every market no
--      longer inherits its creator's market (Toronto games read as Montreal).
--      Existing rows are realigned.
-- ============================================================================

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'profile' AND column_name = 'is_demo'
  ) THEN
    RAISE EXCEPTION 'Apply 20261214230750_profile_is_demo before this migration';
  END IF;
END $$;

-- 1. search_public_matches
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

-- 1. search_public_matches_count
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

-- 2. search_facilities_nearby
CREATE OR REPLACE FUNCTION public.search_facilities_nearby(p_sport_ids uuid[], p_latitude double precision, p_longitude double precision, p_search_query text DEFAULT NULL::text, p_max_distance_km double precision DEFAULT NULL::double precision, p_facility_types text[] DEFAULT NULL::text[], p_surface_types text[] DEFAULT NULL::text[], p_court_types text[] DEFAULT NULL::text[], p_has_lighting boolean DEFAULT NULL::boolean, p_membership_required boolean DEFAULT NULL::boolean, p_has_availabilities boolean DEFAULT NULL::boolean, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_user_gender text DEFAULT NULL::text, p_player_id uuid DEFAULT NULL::uuid, p_favorites_only boolean DEFAULT NULL::boolean, p_organization_nature text DEFAULT NULL::text, p_has_open_slots boolean DEFAULT NULL::boolean, p_slot_date date DEFAULT NULL::date, p_min_hour integer DEFAULT NULL::integer, p_max_hour integer DEFAULT NULL::integer)
 RETURNS TABLE(id uuid, name character varying, city character varying, address character varying, distance_meters double precision, facility_type text, organization_nature text, data_provider_id uuid, data_provider_type text, booking_url_template text, external_provider_id text, timezone text, sport_ids uuid[], is_first_come_first_serve boolean, membership_required boolean, court_count integer, upcoming_match_count integer, latitude double precision, longitude double precision, is_favorite boolean, availability_slots jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET jit TO 'off'
AS $function$
DECLARE
  v_market UUID := public.derive_market_id(CASE WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography END);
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

-- 2. search_facilities_nearby_count
CREATE OR REPLACE FUNCTION public.search_facilities_nearby_count(p_sport_ids uuid[], p_latitude double precision, p_longitude double precision, p_search_query text DEFAULT NULL::text, p_max_distance_km double precision DEFAULT NULL::double precision, p_facility_types text[] DEFAULT NULL::text[], p_surface_types text[] DEFAULT NULL::text[], p_court_types text[] DEFAULT NULL::text[], p_has_lighting boolean DEFAULT NULL::boolean, p_membership_required boolean DEFAULT NULL::boolean, p_has_availabilities boolean DEFAULT NULL::boolean, p_has_open_slots boolean DEFAULT NULL::boolean, p_slot_date date DEFAULT NULL::date, p_min_hour integer DEFAULT NULL::integer, p_max_hour integer DEFAULT NULL::integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET jit TO 'off'
AS $function$
DECLARE
  v_count INTEGER;
  v_market UUID := public.derive_market_id(CASE WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography END);
BEGIN
  SELECT COUNT(DISTINCT f.id) INTO v_count
  FROM facility f
  INNER JOIN facility_sport fs ON fs.facility_id = f.id
  LEFT JOIN organization o ON o.id = f.organization_id
  LEFT JOIN data_provider fp ON fp.id = f.data_provider_id
  LEFT JOIN data_provider op ON op.id = o.data_provider_id
  WHERE fs.sport_id = ANY(p_sport_ids)
    AND f.is_active = TRUE
    AND (v_market IS NULL OR f.market_id = v_market)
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
    );

  RETURN v_count;
END;
$function$;

-- 3. search_players_nearby
CREATE OR REPLACE FUNCTION public.search_players_nearby(p_sport_id uuid, p_current_user_id uuid DEFAULT NULL::uuid, p_search_query text DEFAULT NULL::text, p_latitude double precision DEFAULT NULL::double precision, p_longitude double precision DEFAULT NULL::double precision, p_gender text DEFAULT NULL::text, p_min_skill_value numeric DEFAULT NULL::numeric, p_min_travel_distance_km integer DEFAULT NULL::integer, p_availability text DEFAULT NULL::text, p_day text DEFAULT NULL::text, p_play_style text DEFAULT NULL::text, p_favorite_player_ids uuid[] DEFAULT NULL::uuid[], p_blocked_player_ids uuid[] DEFAULT NULL::uuid[], p_favorites_only boolean DEFAULT false, p_blocked_only boolean DEFAULT false, p_exclude_player_ids uuid[] DEFAULT NULL::uuid[], p_sort_by text DEFAULT 'distance'::text, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_rating_score_ids uuid[] DEFAULT NULL::uuid[], p_reputation_tier text DEFAULT NULL::text, p_certified_only boolean DEFAULT false, p_min_hour smallint DEFAULT NULL::smallint, p_max_hour smallint DEFAULT NULL::smallint)
 RETURNS TABLE(id uuid, first_name text, last_name text, display_name text, profile_picture_url text, city text, gender text, rating_label text, rating_value double precision, rating_is_certified boolean, rating_badge_status text, latitude double precision, longitude double precision, distance_meters double precision, total_count bigint, reputation_tier text, reputation_score double precision, reputation_is_public boolean, last_seen_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_market UUID := CASE
    WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN
      public.derive_market_id(extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography)
    ELSE (SELECT vp.market_id FROM public.player vp WHERE vp.id = COALESCE(auth.uid(), p_current_user_id))
  END;
BEGIN
  IF auth.uid() IS NOT NULL AND p_current_user_id IS NOT NULL AND p_current_user_id <> auth.uid() THEN
    RAISE EXCEPTION 'p_current_user_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY

  WITH effective_rating AS (
    SELECT
      prs.player_id,
      prs.rating_score_id,
      rs.label::TEXT AS rating_label,
      rs.value::DOUBLE PRECISION AS rating_value,
      prs.is_certified AS rating_is_certified,
      CASE
        WHEN prs.badge_status = 'disputed'::badge_status_enum THEN 'disputed'
        WHEN prs.badge_status = 'certified'::badge_status_enum
          OR prs.is_certified
          OR prs.referrals_count >= 3
          OR prs.approved_proofs_count >= 1 THEN 'certified'
        ELSE 'self_declared'
      END AS rating_badge_status
    FROM player_sport eps
    JOIN player_rating_score prs ON prs.id = eps.active_rating_score_id
    JOIN rating_score rs ON rs.id = prs.rating_score_id
    WHERE eps.sport_id = p_sport_id
  ),
  filtered AS (
    SELECT
      p.id,
      pr.first_name::TEXT AS first_name,
      pr.last_name::TEXT AS last_name,
      pr.display_name::TEXT AS display_name,
      pr.profile_picture_url::TEXT AS profile_picture_url,
      p.city::TEXT AS city,
      p.gender::TEXT AS gender,
      er.rating_label,
      er.rating_value,
      er.rating_is_certified,
      er.rating_badge_status,
      p.latitude::DOUBLE PRECISION AS latitude,
      p.longitude::DOUBLE PRECISION AS longitude,
      CASE
        WHEN p_latitude IS NULL OR p_longitude IS NULL OR p.location IS NULL THEN NULL
        ELSE extensions.ST_Distance(
          p.location,
          extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography
        )
      END AS distance_meters,
      rep.reputation_tier::TEXT AS reputation_tier,
      rep.reputation_score::DOUBLE PRECISION AS reputation_score,
      rep.is_public AS reputation_is_public,
      p.last_seen_at
    FROM public.player p
    INNER JOIN public.player_sport ps
      ON ps.player_id = p.id
     AND ps.sport_id = p_sport_id
     AND (ps.is_active IS NULL OR ps.is_active = TRUE)
    INNER JOIN public.profile pr
      ON pr.id = p.id
     AND (pr.is_active IS NULL OR pr.is_active = TRUE)
     AND NOT pr.is_demo
    LEFT JOIN effective_rating er ON er.player_id = p.id
    LEFT JOIN public.player_reputation rep ON rep.player_id = p.id
    WHERE
      (p_current_user_id IS NULL OR p.id <> p_current_user_id)
      AND (v_market IS NULL OR p.market_id = v_market OR p_favorites_only OR p_blocked_only
           OR NULLIF(btrim(p_search_query), '') IS NOT NULL)
      AND (p_exclude_player_ids IS NULL OR NOT (p.id = ANY(p_exclude_player_ids)))
      AND (
        NOT p_favorites_only
        OR (p_favorite_player_ids IS NOT NULL AND p.id = ANY(p_favorite_player_ids))
      )
      AND (
        CASE
          WHEN p_blocked_only THEN
            p_blocked_player_ids IS NOT NULL AND p.id = ANY(p_blocked_player_ids)
          WHEN p_blocked_player_ids IS NOT NULL THEN
            NOT (p.id = ANY(p_blocked_player_ids))
          ELSE TRUE
        END
      )
      AND (p_gender IS NULL OR p.gender::TEXT = p_gender)
      AND (p_min_skill_value IS NULL OR er.rating_value >= p_min_skill_value)
      AND (p_min_travel_distance_km IS NULL OR p.max_travel_distance >= p_min_travel_distance_km)
      AND (
        p_play_style IS NULL
        OR ps.preferred_play_style::TEXT = p_play_style
      )
      AND (
        (p_min_hour IS NULL AND p_max_hour IS NULL AND p_day IS NULL)
        OR EXISTS (
          SELECT 1 FROM public.player_availability pa
          WHERE pa.player_id = p.id
            AND (pa.is_active IS NULL OR pa.is_active = TRUE)
            AND (p_day IS NULL OR pa.day::TEXT = p_day)
            AND (p_min_hour IS NULL OR pa.hour_of_day >= p_min_hour)
            AND (p_max_hour IS NULL OR pa.hour_of_day <= p_max_hour)
        )
      )
      AND (
        p_search_query IS NULL
        OR NOT EXISTS (
          SELECT 1
          FROM unnest(string_to_array(
            btrim(regexp_replace(p_search_query, '\s+', ' ', 'g')), ' '
          )) AS word
          WHERE word <> ''
          AND NOT (
            extensions.unaccent(COALESCE(pr.first_name, '')) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(pr.last_name, '')) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(pr.display_name, '')) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(p.city, '')) ILIKE '%' || extensions.unaccent(word) || '%'
          )
        )
      )
      AND (p_rating_score_ids IS NULL OR er.rating_score_id = ANY(p_rating_score_ids))
      AND (p_reputation_tier IS NULL OR rep.reputation_tier::TEXT = p_reputation_tier)
      AND (NOT p_certified_only OR er.rating_badge_status = 'certified')
  )
  SELECT
    f.id,
    f.first_name,
    f.last_name,
    f.display_name,
    f.profile_picture_url,
    f.city,
    f.gender,
    f.rating_label,
    f.rating_value,
    f.rating_is_certified,
    f.rating_badge_status,
    f.latitude,
    f.longitude,
    f.distance_meters,
    COUNT(*) OVER ()::BIGINT AS total_count,
    f.reputation_tier,
    f.reputation_score,
    f.reputation_is_public,
    f.last_seen_at
  FROM filtered f
  ORDER BY
    CASE WHEN p_sort_by = 'distance' THEN f.distance_meters END ASC NULLS LAST,
    CASE WHEN p_sort_by = 'name_asc' THEN lower(COALESCE(f.first_name, f.display_name, '')) END ASC NULLS LAST,
    CASE WHEN p_sort_by = 'name_desc' THEN lower(COALESCE(f.first_name, f.display_name, '')) END DESC NULLS LAST,
    CASE WHEN p_sort_by = 'rating_high' THEN f.rating_value END DESC NULLS LAST,
    CASE WHEN p_sort_by = 'rating_low' THEN f.rating_value END ASC NULLS LAST,
    CASE WHEN p_sort_by = 'recently_active' THEN f.last_seen_at END DESC NULLS LAST,
    f.id ASC
  LIMIT GREATEST(p_limit, 0)
  OFFSET GREATEST(p_offset, 0);
END;
$function$;

-- 4. get_public_communities
CREATE OR REPLACE FUNCTION public.get_public_communities(p_player_id uuid DEFAULT NULL::uuid, p_sport_id uuid DEFAULT NULL::uuid, p_offset integer DEFAULT 0, p_limit integer DEFAULT 1000)
 RETURNS TABLE(id uuid, name text, description text, cover_image_url text, is_private boolean, member_count integer, created_by uuid, created_at timestamp with time zone, is_member boolean, membership_status text, membership_role text, sport_id uuid, is_certified boolean, min_rating_score_id uuid, min_rating_value double precision, min_rating_label text, require_certified_rating boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_market UUID := (SELECT vp.market_id FROM public.player vp WHERE vp.id = COALESCE(auth.uid(), p_player_id));
BEGIN
  RETURN QUERY
  SELECT
    n.id,
    n.name,
    n.description,
    n.cover_image_url,
    n.is_private,
    n.member_count,
    n.created_by,
    n.created_at,
    CASE WHEN nm.id IS NOT NULL THEN TRUE ELSE FALSE END as is_member,
    nm.status::TEXT as membership_status,
    nm.role::TEXT as membership_role,
    n.sport_id,
    COALESCE(n.is_certified, FALSE) as is_certified,
    n.min_rating_score_id,
    rs.value as min_rating_value,
    rs.label::TEXT as min_rating_label,
    n.require_certified_rating
  FROM public.network n
  JOIN public.network_type nt ON n.network_type_id = nt.id
  LEFT JOIN public.network_member nm ON nm.network_id = n.id
    AND nm.player_id = p_player_id
  LEFT JOIN public.rating_score rs ON rs.id = n.min_rating_score_id
  WHERE nt.name = 'community'
    AND n.is_private = FALSE
    AND n.member_count > 0
    AND n.archived_at IS NULL
    AND (p_sport_id IS NULL OR n.sport_id = p_sport_id)
    AND (v_market IS NULL OR n.market_id = v_market OR nm.id IS NOT NULL)
  ORDER BY n.member_count DESC, n.created_at DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

-- 5. Ranking boards ------------------------------------------------------------
-- The caller's market; NULL for guests and players outside every market.
CREATE OR REPLACE FUNCTION public.get_tournament_leaderboard(p_sport_id uuid, p_season_code text DEFAULT NULL::text, p_level_filter text DEFAULT NULL::text, p_rating_score_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0, p_board text DEFAULT 'singles'::text)
 RETURNS TABLE(rank integer, user_id uuid, full_name text, avatar_url text, points integer, events_played integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH season AS (
        SELECT id
          FROM ranking_season
         WHERE p_season_code IS NOT NULL
           AND code = p_season_code
         LIMIT 1
    ),
    viewer AS (
        SELECT (SELECT p.market_id FROM player p WHERE p.id = auth.uid()) AS market_id
    ),
    board AS (
        SELECT (rank() OVER (ORDER BY b.rank))::integer AS rank,
               b.user_id, b.points, b.events_played
          FROM public.tournament_ranked_board(
                   p_sport_id, (SELECT id FROM season), p_level_filter,
                   p_rating_score_id, p_board) b
          LEFT JOIN player pl ON pl.id = b.user_id
         WHERE (SELECT market_id FROM viewer) IS NULL
            OR pl.market_id = (SELECT market_id FROM viewer)
    )
    SELECT
        b.rank,
        b.user_id,
        COALESCE(
            NULLIF(trim(COALESCE(pr.first_name, '') || ' ' || COALESCE(pr.last_name, '')), ''),
            pr.display_name,
            'Player'
        ) AS full_name,
        pr.profile_picture_url AS avatar_url,
        b.points,
        b.events_played
      FROM board b
      JOIN public.profile pr ON pr.id = b.user_id
     ORDER BY b.rank
     LIMIT p_limit OFFSET p_offset;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_tournament_ranking(p_season_code text DEFAULT NULL::text, p_board text DEFAULT 'singles'::text)
 RETURNS TABLE(sport_id uuid, rank integer, points integer, events_played integer, level_bucket text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH season AS (
        SELECT id
          FROM ranking_season
         WHERE p_season_code IS NOT NULL
           AND code = p_season_code
         LIMIT 1
    ),
    viewer AS (
        SELECT (SELECT p.market_id FROM player p WHERE p.id = auth.uid()) AS market_id
    ),
    my_sports AS (
        SELECT DISTINCT trp.sport_id
          FROM tournament_ranking_points trp
         WHERE trp.user_id = auth.uid()
           AND trp.board   = p_board
           AND CASE WHEN (SELECT id FROM season) IS NULL
                    THEN trp.earned_at > now() - public.lt_ranking_window()
                    ELSE trp.season_id = (SELECT id FROM season)
               END
    ),
    my_bucket AS (
        SELECT ps.sport_id,
               public.lt_rating_skill_bucket(rs.skill_level) AS level_bucket
          FROM player_sport ps
          JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
          JOIN rating_score rs         ON rs.id  = prs.rating_score_id
         WHERE ps.player_id = auth.uid()
    )
    SELECT ms.sport_id, b.rank, b.points, b.events_played, mb.level_bucket
      FROM my_sports ms
      CROSS JOIN LATERAL (
          SELECT (rank() OVER (ORDER BY rb.rank))::integer AS rank,
                 rb.user_id, rb.points, rb.events_played
            FROM public.tournament_ranked_board(
                     ms.sport_id, (SELECT id FROM season), NULL, NULL, p_board) rb
            LEFT JOIN player pl ON pl.id = rb.user_id
           WHERE (SELECT market_id FROM viewer) IS NULL
              OR pl.market_id = (SELECT market_id FROM viewer)
      ) b
      LEFT JOIN my_bucket mb ON mb.sport_id = ms.sport_id
     WHERE b.user_id = auth.uid();
$function$;

CREATE OR REPLACE FUNCTION public.get_sport_leaderboard(p_sport_id uuid, p_month date DEFAULT (date_trunc('month'::text, (now() AT TIME ZONE 'America/Toronto'::text)))::date, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS TABLE(rank integer, player_id uuid, display_name text, avatar_url text, games integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH viewer AS (
    SELECT (SELECT p.market_id FROM public.player p WHERE p.id = auth.uid()) AS market_id
  ),
  board AS (
    SELECT (rank() OVER (ORDER BY b.rank))::integer AS rank, b.player_id, b.games
    FROM public.sport_ranked_board(p_sport_id, p_month) b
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

CREATE OR REPLACE FUNCTION public.get_my_sport_rank(p_sport_id uuid, p_month date DEFAULT (date_trunc('month'::text, (now() AT TIME ZONE 'America/Toronto'::text)))::date)
 RETURNS TABLE(rank integer, games integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH viewer AS (
    SELECT (SELECT p.market_id FROM public.player p WHERE p.id = auth.uid()) AS market_id
  ),
  board AS (
    SELECT (rank() OVER (ORDER BY b.rank))::integer AS rank, b.player_id, b.games
    FROM public.sport_ranked_board(p_sport_id, p_month) b
    LEFT JOIN public.player pl ON pl.id = b.player_id
    WHERE (SELECT market_id FROM viewer) IS NULL
       OR pl.market_id = (SELECT market_id FROM viewer)
  )
  SELECT b.rank, b.games
  FROM board b
  WHERE b.player_id = auth.uid();
$function$;

-- 6. Game market ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.match_set_market_id()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_catalog'
AS $function$
BEGIN
  NEW.market_id := CASE
    WHEN NEW.facility_id IS NOT NULL THEN
      (SELECT f.market_id FROM public.facility f WHERE f.id = NEW.facility_id)
    WHEN NEW.custom_latitude IS NOT NULL AND NEW.custom_longitude IS NOT NULL THEN
      public.derive_market_id(
        extensions.ST_SetSRID(extensions.ST_MakePoint(NEW.custom_longitude::float8, NEW.custom_latitude::float8), 4326)::extensions.geography)
    ELSE (SELECT p.market_id FROM public.player p WHERE p.id = NEW.created_by)
  END;
  RETURN NEW;
END;
$function$;

ALTER TABLE public.match DISABLE TRIGGER update_match_updated_at;

UPDATE public.match m
SET market_id = f.market_id
FROM public.facility f
WHERE f.id = m.facility_id
  AND m.market_id IS DISTINCT FROM f.market_id;

ALTER TABLE public.match ENABLE TRIGGER update_match_updated_at;
