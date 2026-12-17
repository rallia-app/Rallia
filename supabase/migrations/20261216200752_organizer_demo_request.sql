-- ============================================================================
-- Migration: organizer_demo_request table
-- Description:
--   Backs the demo request form on the organizer page (/[locale]/organizers).
--   One row per request. The profile questions help us prepare the demo and
--   the hands-on help for a first league or tournament.
--
--   Written only through the web route handler with the service role. No anon
--   or authenticated path: RLS on with no policy, grants revoked.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.organizer_demo_request (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name        TEXT NOT NULL,
  email            TEXT NOT NULL,
  email_normalized TEXT GENERATED ALWAYS AS (lower(btrim(email))) STORED,
  phone            TEXT,
  organization     TEXT,
  city             TEXT,
  organizer_type   TEXT NOT NULL
    CHECK (organizer_type IN ('volunteer', 'club', 'business', 'coach', 'other')),
  formats          TEXT[] NOT NULL DEFAULT '{}'
    CHECK (formats <@ ARRAY['league', 'tournament']::text[]),
  sports           TEXT[] NOT NULL DEFAULT '{}'
    CHECK (sports <@ ARRAY['tennis', 'pickleball', 'other']::text[]),
  player_count     TEXT
    CHECK (player_count IN ('under_16', '16_32', '33_64', 'over_64')),
  paid_events      TEXT
    CHECK (paid_events IN ('free', 'paid', 'both', 'unsure')),
  current_tools    TEXT,
  message          TEXT,
  -- Agreed to be contacted about the demo; the form cannot be sent without it.
  contact_consent  BOOLEAN NOT NULL,
  status           TEXT NOT NULL DEFAULT 'new'
    CHECK (status IN ('new', 'contacted', 'demo_scheduled', 'onboarded', 'not_a_fit')),
  source           TEXT,
  utm              JSONB,
  referrer_host    TEXT,
  locale           TEXT,
  ip_address       TEXT,
  user_agent       TEXT,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),

  CONSTRAINT organizer_demo_request_consent CHECK (contact_consent)
);

CREATE INDEX IF NOT EXISTS organizer_demo_request_created_idx
  ON public.organizer_demo_request (created_at DESC);
CREATE INDEX IF NOT EXISTS organizer_demo_request_email_idx
  ON public.organizer_demo_request (email_normalized);

COMMENT ON TABLE public.organizer_demo_request IS
  'Demo requests from the organizer page (/organizers). Written by the web route handler.';
COMMENT ON COLUMN public.organizer_demo_request.source IS
  'The ?source= query param of the shared link (facebook, email, ...).';

-- Grants (service role only; written through the web route handler) ----------
REVOKE ALL ON public.organizer_demo_request FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.organizer_demo_request TO service_role;

ALTER TABLE public.organizer_demo_request ENABLE ROW LEVEL SECURITY;
