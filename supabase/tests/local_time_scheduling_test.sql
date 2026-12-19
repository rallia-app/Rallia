-- ============================================
-- Local-time scheduling: time zone resolution, play-rhythm nudge, digest audience
-- ============================================
-- Covers 20261214231607_local_time_scheduling (needs 20261214224448_market_entity).
--
--   * resolve_timezone keeps a valid zone, falls back to the market, then Toronto
--   * the play-rhythm nudge goes only to players whose local clock is at the
--     requested hour, about a game on THEIR tomorrow
--   * the digest audience filters on local hour and dedupes on the local date
--   * the three jobs are callable by service_role only
--
-- Run against a seeded local stack:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/local_time_scheduling_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

-- 1. resolve_timezone
DO $$
DECLARE v_sf uuid := (SELECT id FROM public.market WHERE slug = 'san-francisco');
BEGIN
  IF public.resolve_timezone('Europe/Paris', v_sf) <> 'Europe/Paris' THEN
    RAISE EXCEPTION 'FAIL 1: a valid zone should win over the market';
  END IF;
  IF public.resolve_timezone('Not/AZone', v_sf) <> 'America/Los_Angeles' THEN
    RAISE EXCEPTION 'FAIL 1: an invalid zone should fall back to the market';
  END IF;
  IF public.resolve_timezone(NULL, NULL) <> 'America/Toronto' THEN
    RAISE EXCEPTION 'FAIL 1: no zone and no market should give Toronto';
  END IF;
  RAISE NOTICE 'PASS 1: resolve_timezone';
END $$;

-- Fixture: a player whose zone is Los Angeles and a rival host.
CREATE TEMP TABLE _fx ON COMMIT DROP AS
SELECT p.id AS player_id, ps.sport_id, prs.rating_score_id
FROM public.player p
JOIN public.profile pr ON pr.id = p.id
JOIN public.player_sport ps ON ps.player_id = p.id AND ps.is_active
JOIN public.player_rating_score prs ON prs.id = ps.active_rating_score_id
WHERE pr.onboarding_completed AND pr.email IS NOT NULL AND p.location IS NOT NULL
ORDER BY p.id
LIMIT 1;

DO $$
BEGIN
  IF (SELECT count(*) FROM _fx) <> 1 THEN
    RAISE EXCEPTION 'FAIL fixture: no onboarded player with a rated sport';
  END IF;
END $$;

UPDATE public.player SET timezone = 'America/Los_Angeles', push_notifications_enabled = true
WHERE id = (SELECT player_id FROM _fx);
DELETE FROM public.notification
WHERE user_id = (SELECT player_id FROM _fx) AND type = 'play_rhythm_nudge';
-- The momentum gate drops this type when it is switched off; switch it on here.
UPDATE public.admin_settings SET value = '{"enabled": true, "rollout_pct": 100}'::jsonb
WHERE key = 'momentum_play_rhythm_nudge';
INSERT INTO public.admin_settings (key, value)
SELECT 'momentum_play_rhythm_nudge', '{"enabled": true, "rollout_pct": 100}'::jsonb
WHERE NOT EXISTS (SELECT 1 FROM public.admin_settings WHERE key = 'momentum_play_rhythm_nudge');

-- 2. player_timezone
DO $$
BEGIN
  IF public.player_timezone((SELECT player_id FROM _fx)) <> 'America/Los_Angeles' THEN
    RAISE EXCEPTION 'FAIL 2: player_timezone should return the device zone';
  END IF;
  IF public.player_timezone(gen_random_uuid()) <> 'America/Toronto' THEN
    RAISE EXCEPTION 'FAIL 2: an unknown player should give Toronto';
  END IF;
  RAISE NOTICE 'PASS 2: player_timezone';
END $$;

-- 3. Play-rhythm nudge at local time
DO $$
DECLARE
  v_player uuid := (SELECT player_id FROM _fx);
  v_sport uuid := (SELECT sport_id FROM _fx);
  v_rating uuid := (SELECT rating_score_id FROM _fx);
  v_host uuid;
  v_fac uuid;
  v_tomorrow date := (now() AT TIME ZONE 'America/Los_Angeles')::date + 1;
  v_la_hour int := EXTRACT(hour FROM now() AT TIME ZONE 'America/Los_Angeles')::int;
  v_sent int;
  v_payload jsonb;
BEGIN
  SELECT id INTO v_host FROM public.player WHERE id <> v_player ORDER BY id LIMIT 1;
  SELECT id INTO v_fac FROM public.facility WHERE is_active ORDER BY id LIMIT 1;

  DELETE FROM public.player_availability WHERE player_id = v_player;
  INSERT INTO public.player_availability (player_id, day, hour_of_day, is_active, last_confirmed_at)
  VALUES (v_player, lower(to_char(v_tomorrow, 'FMDay'))::public.day_enum, 18, true, now());

  INSERT INTO public.player_favorite_facility (player_id, facility_id, sport_id)
  VALUES (v_player, v_fac, v_sport)
  ON CONFLICT DO NOTHING;

  INSERT INTO public.match (created_by, sport_id, facility_id, location_type, match_date, start_time,
                            end_time, visibility, format, min_rating_score_id, timezone)
  VALUES (v_host, v_sport, v_fac, 'facility', v_tomorrow, '18:00', '19:30', 'public', 'singles',
          v_rating, 'America/Los_Angeles');

  -- Not their local hour: nothing for this player.
  PERFORM public.send_play_rhythm_nudges((v_la_hour + 1) % 24);
  IF EXISTS (SELECT 1 FROM public.notification WHERE user_id = v_player AND type = 'play_rhythm_nudge') THEN
    RAISE EXCEPTION 'FAIL 3: nudged a player outside their local hour';
  END IF;

  -- Their local hour: one nudge, about their tomorrow.
  v_sent := public.send_play_rhythm_nudges(v_la_hour);
  SELECT payload INTO v_payload FROM public.notification
  WHERE user_id = v_player AND type = 'play_rhythm_nudge';
  IF v_payload IS NULL THEN
    RAISE EXCEPTION 'FAIL 3: no nudge at the player''s local hour (sent %)', v_sent;
  END IF;
  IF v_payload->>'matchDate' <> to_char(v_tomorrow, 'YYYY-MM-DD') THEN
    RAISE EXCEPTION 'FAIL 3: nudge was about %, expected local tomorrow %', v_payload->>'matchDate', v_tomorrow;
  END IF;

  -- Weekly fatigue still holds.
  PERFORM public.send_play_rhythm_nudges(v_la_hour);
  IF (SELECT count(*) FROM public.notification WHERE user_id = v_player AND type = 'play_rhythm_nudge') <> 1 THEN
    RAISE EXCEPTION 'FAIL 3: a second nudge went out within the week';
  END IF;
  RAISE NOTICE 'PASS 3: play-rhythm nudge at local time';
END $$;

-- 4. Digest audience at local time
DO $$
DECLARE
  v_player uuid := (SELECT player_id FROM _fx);
  v_la_hour int := EXTRACT(hour FROM now() AT TIME ZONE 'America/Los_Angeles')::int;
  v_la_midnight timestamptz := date_trunc('day', now() AT TIME ZONE 'America/Los_Angeles') AT TIME ZONE 'America/Los_Angeles';
BEGIN
  DELETE FROM public.notification_preference WHERE user_id = v_player AND notification_type = 'morning_digest';
  UPDATE public.profile SET last_morning_digest_sent_at = NULL WHERE id = v_player;

  IF NOT EXISTS (SELECT 1 FROM public.get_morning_digest_eligible_users(v_la_hour)
                 WHERE user_id = v_player AND timezone = 'America/Los_Angeles') THEN
    RAISE EXCEPTION 'FAIL 4: player missing at their local hour, or wrong zone';
  END IF;
  IF EXISTS (SELECT 1 FROM public.get_morning_digest_eligible_users((v_la_hour + 1) % 24)
             WHERE user_id = v_player) THEN
    RAISE EXCEPTION 'FAIL 4: player returned outside their local hour';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.get_morning_digest_eligible_users() WHERE user_id = v_player) THEN
    RAISE EXCEPTION 'FAIL 4: no hour filter should return the player';
  END IF;

  -- Sent earlier today (local): not again.
  UPDATE public.profile SET last_morning_digest_sent_at = v_la_midnight + interval '1 minute' WHERE id = v_player;
  IF EXISTS (SELECT 1 FROM public.get_morning_digest_eligible_users() WHERE user_id = v_player) THEN
    RAISE EXCEPTION 'FAIL 4: already sent today (local) but returned again';
  END IF;

  -- Sent yesterday (local), even if that is the same UTC date: eligible.
  UPDATE public.profile SET last_morning_digest_sent_at = v_la_midnight - interval '1 minute' WHERE id = v_player;
  IF NOT EXISTS (SELECT 1 FROM public.get_morning_digest_eligible_users() WHERE user_id = v_player) THEN
    RAISE EXCEPTION 'FAIL 4: sent yesterday (local) but not eligible today';
  END IF;
  RAISE NOTICE 'PASS 4: digest audience at local time';
END $$;

-- 5. Grants
DO $$
BEGIN
  IF has_function_privilege('anon', 'public.get_morning_digest_eligible_users(integer)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.get_morning_digest_eligible_users(integer)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.send_play_rhythm_nudges(integer)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.schedule_morning_digest(integer, integer)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.player_timezone(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL 5: a job or the digest audience is callable by players';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.get_morning_digest_eligible_users(integer)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL 5: service_role lost the digest audience';
  END IF;
  RAISE NOTICE 'PASS 5: grants';
END $$;

-- 6. Cron
DO $$
BEGIN
  IF (SELECT schedule FROM cron.job WHERE jobname = 'send-play-rhythm-nudges') <> '0 * * * *' THEN
    RAISE EXCEPTION 'FAIL 6: play-rhythm job should run hourly';
  END IF;
  RAISE NOTICE 'PASS 6: cron';
END $$;

-- 7. Digest resume helper (rolled back, the digest stays paused)
DO $$
DECLARE v_cmd text;
BEGIN
  PERFORM public.schedule_morning_digest(3, 7);
  IF (SELECT count(*) FROM cron.job WHERE jobname LIKE 'send-morning-digest-shard-%') <> 3 THEN
    RAISE EXCEPTION 'FAIL 7: expected 3 shard jobs';
  END IF;
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname LIKE 'send-morning-digest-shard-%'
             AND schedule NOT LIKE '% * * * *') THEN
    RAISE EXCEPTION 'FAIL 7: shard jobs should run hourly';
  END IF;
  SELECT command INTO v_cmd FROM cron.job WHERE jobname = 'send-morning-digest-shard-2';
  IF v_cmd NOT LIKE '%''local_hour'', 7%' OR v_cmd NOT LIKE '%''shard_index'', 2%' THEN
    RAISE EXCEPTION 'FAIL 7: shard 2 does not post local_hour 7: %', v_cmd;
  END IF;
  PERFORM public.schedule_morning_digest(2, 7);
  IF (SELECT count(*) FROM cron.job WHERE jobname LIKE 'send-morning-digest-shard-%') <> 2 THEN
    RAISE EXCEPTION 'FAIL 7: rescheduling should replace the old shards';
  END IF;
  RAISE NOTICE 'PASS 7: schedule_morning_digest';
END $$;

ROLLBACK;
