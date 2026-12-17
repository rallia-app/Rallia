-- ============================================================================
-- Migration: tennis_survey_response table
-- Description:
--   Backs the recreational tennis study on the web (/[locale]/sondage-tennis),
--   first run in Montreal for the 2027 season (lessons, semi-private and small
--   group demand). One row per completed survey.
--
--   Answers live in a JSONB document validated by the route handler, keyed by
--   survey_version, so the questionnaire can change without a migration.
--   Contact fields are pulled out because they carry consent.
--
--   Written only through the web route handler with the service role. No anon
--   or authenticated path: RLS on with no policy, grants revoked.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.tennis_survey_response (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  survey_slug      TEXT NOT NULL,
  survey_version   INT NOT NULL,
  answers          JSONB NOT NULL,
  email            TEXT,
  email_normalized TEXT GENERATED ALWAYS AS (lower(btrim(email))) STORED,
  -- Express consent to be emailed about the offer, captured with the email.
  contact_consent  BOOLEAN NOT NULL DEFAULT false,
  -- Agreed to a 15-minute follow-up call; only possible with an email.
  call_ok          BOOLEAN NOT NULL DEFAULT false,
  comment          TEXT,
  source           TEXT,
  utm              JSONB,
  referrer_host    TEXT,
  locale           TEXT,
  ip_address       TEXT,
  user_agent       TEXT,
  duration_seconds INT,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),

  CONSTRAINT tennis_survey_response_email_needs_consent
    CHECK (email IS NULL OR contact_consent),
  CONSTRAINT tennis_survey_response_call_needs_email
    CHECK (NOT call_ok OR email IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS tennis_survey_response_slug_created_idx
  ON public.tennis_survey_response (survey_slug, created_at);

COMMENT ON TABLE public.tennis_survey_response IS
  'Completed responses to the web tennis study (/sondage-tennis). Answers are a '
  'JSONB document whose shape is defined by survey_version in apps/web/lib/tennis-survey.';
COMMENT ON COLUMN public.tennis_survey_response.source IS
  'The ?source= query param of the shared link (facebook, club, share, ...).';

-- Grants (service role only; written through the web route handler) ----------
REVOKE ALL ON public.tennis_survey_response FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.tennis_survey_response TO service_role;

ALTER TABLE public.tennis_survey_response ENABLE ROW LEVEL SECURITY;
