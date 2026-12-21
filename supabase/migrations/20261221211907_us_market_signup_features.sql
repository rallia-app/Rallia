-- ============================================================================
-- Migration: us_market_signup post-signup steps
-- Description:
--   The US city test continues after the account step with two more steps,
--   written through the existing PATCH route with the service role. The
--   sign-up itself is still counted at the email submit; these columns never
--   gate a row, and NULL means the step was skipped or never reached.
--
--   Step 5, "Turn on what you want": items shown in a per-visitor random order.
--     features = {"order": [key, ...], "enabled": [key, ...], "ms": int, "skipped": bool}
--     keys: matchmaking | leagues_tournaments | social_events | coaching
--   Step 6, two one-tap questions:
--     play_frequency: weekly | two_three | more
--     organizer:      no | friends | league_club | events
-- ============================================================================

ALTER TABLE public.us_market_signup
  ADD COLUMN IF NOT EXISTS features JSONB,
  ADD COLUMN IF NOT EXISTS play_frequency TEXT
    CHECK (play_frequency IN ('weekly', 'two_three', 'more')),
  ADD COLUMN IF NOT EXISTS organizer TEXT
    CHECK (organizer IN ('no', 'friends', 'league_club', 'events'));

COMMENT ON COLUMN public.us_market_signup.features IS
  'Step 5: {order: keys as shown, enabled: keys switched on, ms: time on step, skipped: bool}. NULL = never answered.';
COMMENT ON COLUMN public.us_market_signup.play_frequency IS
  'Step 6a "How often do you want to play?": weekly | two_three | more. NULL = skipped.';
COMMENT ON COLUMN public.us_market_signup.organizer IS
  'Step 6b "Do you organize games for others?": no | friends | league_club | events. NULL = skipped.';

-- Table-level grants already cover new columns (service_role only); no new function.
