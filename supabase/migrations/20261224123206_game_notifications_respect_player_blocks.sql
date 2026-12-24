-- ============================================================================
-- Game notifications respect player blocks
--
-- Follows 20261224010057_games_respect_player_blocks: joining was refused, but a
-- blocked player could still be pushed about the game (nearby, group, last-minute,
-- play-rhythm, invitation, invite reminder, spot opened).
--
--   1. block_notification_gate: drops those types when the player and the host
--      have blocked each other. On the table itself because they are sent from SQL
--      jobs, edge functions and the app. Same official-game exemption as
--      match_participant_block_guard. News about a shared game still goes out.
--   2. send_play_rhythm_nudges offers another game instead of the blocked one, and
--      send_unfilled_host_recovery counts what the host's list will show.
--
-- Function bodies are copied from their latest migration (named above each) with
-- only the block lines added. Signatures are unchanged, so grants are kept.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.tg_block_notification_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM public.match m
        JOIN public.player_block b
          ON (b.player_id = m.created_by AND b.blocked_player_id = NEW.user_id)
          OR (b.player_id = NEW.user_id AND b.blocked_player_id = m.created_by)
        WHERE m.id = NEW.target_id
          AND NOT EXISTS (SELECT 1 FROM public.tournament_matches tm WHERE tm.match_id = m.id)
          AND NOT EXISTS (SELECT 1 FROM public.session_matches sm WHERE sm.match_id = m.id)
    ) THEN
        RETURN NULL;  -- silently skip, the sender is not told
    END IF;
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION public.tg_block_notification_gate() IS
'Drops a notification that offers a game when the recipient and the host have blocked each other (either direction). The sender is not told.';

DROP TRIGGER IF EXISTS block_notification_gate ON public.notification;
CREATE TRIGGER block_notification_gate
    BEFORE INSERT ON public.notification
    FOR EACH ROW
    WHEN (NEW.type IN (
        'nearby_match_available', 'match_new_available', 'match_last_minute_spots',
        'play_rhythm_nudge', 'match_invitation', 'match_spot_opened'
    ))
    EXECUTE FUNCTION public.tg_block_notification_gate();

-- send_play_rhythm_nudges (body from 20261214231607_local_time_scheduling.sql)
CREATE OR REPLACE FUNCTION public.send_play_rhythm_nudges(p_local_hour integer DEFAULT 9)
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
        AND NOT EXISTS (
          SELECT 1 FROM public.player_block b
          WHERE (b.player_id = p.id AND b.blocked_player_id = m.created_by)
             OR (b.player_id = m.created_by AND b.blocked_player_id = p.id)
        )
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

-- send_unfilled_host_recovery (body from 20260816240000_touche_pour_copy_sweep.sql)
CREATE OR REPLACE FUNCTION public.send_unfilled_host_recovery()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_count integer := 0;
  v_alt_matches integer;
  v_host_rating uuid;
  v_host_gender public.gender_enum;
  v_radius_km integer;
  v_blocked uuid[];
  v_title text;
  v_body text;
  r record;
BEGIN
  FOR r IN
    SELECT
      m.id, m.created_by, m.sport_id, m.facility_id, m.match_date,
      m.start_time, m.end_time, m.preferred_opponent_gender, m.player_expectation,
      sp.name AS sport_name,
      (m.match_date + m.start_time)
        AT TIME ZONE COALESCE(f.timezone, m.timezone, 'UTC') AS start_ts
    FROM public.match m
    LEFT JOIN public.facility f ON f.id = m.facility_id
    JOIN public.sport sp ON sp.id = m.sport_id
    WHERE m.unfilled_recovery_sent_at IS NULL
      AND m.cancelled_at IS NULL
      AND COALESCE(m.is_auto_generated, false) = false
      -- Window filter must live in WHERE (not post-LIMIT) or a backlog of
      -- other unfilled matches can starve the eligible ones.
      AND (m.match_date + m.start_time)
            AT TIME ZONE COALESCE(f.timezone, m.timezone, 'UTC')
          BETWEEN now() - interval '6 hours' AND now()
      AND (SELECT count(*) FROM match_participant mp
            WHERE mp.match_id = m.id AND mp.status = 'joined')
          < CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END
    LIMIT 100
  LOOP

    -- The host's level, gender and radius define the filters the tap will
    -- apply, so resolve them once and reuse them for both the count and the
    -- payload. The radius is bucketed to a value the filter can express.
    SELECT prs.rating_score_id INTO v_host_rating
    FROM public.player_sport ps
    JOIN public.player_rating_score prs ON prs.id = ps.active_rating_score_id
    WHERE ps.player_id = r.created_by AND ps.sport_id = r.sport_id
    LIMIT 1;

    SELECT p.gender,
           CASE
             WHEN LEAST(COALESCE(p.max_travel_distance, 10), 10) >= 10 THEN 10
             WHEN LEAST(COALESCE(p.max_travel_distance, 10), 10) >= 5  THEN 5
             ELSE 2
           END
      INTO v_host_gender, v_radius_km
    FROM public.player p WHERE p.id = r.created_by;

    v_blocked := private.blocked_player_ids(r.created_by);

    SELECT count(*) INTO v_alt_matches
    FROM public.match m2
    JOIN public.facility f2 ON f2.id = m2.facility_id
    WHERE m2.visibility = 'public'
      AND m2.cancelled_at IS NULL
      AND m2.sport_id = r.sport_id
      AND m2.created_by != r.created_by
      AND m2.created_by <> ALL (v_blocked)
      -- dateRange = 'week'. The date bounds alone are not enough: they admit a
      -- game earlier today that has already started, which the screen does not
      -- list, so the start time has to be in the future too.
      AND m2.match_date >= (now() AT TIME ZONE COALESCE(m2.timezone, 'UTC'))::date
      AND m2.match_date <= (now() AT TIME ZONE COALESCE(m2.timezone, 'UTC'))::date
                           + INTERVAL '7 days'
      AND (m2.match_date + m2.start_time)
            AT TIME ZONE COALESCE(f2.timezone, m2.timezone, 'UTC') > now()
      -- Deliberately stricter than the screen: never count a game that is full.
      AND (SELECT count(*) FROM match_participant mp2
            WHERE mp2.match_id = m2.id AND mp2.status = 'joined')
          < CASE WHEN m2.format = 'doubles' THEN 4 ELSE 2 END
      AND NOT EXISTS (
        SELECT 1 FROM match_participant mp3
        WHERE mp3.match_id = m2.id AND mp3.player_id = r.created_by
      )
      -- rating = [host's score id]; a host with no rating sends no rating
      -- filter, so the count must not apply one either.
      AND (
        v_host_rating IS NULL
        OR m2.min_rating_score_id = v_host_rating
      )
      -- Mirrors the RPC's p_user_gender eligibility rule.
      AND (
        m2.preferred_opponent_gender IS NULL
        OR m2.preferred_opponent_gender = v_host_gender
      )
      -- distance = v_radius_km
      AND EXISTS (
        SELECT 1 FROM public.player ph
        WHERE ph.id = r.created_by
          AND ph.location IS NOT NULL
          AND f2.location IS NOT NULL
          AND extensions.ST_DWithin(ph.location, f2.location, v_radius_km * 1000)
      );

    IF public.lt_user_is_fr(r.created_by) THEN
      v_title := 'Ta partie ne s''est pas remplie';
      v_body := CASE
        WHEN v_alt_matches >= 1 THEN
          'Ça arrive. Il y a ' || v_alt_matches
          || CASE WHEN v_alt_matches > 1 THEN ' parties ouvertes' ELSE ' partie ouverte' END
          || ' près de toi dans les prochains jours. Trouve-toi la prochaine!'
        ELSE
          'Ça arrive. Va voir les parties ouvertes et remets-toi en jeu.'
      END;
    ELSE
      v_title := 'Your game didn''t fill this time';
      v_body := CASE
        WHEN v_alt_matches >= 1 THEN
          'It happens. There ' || CASE WHEN v_alt_matches > 1
            THEN 'are ' || v_alt_matches || ' open games'
            ELSE 'is 1 open game' END
          || ' near you in the coming days. Tap to find your next one.'
        ELSE
          'It happens. Tap to browse open games and get back out there.'
      END;
    END IF;

    INSERT INTO public.notification (user_id, type, title, body, payload, target_id, priority)
    VALUES (
      r.created_by,
      'match_unfilled_recovery',
      v_title,
      v_body,
      jsonb_build_object(
        'matchId', r.id,
        'sportName', COALESCE(r.sport_name, ''),
        'matchDate', to_char(r.match_date, 'YYYY-MM-DD'),
        'startTime', to_char(r.start_time, 'HH24:MI'),
        'openMatchCount', v_alt_matches,
        -- Everything the tap needs to reproduce the counted set.
        'sportId', r.sport_id,
        'ratingScoreId', v_host_rating,
        'distanceKm', v_radius_km,
        'dateRange', 'week',
        'spotsAvailable', 'any'
      ),
      r.id,
      'high'
    );

    UPDATE public.match SET unfilled_recovery_sent_at = now() WHERE id = r.id;
    v_count := v_count + 1;
  END LOOP;

  RETURN v_count;
END;
$function$;
