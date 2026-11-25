-- ============================================================================
-- Migration: us_market_signup table
-- Description:
--   Backs the US city test (/us/[city]) on the web, January 2027. Visitors from
--   the San Diego and San Francisco ad cells complete a painted-door tennis
--   signup (format, level, ZIP, availability, email) before learning Rallia is
--   not open in their city. One row per completed signup; the reveal step later
--   fills notify / answer / invite_copied_at on the same row.
--
--   Lead-capture data written only through the web route handler with the
--   service role. No anon or authenticated path: RLS is enabled with no policy
--   for those roles and no grant, so the table is invisible to the API.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.us_market_signup (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  city             TEXT NOT NULL CHECK (city IN ('san-diego', 'san-francisco')),
  format           TEXT NOT NULL CHECK (format IN ('singles', 'doubles', 'both')),
  level            NUMERIC(2, 1) NOT NULL CHECK (level BETWEEN 1.5 AND 7.0),
  postal_code      TEXT NOT NULL CHECK (postal_code ~ '^[0-9]{5}$'),
  -- [{"day": 0-6, "slot": "am" | "pm" | "ev"}, ...] as tapped in the grid.
  availability     JSONB NOT NULL DEFAULT '[]'::jsonb,
  first_name       TEXT NOT NULL,
  email            TEXT NOT NULL,
  email_normalized TEXT GENERATED ALWAYS AS (lower(btrim(email))) STORED,
  locale           TEXT,
  utm              JSONB,
  referrer_host    TEXT,
  ip_address       TEXT,
  user_agent       TEXT,
  -- Filled at the reveal step; NULL means the visitor never answered.
  notify           BOOLEAN,
  answer           TEXT,
  invite_copied_at TIMESTAMPTZ,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),

  CONSTRAINT us_market_signup_city_email_unique UNIQUE (city, email_normalized)
);

CREATE INDEX IF NOT EXISTS us_market_signup_city_level_created_idx
  ON public.us_market_signup (city, level, created_at);

COMMENT ON TABLE public.us_market_signup IS
  'Completed painted-door signups from the US city test (/us/[city]). '
  'Source of truth for the test: completed signups per city, plus the '
  'post-reveal answers (notify, free-text answer, invite copied).';
COMMENT ON COLUMN public.us_market_signup.availability IS
  'Array of {day: 0 (Mon) to 6 (Sun), slot: am | pm | ev} cells tapped in the grid.';
COMMENT ON COLUMN public.us_market_signup.answer IS
  'Free text: "How do you find people to play with today?", asked after the reveal.';

-- Grants (service role only; written through the web route handler) ----------
-- Default privileges hand new public tables to anon/authenticated; take them back.
REVOKE ALL ON public.us_market_signup FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.us_market_signup TO service_role;

-- RLS: enabled with no policies, so anon and authenticated see nothing -------
ALTER TABLE public.us_market_signup ENABLE ROW LEVEL SECURITY;

-- updated_at ------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.us_market_signup_set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS us_market_signup_set_updated_at ON public.us_market_signup;
CREATE TRIGGER us_market_signup_set_updated_at
  BEFORE UPDATE ON public.us_market_signup
  FOR EACH ROW EXECUTE FUNCTION public.us_market_signup_set_updated_at();
