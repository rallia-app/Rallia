-- ============================================================================
-- Migration: send scheduled messages at each player's local time
-- Description:
--   Montreal shares a UTC offset with Toronto and New York, so jobs pinned to
--   a UTC hour looked right. In a Pacific market they land 3 hours early.
--
--   1. resolve_timezone / player_timezone: one place that turns a player into
--      an IANA zone (device zone if valid, else market zone, else Toronto).
--   2. send_play_rhythm_nudges(p_local_hour default 9): runs hourly and only
--      picks players whose local clock is at that hour; "tomorrow" is local.
--      Was 13:00 UTC daily (8:00 Montreal in winter, 5:00 Pacific).
--   3. get_morning_digest_eligible_users(p_local_hour default NULL): returns
--      the recipient's zone, dedupes on the local date, and can filter to a
--      local hour. NULL keeps today's "everyone" behavior for manual runs.
--   4. schedule_morning_digest(): resumes the paused digest as hourly shard
--      jobs that each send at 7:00 local. Not called here: the digest stays
--      paused (20261112020136) until someone runs it.
-- ============================================================================

-- 1. Time zone resolution -------------------------------------------------------
CREATE OR REPLACE FUNCTION public.resolve_timezone(p_timezone text, p_market_id uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_catalog
AS $$
DECLARE
  v_tz text;
BEGIN
  IF NULLIF(btrim(p_timezone), '') IS NOT NULL THEN
    BEGIN
      PERFORM now() AT TIME ZONE p_timezone;
      RETURN p_timezone;
    EXCEPTION WHEN invalid_parameter_value THEN
      NULL;
    END;
  END IF;

  SELECT m.timezone INTO v_tz FROM public.market m WHERE m.id = p_market_id;
  RETURN COALESCE(v_tz, 'America/Toronto');
END;
$$;

COMMENT ON FUNCTION public.resolve_timezone(text, uuid) IS
  'A valid IANA zone: p_timezone when Postgres recognizes it, else the market''s, else America/Toronto.';

CREATE OR REPLACE FUNCTION public.player_timezone(p_player_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
  SELECT COALESCE(
    (SELECT public.resolve_timezone(p.timezone, p.market_id) FROM public.player p WHERE p.id = p_player_id),
    'America/Toronto'
  );
$$;

COMMENT ON FUNCTION public.player_timezone(uuid) IS
  'The player''s IANA zone: device zone, else market zone, else America/Toronto.';

REVOKE EXECUTE ON FUNCTION public.resolve_timezone(text, uuid) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.player_timezone(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_timezone(text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.player_timezone(uuid) TO authenticated, service_role;

-- 2. Play-rhythm nudge at local time --------------------------------------------
-- Body from 20260816240000_touche_pour_copy_sweep.sql; changes: local hour
-- filter, per-player local "tomorrow".
DROP FUNCTION IF EXISTS public.send_play_rhythm_nudges();

CREATE FUNCTION public.send_play_rhythm_nudges(p_local_hour integer DEFAULT 9)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_count integer := 0;
  v_day text;
  v_day_fr text;
  r record;
BEGIN
  FOR r IN
    -- DISTINCT ON: a player with several free slots tomorrow still gets ONE nudge.
    SELECT DISTINCT ON (p.id)
      p.id AS user_id,
      lt.tomorrow,
      pick.match_id,
      pick.start_time,
      pick.sport_name,
      pick.location_name
    FROM public.player p
    -- Only players whose local clock is at p_local_hour; "tomorrow" is theirs.
    CROSS JOIN LATERAL (
      SELECT public.resolve_timezone(p.timezone, p.market_id) AS tz
    ) z
    CROSS JOIN LATERAL (
      SELECT (now() AT TIME ZONE z.tz)::date + 1 AS tomorrow
    ) lt
    -- Player has a fresh declared slot tomorrow...
    JOIN LATERAL (
      SELECT pa.hour_of_day
      FROM public.player_availability pa
      WHERE pa.player_id = p.id
        AND pa.is_active
        AND pa.day::text = lower(to_char(lt.tomorrow, 'FMDay'))
        AND COALESCE(pa.last_confirmed_at, pa.updated_at) >= now() - interval '14 days'
    ) slot ON TRUE
    -- ...with no commitment at that hour yet...
    JOIN LATERAL (
      SELECT 1 AS free
      WHERE NOT EXISTS (
        SELECT 1
        FROM public.match_participant mp
        JOIN public.match mc ON mc.id = mp.match_id
        WHERE mp.player_id = p.id
          AND mp.status IN ('joined', 'requested', 'pending', 'waitlisted')
          AND mc.cancelled_at IS NULL
          AND mc.match_date = lt.tomorrow
          AND EXTRACT(hour FROM mc.start_time)::int = slot.hour_of_day
      )
    ) gap ON TRUE
    -- ...and one compatible open public game exists for the slot.
    JOIN LATERAL (
      SELECT m.id AS match_id, m.start_time, sp.name AS sport_name,
             COALESCE(f.name, NULLIF(TRIM(m.location_name), '')) AS location_name
      FROM public.match m
      JOIN public.sport sp ON sp.id = m.sport_id
      JOIN public.player_sport ps
        ON ps.player_id = p.id AND ps.sport_id = m.sport_id AND ps.is_active
      JOIN public.player_rating_score prs
        ON prs.id = ps.active_rating_score_id
       AND m.min_rating_score_id = prs.rating_score_id
      LEFT JOIN public.facility f ON f.id = m.facility_id AND f.is_active = TRUE
      WHERE m.visibility = 'public'
        AND m.cancelled_at IS NULL
        AND m.min_rating_score_id IS NOT NULL
        AND m.created_by <> p.id
        AND m.match_date = lt.tomorrow
        AND EXTRACT(hour FROM m.start_time)::int = slot.hour_of_day
        AND (m.preferred_opponent_gender IS NULL OR m.preferred_opponent_gender = p.gender)
        AND (SELECT count(*) FROM match_participant mp2
              WHERE mp2.match_id = m.id AND mp2.status = 'joined')
            < CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END
        AND NOT EXISTS (
          SELECT 1 FROM match_participant mp3
          WHERE mp3.match_id = m.id
            AND mp3.player_id = p.id
            AND mp3.status IN ('joined', 'requested', 'pending', 'waitlisted')
        )
        AND (
          (m.facility_id IS NOT NULL AND EXISTS (
            SELECT 1 FROM player_favorite_facility pff
            WHERE pff.player_id = p.id AND pff.facility_id = m.facility_id))
          OR (
            p.location IS NOT NULL
            AND f.location IS NOT NULL
            AND extensions.ST_DWithin(
                  p.location, f.location,
                  LEAST(COALESCE(p.max_travel_distance, 10), 10) * 1000)
          )
        )
      ORDER BY
        EXISTS (SELECT 1 FROM player_favorite_facility pff2
                 WHERE pff2.player_id = p.id AND pff2.facility_id = m.facility_id) DESC,
        m.start_time ASC
      LIMIT 1
    ) pick ON TRUE
    WHERE COALESCE(p.push_notifications_enabled, true)
      AND EXTRACT(hour FROM now() AT TIME ZONE z.tz)::int = p_local_hour
      -- Fatigue: one rhythm nudge per rolling week.
      AND NOT EXISTS (
        SELECT 1 FROM notification n
        WHERE n.user_id = p.id
          AND n.type = 'play_rhythm_nudge'
          AND n.created_at >= now() - interval '7 days'
      )
    ORDER BY p.id, pick.start_time ASC
    LIMIT 500
  LOOP
    v_day := lower(to_char(r.tomorrow, 'FMDay'));
    v_day_fr := CASE v_day
      WHEN 'monday' THEN 'lundi'      WHEN 'tuesday' THEN 'mardi'
      WHEN 'wednesday' THEN 'mercredi' WHEN 'thursday' THEN 'jeudi'
      WHEN 'friday' THEN 'vendredi'   WHEN 'saturday' THEN 'samedi'
      WHEN 'sunday' THEN 'dimanche' END;

    INSERT INTO public.notification (user_id, type, title, body, payload, target_id, priority)
    VALUES (
      r.user_id,
      'play_rhythm_nudge',
      CASE WHEN public.lt_user_is_fr(r.user_id)
        THEN 'Ton créneau du ' || v_day_fr || ' est libre'
        ELSE 'Your ' || initcap(v_day) || ' slot is open'
      END,
      CASE WHEN public.lt_user_is_fr(r.user_id)
        THEN 'Tu joues d''habitude le ' || v_day_fr || '. Une partie de '
          || COALESCE(r.sport_name, 'sport')
          || COALESCE(' à ' || r.location_name, '')
          || ' à ' || to_char(r.start_time, 'HH24:MI')
          || ' cherche encore des joueurs. Rejoins-la!'
        ELSE 'You usually play on ' || initcap(v_day) || 's. A '
          || COALESCE(r.sport_name, 'sports') || ' game'
          || COALESCE(' at ' || r.location_name, '')
          || ' at ' || to_char(r.start_time, 'FMHH12:MI AM')
          || ' still needs players. Tap to join.'
      END,
      jsonb_build_object(
        'matchId', r.match_id,
        'sportName', COALESCE(r.sport_name, ''),
        'matchDate', to_char(r.tomorrow, 'YYYY-MM-DD'),
        'startTime', to_char(r.start_time, 'HH24:MI'),
        'locationName', r.location_name
      ),
      r.match_id,
      'normal'
    );
    v_count := v_count + 1;
  END LOOP;

  RETURN v_count;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.send_play_rhythm_nudges(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.send_play_rhythm_nudges(integer) TO service_role;

DO $$
BEGIN
  PERFORM cron.unschedule('send-play-rhythm-nudges')
  WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'send-play-rhythm-nudges');
END $$;

SELECT cron.schedule(
  'send-play-rhythm-nudges',
  '0 * * * *',
  $$ SELECT public.send_play_rhythm_nudges(); $$
);

-- 3. Morning digest audience at local time --------------------------------------
-- Body from 20260501000001_morning_digest_opt_out.sql; changes: timezone
-- column, local-date dedupe, optional local-hour filter.
DROP FUNCTION IF EXISTS public.get_morning_digest_eligible_users();

CREATE FUNCTION public.get_morning_digest_eligible_users(p_local_hour integer DEFAULT NULL)
RETURNS TABLE (
  user_id                UUID,
  email                  TEXT,
  first_name             TEXT,
  preferred_locale       TEXT,
  lat                    DOUBLE PRECISION,
  lng                    DOUBLE PRECISION,
  max_travel_distance_km INT,
  sport_id               UUID,
  sport_name             TEXT,
  timezone               TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
  SELECT
    p.id                                                      AS user_id,
    p.email,
    p.first_name,
    COALESCE(p.preferred_locale, 'en-US')                    AS preferred_locale,
    extensions.ST_Y(pl.location::extensions.geometry)        AS lat,
    extensions.ST_X(pl.location::extensions.geometry)        AS lng,
    COALESCE(pl.max_travel_distance, 25)                     AS max_travel_distance_km,
    ps.sport_id,
    s.name                                                   AS sport_name,
    z.tz                                                     AS timezone
  FROM profile p
  JOIN player pl       ON pl.id      = p.id
  JOIN player_sport ps ON ps.player_id = p.id
  JOIN sport s         ON s.id        = ps.sport_id
  CROSS JOIN LATERAL (
    SELECT public.resolve_timezone(pl.timezone, pl.market_id) AS tz
  ) z
  LEFT JOIN notification_preference np
    ON  np.user_id           = p.id
    AND np.notification_type = 'morning_digest'
    AND np.channel           = 'email'
  WHERE p.onboarding_completed = TRUE
    AND p.email IS NOT NULL
    AND pl.location IS NOT NULL
    AND (np.id IS NULL OR np.enabled = TRUE)
    AND (
      p.last_morning_digest_sent_at IS NULL
      OR (p.last_morning_digest_sent_at AT TIME ZONE z.tz)::date < (now() AT TIME ZONE z.tz)::date
    )
    AND (
      p_local_hour IS NULL
      OR EXTRACT(hour FROM now() AT TIME ZONE z.tz)::int = p_local_hour
    )
$$;

REVOKE EXECUTE ON FUNCTION public.get_morning_digest_eligible_users(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_morning_digest_eligible_users(integer) TO service_role;

-- 4. Resume helper for the paused digest -----------------------------------------
-- Replaces re-running the DO block of 20260701000000, which pins 12:00 UTC.
-- Usage (in a migration): SELECT public.schedule_morning_digest();
CREATE OR REPLACE FUNCTION public.schedule_morning_digest(
  p_shard_count integer DEFAULT 6,
  p_local_hour  integer DEFAULT 7
)
RETURNS integer
LANGUAGE plpgsql
SET search_path = public, pg_catalog
AS $$
DECLARE
  k integer;
BEGIN
  IF p_shard_count < 1 OR p_shard_count > 30 THEN
    RAISE EXCEPTION 'p_shard_count must be between 1 and 30';
  END IF;
  IF p_local_hour < 0 OR p_local_hour > 23 THEN
    RAISE EXCEPTION 'p_local_hour must be between 0 and 23';
  END IF;

  PERFORM cron.unschedule(jobname)
  FROM cron.job
  WHERE jobname = 'send-morning-digest-daily'
     OR jobname LIKE 'send-morning-digest-shard-%';

  -- Hourly, shards 2 minutes apart: each run only sends to users whose local
  -- clock is at p_local_hour, so every zone gets it at the same local time.
  FOR k IN 0..(p_shard_count - 1) LOOP
    PERFORM cron.schedule(
      'send-morning-digest-shard-' || k,
      (2 * k) || ' * * * *',
      format(
        $cmd$
        SELECT net.http_post(
          url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'supabase_functions_url' LIMIT 1) || '/functions/v1/send-morning-digest',
          headers := jsonb_build_object(
            'Content-Type', 'application/json',
            'apikey', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'service_role_key' LIMIT 1)
          ),
          body := jsonb_build_object('shard_index', %s, 'shard_count', %s, 'local_hour', %s, 'triggered_at', now()::text),
          timeout_milliseconds := 300000
        );
        $cmd$,
        k, p_shard_count, p_local_hour
      )
    );
  END LOOP;

  RETURN p_shard_count;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.schedule_morning_digest(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.schedule_morning_digest(integer, integer) TO service_role;
