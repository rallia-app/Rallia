-- ============================================
-- Time zone fallbacks outside Eastern time
-- ============================================
-- Covers 20261215190415_toronto_timezone_fallbacks (needs market_entity and
-- local_time_scheduling).
--
--   * lt_format_date_fr formats in the zone it is given; one argument stays Toronto
--   * a facility saved without a zone takes its market's
--   * sessions without a client zone take the venue's, then the organizer's
--   * a custom-place casual game takes the host's zone
--   * the closing-soon push prints the tournament's local date
--
-- Run against a seeded local stack:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/toronto_timezone_fallbacks_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

-- 1. lt_format_date_fr: 2026-03-01 06:00 UTC is March 1 in Toronto, Feb 28 in LA.
DO $$
BEGIN
  IF public.lt_format_date_fr('2026-03-01 06:00Z'::timestamptz) <> '1er mars' THEN
    RAISE EXCEPTION 'FAIL 1: one-argument form should stay on Toronto, got %',
      public.lt_format_date_fr('2026-03-01 06:00Z'::timestamptz);
  END IF;
  IF public.lt_format_date_fr('2026-03-01 06:00Z'::timestamptz, 'America/Los_Angeles') <> '28 février' THEN
    RAISE EXCEPTION 'FAIL 1: LA form should give 28 février, got %',
      public.lt_format_date_fr('2026-03-01 06:00Z'::timestamptz, 'America/Los_Angeles');
  END IF;
  RAISE NOTICE 'PASS 1: lt_format_date_fr';
END $$;

-- Fixtures: a non-admin host and a non-admin rival, a facility moved to San Francisco.
CREATE TEMP TABLE _fx ON COMMIT DROP AS
SELECT
  (SELECT ps.player_id FROM public.player_sport ps
    WHERE ps.is_active AND NOT public.is_admin(ps.player_id)
    ORDER BY ps.player_id LIMIT 1) AS host,
  (SELECT ps.player_id FROM public.player_sport ps
    WHERE ps.is_active AND NOT public.is_admin(ps.player_id)
      AND ps.player_id > (SELECT x.player_id FROM public.player_sport x
                           WHERE x.is_active AND NOT public.is_admin(x.player_id)
                           ORDER BY x.player_id LIMIT 1)
    ORDER BY ps.player_id LIMIT 1) AS rival,
  (SELECT ps.sport_id FROM public.player_sport ps
    WHERE ps.is_active AND NOT public.is_admin(ps.player_id)
    ORDER BY ps.player_id LIMIT 1) AS sport_id,
  (SELECT f.id FROM public.facility f ORDER BY f.id LIMIT 1) AS facility_id;

DO $$
BEGIN
  IF (SELECT host IS NULL OR rival IS NULL OR facility_id IS NULL OR host = rival FROM _fx) THEN
    RAISE EXCEPTION 'FAIL fixture: need two non-admin players and a facility';
  END IF;
END $$;

-- Host lives in San Francisco with no device zone.
UPDATE public.player SET latitude = 37.7749, longitude = -122.4194, timezone = NULL
WHERE id = (SELECT host FROM _fx);

-- 2. Facility trigger fills a missing zone from the market.
UPDATE public.facility
   SET timezone = NULL,
       location = extensions.ST_SetSRID(extensions.ST_MakePoint(-122.4194, 37.7749), 4326)::extensions.geography
 WHERE id = (SELECT facility_id FROM _fx);

DO $$
DECLARE v_tz text := (SELECT timezone FROM public.facility WHERE id = (SELECT facility_id FROM _fx));
BEGIN
  IF v_tz IS DISTINCT FROM 'America/Los_Angeles' THEN
    RAISE EXCEPTION 'FAIL 2: SF facility without a zone should get America/Los_Angeles, got %', v_tz;
  END IF;
  RAISE NOTICE 'PASS 2: facility zone from market';
END $$;

-- 3. Session default zone: venue first, then the organizer.
INSERT INTO public.leagues (id, name, sport_id, organizer_id, facility_id)
SELECT '00000000-0000-4000-8000-0000000000a1', 'TZ league venue', sport_id, host, facility_id FROM _fx;
INSERT INTO public.leagues (id, name, sport_id, organizer_id)
SELECT '00000000-0000-4000-8000-0000000000a2', 'TZ league no venue', sport_id, host FROM _fx;
INSERT INTO public.seasons (id, league_id, name, start_date, end_date) VALUES
  ('00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000a1', 'S1', current_date, current_date + 60),
  ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a2', 'S2', current_date, current_date + 60);

DO $$
BEGIN
  IF public.lt_session_default_timezone('00000000-0000-4000-8000-0000000000b1', NULL) <> 'America/Los_Angeles' THEN
    RAISE EXCEPTION 'FAIL 3: league venue in SF should give America/Los_Angeles';
  END IF;
  IF public.lt_session_default_timezone('00000000-0000-4000-8000-0000000000b2', NULL) <> 'America/Los_Angeles' THEN
    RAISE EXCEPTION 'FAIL 3: no venue, SF organizer should give America/Los_Angeles, got %',
      public.lt_session_default_timezone('00000000-0000-4000-8000-0000000000b2', NULL);
  END IF;
  IF has_function_privilege('authenticated', 'public.lt_session_default_timezone(uuid, uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL 3: lt_session_default_timezone should not be callable by clients';
  END IF;
  RAISE NOTICE 'PASS 3: session default zone';
END $$;

-- 4. Casual game at a custom place takes the host's zone.
SELECT set_config('request.jwt.claims', json_build_object('sub', host, 'role', 'authenticated')::text, true)
FROM _fx;

DO $$
DECLARE
  v_match uuid;
  v_tz text;
  v_start time;
BEGIN
  SELECT public.create_casual_match(
    p_sport_id      => fx.sport_id,
    p_slot_start    => date_trunc('day', now()) + interval '3 days' + interval '17 hours',
    p_player_ids    => ARRAY[fx.host, fx.rival],
    p_location_name => 'Golden Gate Park courts'
  ) INTO v_match FROM _fx fx;

  SELECT timezone, start_time INTO v_tz, v_start FROM public.match WHERE id = v_match;
  IF v_tz <> 'America/Los_Angeles' THEN
    RAISE EXCEPTION 'FAIL 4: custom-place game should be in America/Los_Angeles, got %', v_tz;
  END IF;
  IF v_start <> time '09:00' THEN
    RAISE EXCEPTION 'FAIL 4: 17:00 UTC should be 09:00 in LA, got %', v_start;
  END IF;
  RAISE NOTICE 'PASS 4: casual game zone';
END $$;

SELECT set_config('request.jwt.claims', '', true);

-- 5. Closing-soon push prints the SF tournament's local date.
INSERT INTO public.tournaments (id, name, sport_id, max_participants, start_date, end_date,
                                organizer_id, facility_id, status, registration_closes_at)
SELECT '00000000-0000-4000-8000-0000000000c1', 'TZ open', sport_id, 16,
       '2030-03-10 17:00Z', '2030-03-11 01:00Z', host, facility_id,
       'registration_open', '2030-03-01 06:00Z'
FROM _fx;

INSERT INTO public.notification (user_id, type, title, body, target_id)
SELECT rival, 'tournament_registration_open', 'x', 'x', '00000000-0000-4000-8000-0000000000c1' FROM _fx;
INSERT INTO public.tournament_closing_fanout_job (tournament_id)
VALUES ('00000000-0000-4000-8000-0000000000c1');

DO $$
DECLARE v_body text;
BEGIN
  PERFORM public.process_tournament_closing_soon_fanout();
  SELECT body INTO v_body FROM public.notification
   WHERE type = 'tournament_registration_closing_soon'
     AND target_id = '00000000-0000-4000-8000-0000000000c1'
     AND user_id = (SELECT rival FROM _fx);
  IF v_body IS NULL THEN
    RAISE EXCEPTION 'FAIL 5: no closing-soon notification';
  END IF;
  IF v_body NOT LIKE '%Feb 28%' AND v_body NOT LIKE '%28 février%' THEN
    RAISE EXCEPTION 'FAIL 5: expected the LA date (Feb 28), got %', v_body;
  END IF;
  RAISE NOTICE 'PASS 5: closing-soon local date';
END $$;

ROLLBACK;
