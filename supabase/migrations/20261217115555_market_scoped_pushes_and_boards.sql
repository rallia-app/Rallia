-- ============================================================================
-- Migration: announcements, boards and pushes follow the player's market
-- Description:
--   1. Announcements can target a market (metadata.audience.market_id), next
--      to language and sport. post_global_announcement and
--      count_announcement_audience take an optional p_market_id.
--   2. get_tournament_leaderboard / get_sport_leaderboard take an optional
--      p_market_id, used when the caller has no market of their own (guests
--      pass the market of their location).
--   3. process_tournament_registration_fanout: a tournament without
--      coordinates reaches its own market only, not every player of the
--      sport; dates read in the tournament's time zone.
--   4. notify_nearby_players_on_match_created: a game at a custom location
--      takes its own time zone, then the host's, instead of Toronto.
--
-- Bodies copied from: 20261216203319 (announcements), 20261217035736
-- (boards), 20261214232613 (both push functions).
-- ============================================================================

-- 1. Announcements: an optional market audience ------------------------------
CREATE OR REPLACE FUNCTION public.announcement_reaches(
  p_player_id uuid,
  p_conversation_id uuid,
  p_metadata jsonb
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_conversation_id IS DISTINCT FROM 'a11a0002-0000-4000-8000-000000000001'::uuid
    OR p_metadata->'audience' IS NULL
    OR (
      (
        p_metadata->'audience'->>'language' IS NULL
        OR left(COALESCE((SELECT pr.preferred_locale::text FROM profile pr WHERE pr.id = p_player_id), 'en'), 2)
           = p_metadata->'audience'->>'language'
      )
      AND (
        p_metadata->'audience'->>'sport_id' IS NULL
        OR EXISTS (
          SELECT 1 FROM player_sport ps
          WHERE ps.player_id = p_player_id
            AND ps.sport_id = (p_metadata->'audience'->>'sport_id')::uuid
            AND COALESCE(ps.is_active, true)
        )
      )
      AND (
        p_metadata->'audience'->>'market_id' IS NULL
        OR (SELECT pl.market_id FROM player pl WHERE pl.id = p_player_id)
           = (p_metadata->'audience'->>'market_id')::uuid
      )
    );
$$;


DROP FUNCTION IF EXISTS public.post_global_announcement(text, text, uuid);

CREATE FUNCTION public.post_global_announcement(
  p_content text,
  p_language text DEFAULT NULL,
  p_sport_id uuid DEFAULT NULL,
  p_market_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  c_system_sender constant uuid := 'a11a0000-0000-4000-8000-000000000001';
  c_global_channel constant uuid := 'a11a0002-0000-4000-8000-000000000001';
  v_message_id uuid;
  v_metadata jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  IF p_content IS NULL OR btrim(p_content) = '' THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'EMPTY_CONTENT';
  END IF;

  IF p_language IS NOT NULL AND p_language NOT IN ('en', 'fr') THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_LANGUAGE';
  END IF;

  IF p_sport_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.sport WHERE id = p_sport_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_SPORT';
  END IF;

  IF p_market_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.market WHERE id = p_market_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_MARKET';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.conversation
    WHERE id = c_global_channel AND conversation_type = 'announcement'
  ) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CHANNEL_NOT_FOUND';
  END IF;

  v_metadata := jsonb_build_object('posted_by', auth.uid());
  IF p_language IS NOT NULL OR p_sport_id IS NOT NULL OR p_market_id IS NOT NULL THEN
    v_metadata := v_metadata || jsonb_build_object(
      'audience', jsonb_strip_nulls(jsonb_build_object(
        'language', p_language, 'sport_id', p_sport_id, 'market_id', p_market_id))
    );
  END IF;

  INSERT INTO public.message (conversation_id, sender_id, content, message_type, metadata)
  VALUES (c_global_channel, c_system_sender, btrim(p_content), 'announcement', v_metadata)
  RETURNING id INTO v_message_id;

  RETURN v_message_id;
END;
$function$;


REVOKE ALL ON FUNCTION public.post_global_announcement(text, text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_global_announcement(text, text, uuid, uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.post_global_announcement(text, text, uuid, uuid) IS
  'Admin-only. Posts an announcement to the global Rallia channel, optionally limited to a language (en/fr), a sport and a market.';

DROP FUNCTION IF EXISTS public.count_announcement_audience(text, uuid);

CREATE FUNCTION public.count_announcement_audience(
  p_language text DEFAULT NULL,
  p_sport_id uuid DEFAULT NULL,
  p_market_id uuid DEFAULT NULL
)
RETURNS int
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_metadata jsonb;
  v_count int;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  v_metadata := CASE
    WHEN p_language IS NULL AND p_sport_id IS NULL AND p_market_id IS NULL THEN '{}'::jsonb
    ELSE jsonb_build_object('audience',
      jsonb_strip_nulls(jsonb_build_object(
        'language', p_language, 'sport_id', p_sport_id, 'market_id', p_market_id)))
  END;

  SELECT count(*)::int INTO v_count
  FROM conversation_participant cp
  WHERE cp.conversation_id = 'a11a0002-0000-4000-8000-000000000001'::uuid
    AND cp.player_id <> 'a11a0000-0000-4000-8000-000000000001'::uuid
    AND public.announcement_reaches(cp.player_id, cp.conversation_id, v_metadata);

  RETURN v_count;
END;
$function$;


REVOKE ALL ON FUNCTION public.count_announcement_audience(text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.count_announcement_audience(text, uuid, uuid) TO authenticated, service_role;

-- 2. Ranking boards: guests pass the market of their location -------------------
DROP FUNCTION IF EXISTS public.get_tournament_leaderboard(uuid, text, text, uuid, integer, integer, text);

CREATE FUNCTION public.get_tournament_leaderboard(p_sport_id uuid, p_season_code text DEFAULT NULL::text, p_level_filter text DEFAULT NULL::text, p_rating_score_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0, p_board text DEFAULT 'singles'::text, p_market_id uuid DEFAULT NULL::uuid)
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
        SELECT COALESCE((SELECT p.market_id FROM player p WHERE p.id = auth.uid()), p_market_id) AS market_id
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


REVOKE ALL ON FUNCTION public.get_tournament_leaderboard(uuid, text, text, uuid, integer, integer, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_tournament_leaderboard(uuid, text, text, uuid, integer, integer, text, uuid) TO anon, authenticated, service_role;

DROP FUNCTION IF EXISTS public.get_sport_leaderboard(uuid, date, integer, integer);

CREATE FUNCTION public.get_sport_leaderboard(p_sport_id uuid, p_month date DEFAULT (date_trunc('month'::text, (now() AT TIME ZONE 'America/Toronto'::text)))::date, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0, p_market_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(rank integer, player_id uuid, display_name text, avatar_url text, games integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH viewer AS (
    SELECT COALESCE((SELECT p.market_id FROM public.player p WHERE p.id = auth.uid()), p_market_id) AS market_id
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


REVOKE ALL ON FUNCTION public.get_sport_leaderboard(uuid, date, integer, integer, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_sport_leaderboard(uuid, date, integer, integer, uuid) TO anon, authenticated, service_role;

-- 3. Pushes -------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.process_tournament_registration_fanout(p_batch_size integer DEFAULT 250)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  c_max_attempts constant int := 5;
  v_job record;
  v_t record;
  v_point extensions.geography;
  v_batch_count integer := 0;
  v_last uuid;
  v_tz text;
BEGIN
  -- Single drainer at a time.
  IF NOT pg_try_advisory_xact_lock(hashtext('tournament_registration_fanout')) THEN
    RETURN 0;
  END IF;

  SELECT * INTO v_job
  FROM public.tournament_fanout_job
  WHERE status = 'pending'
  ORDER BY id
  LIMIT 1;

  IF v_job IS NULL THEN
    RETURN 0;
  END IF;

  IF v_job.attempts >= c_max_attempts THEN
    UPDATE public.tournament_fanout_job
       SET status = 'error', last_error = 'max attempts reached', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  SELECT t.*, sp.name AS sport_name INTO v_t
  FROM public.tournaments t
  JOIN public.sport sp ON sp.id = t.sport_id
  WHERE t.id = v_job.tournament_id;

  -- Tournament gone or no longer open: close the job quietly.
  IF v_t IS NULL OR v_t.status <> 'registration_open' THEN
    UPDATE public.tournament_fanout_job
       SET status = 'done', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  IF v_t.latitude IS NOT NULL AND v_t.longitude IS NOT NULL THEN
    v_point := extensions.ST_SetSRID(
      extensions.ST_MakePoint(v_t.longitude, v_t.latitude), 4326
    )::extensions.geography;
  END IF;

  v_tz := public.resolve_timezone(
    (SELECT f.timezone FROM public.facility f WHERE f.id = v_t.facility_id), v_t.market_id);

  BEGIN
    WITH batch AS (
      SELECT p.id AS user_id
      FROM public.player p
      JOIN public.player_sport ps
        ON ps.player_id = p.id AND ps.sport_id = v_t.sport_id AND ps.is_active
      LEFT JOIN public.player_rating_score prs ON prs.id = ps.active_rating_score_id
      LEFT JOIN public.rating_score rs ON rs.id = prs.rating_score_id
      WHERE p.id != v_t.organizer_id
        AND NOT EXISTS (SELECT 1 FROM public.profile dp WHERE dp.id = p.id AND dp.is_demo)
        AND (v_job.last_player_id IS NULL OR p.id > v_job.last_player_id)
        -- Rating band (when set): requires a rated player inside the band.
        AND (
          (v_t.min_rating IS NULL AND v_t.max_rating IS NULL)
          OR (
            rs.value IS NOT NULL
            AND (v_t.min_rating IS NULL OR rs.value >= v_t.min_rating)
            AND (v_t.max_rating IS NULL OR rs.value <= v_t.max_rating)
          )
        )
        -- Geo (when the tournament has coordinates): generous 50 km cap.
        AND (
          (v_point IS NULL AND (v_t.market_id IS NULL OR p.market_id = v_t.market_id))
          OR (
            p.location IS NOT NULL
            AND extensions.ST_DWithin(
                  p.location, v_point,
                  LEAST(COALESCE(p.max_travel_distance, 25), 50) * 1000)
          )
        )
        AND NOT EXISTS (
          SELECT 1 FROM public.tournament_registrations tr
          WHERE tr.tournament_id = v_t.id AND tr.user_id = p.id
        )
        AND NOT EXISTS (
          SELECT 1 FROM public.notification n
          WHERE n.user_id = p.id
            AND n.type = 'tournament_registration_open'
            AND n.target_id = v_t.id
        )
      ORDER BY p.id
      LIMIT p_batch_size
    ),
    ins AS (
      INSERT INTO public.notification (user_id, type, title, body, payload, target_id, priority)
      SELECT
        b.user_id,
        'tournament_registration_open',
        CASE WHEN public.lt_user_is_fr(b.user_id)
          THEN 'Inscriptions ouvertes · ' || v_t.name
          ELSE 'Registration is open · ' || v_t.name
        END,
        CASE WHEN public.lt_user_is_fr(b.user_id)
          THEN 'Tournoi de ' || COALESCE(v_t.sport_name, 'sport')
            || CASE WHEN v_t.start_date IS NOT NULL
                 THEN ' à partir du ' || public.lt_format_date_fr(v_t.start_date, v_tz) ELSE '' END
            || '. Les places sont limitées. Inscris-toi vite!'
          ELSE COALESCE(initcap(v_t.sport_name), 'Sports') || ' tournament'
            || CASE WHEN v_t.start_date IS NOT NULL
                 THEN ' starting ' || to_char(v_t.start_date AT TIME ZONE v_tz, 'FMMon DD') ELSE '' END
            || '. Spots are limited. Tap to register.'
        END,
        jsonb_build_object(
          'tournamentId', v_t.id,
          'tournamentName', v_t.name,
          'sportName', COALESCE(v_t.sport_name, '')
        ),
        v_t.id,
        'normal'
      FROM batch b
      RETURNING user_id
    )
    -- No max(uuid) aggregate on older PG: take the keyset cursor via ORDER BY.
    SELECT count(*),
           (SELECT i2.user_id FROM ins i2 ORDER BY i2.user_id DESC LIMIT 1)
      INTO v_batch_count, v_last
      FROM ins;

    IF v_batch_count < p_batch_size THEN
      UPDATE public.tournament_fanout_job
         SET status = 'done',
             notified_count = notified_count + COALESCE(v_batch_count, 0),
             last_player_id = COALESCE(v_last, last_player_id),
             updated_at = now()
       WHERE id = v_job.id;
    ELSE
      UPDATE public.tournament_fanout_job
         SET notified_count = notified_count + v_batch_count,
             last_player_id = v_last,
             updated_at = now()
       WHERE id = v_job.id;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    UPDATE public.tournament_fanout_job
       SET attempts = attempts + 1, last_error = SQLERRM, updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END;

  RETURN COALESCE(v_batch_count, 0);
END;
$function$;


CREATE OR REPLACE FUNCTION public.notify_nearby_players_on_match_created()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_match_point          extensions.geography;
  v_sport_name           TEXT;
  v_player_group_type_id UUID;
  v_min_rating_score     NUMERIC;
  v_min_rating_label     TEXT;
  v_gate_rating_score_id UUID;
  v_location_name        TEXT;
  v_timezone             TEXT;
  v_host_name            TEXT;
  v_spots_left           INT;
  v_match_date_text      TEXT;
  v_start_time_text      TEXT;
  v_when_text            TEXT;
  v_day_delta            INT;
  v_fallback_title       TEXT;
  v_fallback_body        TEXT;
  v_notifications        JSONB := '[]'::JSONB;
BEGIN
  IF EXISTS (SELECT 1 FROM public.profile dp WHERE dp.id = NEW.created_by AND dp.is_demo) THEN
    RETURN NEW;
  END IF;
  -- Only send nearby notifications for public matches
  IF NEW.visibility IS DISTINCT FROM 'public' THEN
    RETURN NEW;
  END IF;

  -- Resolve the match location as a geography point + a human-readable name
  IF NEW.location_type = 'facility' AND NEW.facility_id IS NOT NULL THEN
    SELECT f.location, f.name, f.timezone
      INTO v_match_point, v_location_name, v_timezone
    FROM facility f
    WHERE f.id = NEW.facility_id
    LIMIT 1;
  ELSIF NEW.location_type = 'custom'
        AND NEW.custom_latitude IS NOT NULL
        AND NEW.custom_longitude IS NOT NULL THEN
    v_match_point := extensions.ST_SetSRID(
      extensions.ST_MakePoint(NEW.custom_longitude, NEW.custom_latitude),
      4326
    )::extensions.geography;
    v_location_name := NULLIF(TRIM(NEW.location_name), '');
  END IF;

  -- Fallback: a public game with neither a facility nor coordinates still
  -- deserves reach. Anchor the fanout on the host's home location.
  IF v_match_point IS NULL THEN
    SELECT pl.location INTO v_match_point
    FROM player pl
    WHERE pl.id = NEW.created_by
    LIMIT 1;

    v_location_name := COALESCE(v_location_name, NULLIF(TRIM(NEW.location_name), ''));
  END IF;

  IF v_match_point IS NULL THEN
    RETURN NEW;
  END IF;

  v_timezone := COALESCE(v_timezone, NULLIF(NEW.timezone, ''), public.player_timezone(NEW.created_by));

  SELECT s.name INTO v_sport_name
  FROM sport s
  WHERE s.id = NEW.sport_id
  LIMIT 1;

  SELECT COALESCE(NULLIF(TRIM(p.first_name), ''), NULLIF(TRIM(p.display_name), ''))
    INTO v_host_name
  FROM profile p
  WHERE p.id = NEW.created_by
  LIMIT 1;

  -- Resolve the match's minimum rating value (numeric) for the notification label.
  IF NEW.min_rating_score_id IS NOT NULL THEN
    SELECT rs.value INTO v_min_rating_score
    FROM rating_score rs
    WHERE rs.id = NEW.min_rating_score_id
    LIMIT 1;
  END IF;

  IF v_min_rating_score IS NOT NULL THEN
    v_min_rating_label := to_char(v_min_rating_score, 'FM999990.0');
  END IF;

  -- Resolve the rating to gate recipients on: the explicit match minimum if set,
  -- otherwise the host's active rating for the sport. NULL only when neither
  -- exists (no minimum AND an unrated host) -> no rating filter.
  IF NEW.min_rating_score_id IS NOT NULL THEN
    v_gate_rating_score_id := NEW.min_rating_score_id;
  ELSE
    SELECT prs.rating_score_id INTO v_gate_rating_score_id
    FROM player_sport hps
    JOIN player_rating_score prs ON prs.id = hps.active_rating_score_id
    WHERE hps.player_id = NEW.created_by
      AND hps.sport_id  = NEW.sport_id
    LIMIT 1;
  END IF;

  v_spots_left := CASE WHEN NEW.format = 'doubles' THEN 3 ELSE 1 END;

  v_match_date_text := to_char(NEW.match_date, 'YYYY-MM-DD');
  v_start_time_text := to_char(NEW.start_time, 'HH24:MI');

  SELECT id INTO v_player_group_type_id
  FROM network_type
  WHERE name = 'player_group'
  LIMIT 1;

  -- Human-readable "when": Today / Tomorrow / weekday / "Wed, Aug 5", mirroring
  -- the push renderer's cascade. Today/Tomorrow stay lowercase because the sport
  -- lead ("Tennis today ...") precedes them; weekdays/dates keep their capital.
  v_day_delta := NEW.match_date
                 - (now() AT TIME ZONE COALESCE(v_timezone, 'America/Toronto'))::date;
  v_when_text := CASE
    WHEN v_day_delta = 0 THEN 'today'
    WHEN v_day_delta = 1 THEN 'tomorrow'
    WHEN v_day_delta BETWEEN 2 AND 6 THEN to_char(NEW.match_date, 'FMDay')
    ELSE to_char(NEW.match_date, 'FMDy, FMMon FMDD')
  END;

  v_fallback_title := CASE
    WHEN v_host_name IS NOT NULL THEN v_host_name || ' wants to play near you'
    ELSE 'New game near you'
  END;

  v_fallback_body :=
    -- Sport lead (capitalized); when absent the "when" carries the capital.
    CASE
      WHEN v_sport_name IS NOT NULL
        THEN upper(left(v_sport_name, 1)) || substr(v_sport_name, 2) || ' ' || v_when_text
      ELSE upper(left(v_when_text, 1)) || substr(v_when_text, 2)
    END
    || CASE WHEN NEW.start_time IS NOT NULL
            THEN ' at ' || to_char(NEW.start_time, 'FMHH12:MI AM') ELSE '' END
    || CASE WHEN v_location_name IS NOT NULL THEN ' at ' || v_location_name ELSE '' END
    || '. '
    || CASE
         WHEN v_spots_left = 1 THEN '1 spot left, tap to join!'
         WHEN v_spots_left > 1 THEN v_spots_left::TEXT || ' spots left, tap to join!'
         ELSE 'Tap to join!'
       END;

  WITH group_members AS (
    SELECT DISTINCT nm2.player_id
    FROM network_member nm1
    JOIN network n ON n.id = nm1.network_id
                  AND n.network_type_id = v_player_group_type_id
    JOIN network_member nm2 ON nm2.network_id = nm1.network_id
                           AND nm2.status = 'active'
    WHERE nm1.player_id = NEW.created_by
      AND nm1.status = 'active'
      AND v_player_group_type_id IS NOT NULL
  ),
  -- Cheap eligibility first, so the per-player history scans below run over the
  -- candidate set rather than the whole player table.
  candidates AS (
    SELECT p.id AS user_id, p.location AS player_location
    FROM player p
    WHERE p.id != NEW.created_by
      AND NOT EXISTS (SELECT 1 FROM public.profile dp WHERE dp.id = p.id AND dp.is_demo)
      AND (
        (
          p.location IS NOT NULL
          AND p.max_travel_distance IS NOT NULL
          AND p.max_travel_distance > 0
          -- Cap the notification radius at 5 km even when the player is willing
          -- to travel further for a match they choose.
          AND extensions.ST_DWithin(
                p.location,
                v_match_point,
                LEAST(p.max_travel_distance, 5) * 1000
              )
        )
        OR (
          NEW.facility_id IS NOT NULL
          AND EXISTS (
            SELECT 1 FROM player_favorite_facility pff
            WHERE pff.player_id = p.id AND pff.facility_id = NEW.facility_id
          )
        )
      )
      AND p.id NOT IN (SELECT gm.player_id FROM group_members gm)
      AND p.id NOT IN (
        SELECT mp.player_id FROM match_participant mp WHERE mp.match_id = NEW.id
      )
      AND p.id IN (
        SELECT ps.player_id FROM player_sport ps
        WHERE ps.sport_id = NEW.sport_id AND ps.is_active = TRUE
      )
      -- Rating gate: the player's ACTIVE rating for this sport must be the exact
      -- same rating (same rating_score -> same system + value) as the gating
      -- rating, which is the explicit match minimum if set, else the host's
      -- active rating. When neither exists the gate is open. Players with no
      -- active rating for the sport are excluded whenever a gate applies.
      AND (
        v_gate_rating_score_id IS NULL
        OR EXISTS (
          SELECT 1
          FROM player_sport ps_rating
          JOIN player_rating_score prs ON prs.id = ps_rating.active_rating_score_id
          WHERE ps_rating.player_id = p.id
            AND ps_rating.sport_id  = NEW.sport_id
            AND prs.rating_score_id = v_gate_rating_score_id
        )
      )
      AND (
        NEW.preferred_opponent_gender IS NULL
        OR p.gender = NEW.preferred_opponent_gender
      )
  ),
  -- Spend so far this window, against the 60-day record that sets the ceiling.
  budget AS (
    SELECT
      c.user_id,
      count(*) FILTER (
        WHERE n.type = 'nearby_match_available'
          AND n.created_at >= now() - INTERVAL '7 days'
      ) AS pushes_7d,
      count(n.id) AS pushes_60d,
      count(mp.id) AS joins_60d
    FROM candidates c
    LEFT JOIN notification n
           ON n.user_id = c.user_id
          AND n.type IN ('nearby_match_available', 'match_last_minute_spots')
          AND n.created_at >= now() - INTERVAL '60 days'
    LEFT JOIN match_participant mp
           ON mp.match_id  = n.target_id
          AND mp.player_id = n.user_id
          AND mp.status IN ('joined', 'requested')
          AND COALESCE(mp.joined_at, mp.requested_at, mp.created_at) > n.created_at
    GROUP BY c.user_id
  ),
  nearby_players AS (
    SELECT c.user_id
    FROM candidates c
    JOIN budget b ON b.user_id = c.user_id
    WHERE b.pushes_7d < public.discovery_ceiling(b.pushes_60d::int, b.joins_60d::int)
    ORDER BY
      -- Hot players first: declared availability covering the game hour.
      EXISTS (
        SELECT 1 FROM player_availability pa
        WHERE pa.player_id = c.user_id
          AND pa.is_active
          AND pa.day::text = trim(lower(to_char(NEW.match_date, 'day')))
          AND pa.hour_of_day = extract(hour FROM NEW.start_time)::int
      ) DESC,
      extensions.ST_Distance(c.player_location, v_match_point) ASC NULLS LAST
    LIMIT 15
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'user_id', np.user_id,
        'type', 'nearby_match_available',
        'target_id', NEW.id,
        'title', v_fallback_title,
        'body', v_fallback_body,
        'payload', jsonb_build_object(
          'matchId', NEW.id,
          'creatorId', NEW.created_by,
          'sportName', COALESCE(v_sport_name, ''),
          -- Only name the sport for multi-sport recipients: those with at least
          -- one OTHER active sport besides this match's. Single-sport players get
          -- a sport-agnostic body.
          'showSport', EXISTS (
            SELECT 1 FROM player_sport ps_multi
            WHERE ps_multi.player_id = np.user_id
              AND ps_multi.is_active = TRUE
              AND ps_multi.sport_id <> NEW.sport_id
          ),
          'matchDate', v_match_date_text,
          'startTime', v_start_time_text,
          'locationName', v_location_name,
          'minRatingScore', v_min_rating_label,
          'spotsLeft', v_spots_left,
          'format', NEW.format::TEXT,
          'timezone', COALESCE(v_timezone, 'America/Toronto'),
          'hostName', v_host_name
        ),
        'priority', 'normal'
      )
    ),
    '[]'::JSONB
  )
  INTO v_notifications
  FROM nearby_players np;

  IF jsonb_array_length(v_notifications) > 0 THEN
    PERFORM insert_notifications(v_notifications);
  END IF;

  RETURN NEW;
END;
$function$;

