-- ============================================================================
-- Migration: us_market_signup find_methods
-- Description:
--   The reveal's last question, "How do you find people to play with today?",
--   becomes a multi-select. find_methods holds the picked keys; answer keeps
--   the free text, now only the "Other" detail. NULL = never answered.
--   keys: facebook_groups | club_league | friends | apps | at_courts | struggle | other
-- ============================================================================

ALTER TABLE public.us_market_signup
  ADD COLUMN IF NOT EXISTS find_methods TEXT[]
    CHECK (
      find_methods <@ ARRAY[
        'facebook_groups', 'club_league', 'friends', 'apps', 'at_courts', 'struggle', 'other'
      ]::TEXT[]
    );

COMMENT ON COLUMN public.us_market_signup.find_methods IS
  'Reveal question "How do you find people to play with today?", multi-select keys. NULL = not answered.';
COMMENT ON COLUMN public.us_market_signup.answer IS
  'Free text for the "Other" choice of find_methods (older rows: the whole free-text answer).';

-- Table-level grants already cover new columns (service_role only); no new function.
