-- Coach profiles: solo coaches apply on web, a Rallia admin approves them.

CREATE TYPE public.coach_status AS ENUM ('pending', 'approved', 'rejected', 'suspended');

CREATE TABLE public.coach_profile (
  id               uuid PRIMARY KEY REFERENCES public.profile(id) ON DELETE CASCADE,
  status           public.coach_status NOT NULL DEFAULT 'pending',
  headline         text NOT NULL CHECK (char_length(headline) BETWEEN 3 AND 80),
  bio              text NOT NULL CHECK (char_length(bio) BETWEEN 20 AND 2000),
  sport_ids        uuid[] NOT NULL CHECK (cardinality(sport_ids) >= 1),
  city             text NOT NULL CHECK (char_length(city) BETWEEN 2 AND 80),
  languages        text[] NOT NULL DEFAULT '{}',
  years_experience smallint CHECK (years_experience BETWEEN 0 AND 80),
  certifications   text CHECK (char_length(certifications) <= 500),
  website_url      text CHECK (char_length(website_url) <= 300),
  submitted_at     timestamptz NOT NULL DEFAULT now(),
  reviewed_at      timestamptz,
  reviewed_by      uuid REFERENCES public.profile(id) ON DELETE SET NULL,
  review_note      text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX coach_profile_status_idx ON public.coach_profile (status, submitted_at DESC);

ALTER TABLE public.coach_profile ENABLE ROW LEVEL SECURITY;

CREATE POLICY coach_profile_select_public ON public.coach_profile
  FOR SELECT TO anon
  USING (status = 'approved');

CREATE POLICY coach_profile_select_authenticated ON public.coach_profile
  FOR SELECT TO authenticated
  USING (
    status = 'approved'
    OR id = (SELECT auth.uid())
    OR (SELECT public.is_admin())
  );

-- Writes go through the RPCs below only.
REVOKE ALL ON public.coach_profile FROM anon, authenticated;
GRANT SELECT ON public.coach_profile TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.coach_profile TO service_role;

-- ---------------------------------------------------------------------------
-- coach_submit_application: create or edit the caller's coach profile.
-- New and rejected profiles go (back) to 'pending'; approved stay approved.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.coach_submit_application(
  p_first_name       text,
  p_last_name        text,
  p_headline         text,
  p_bio              text,
  p_sport_ids        uuid[],
  p_city             text,
  p_languages        text[] DEFAULT '{}',
  p_years_experience integer DEFAULT NULL,
  p_certifications   text DEFAULT NULL,
  p_website_url      text DEFAULT NULL
)
RETURNS public.coach_profile
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_existing public.coach_profile;
  v_sports   uuid[];
  v_langs    text[];
  v_row      public.coach_profile;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profile WHERE id = v_uid) THEN
    RAISE EXCEPTION 'PROFILE_NOT_FOUND';
  END IF;

  IF char_length(btrim(coalesce(p_first_name, ''))) = 0
     OR char_length(btrim(coalesce(p_last_name, ''))) = 0 THEN
    RAISE EXCEPTION 'NAME_REQUIRED';
  END IF;

  SELECT array_agg(DISTINCT s.id) INTO v_sports
  FROM public.sport s
  WHERE s.id = ANY (coalesce(p_sport_ids, '{}')) AND s.is_active;

  IF v_sports IS NULL OR cardinality(v_sports) <> cardinality(ARRAY(SELECT DISTINCT unnest(p_sport_ids))) THEN
    RAISE EXCEPTION 'INVALID_SPORTS';
  END IF;

  SELECT coalesce(array_agg(DISTINCT l), '{}') INTO v_langs
  FROM unnest(coalesce(p_languages, '{}')) AS l
  WHERE l IN ('en', 'fr', 'es');

  SELECT * INTO v_existing FROM public.coach_profile WHERE id = v_uid FOR UPDATE;

  IF FOUND AND v_existing.status = 'suspended' THEN
    RAISE EXCEPTION 'COACH_SUSPENDED';
  END IF;

  UPDATE public.profile
     SET first_name = btrim(p_first_name),
         last_name  = btrim(p_last_name),
         updated_at = now()
   WHERE id = v_uid;

  INSERT INTO public.coach_profile AS c (
    id, headline, bio, sport_ids, city, languages,
    years_experience, certifications, website_url
  ) VALUES (
    v_uid,
    btrim(p_headline),
    btrim(p_bio),
    v_sports,
    btrim(p_city),
    v_langs,
    p_years_experience,
    nullif(btrim(coalesce(p_certifications, '')), ''),
    nullif(btrim(coalesce(p_website_url, '')), '')
  )
  ON CONFLICT (id) DO UPDATE SET
    headline         = EXCLUDED.headline,
    bio              = EXCLUDED.bio,
    sport_ids        = EXCLUDED.sport_ids,
    city             = EXCLUDED.city,
    languages        = EXCLUDED.languages,
    years_experience = EXCLUDED.years_experience,
    certifications   = EXCLUDED.certifications,
    website_url      = EXCLUDED.website_url,
    status           = CASE WHEN c.status = 'rejected' THEN 'pending'::public.coach_status ELSE c.status END,
    submitted_at     = CASE WHEN c.status = 'rejected' THEN now() ELSE c.submitted_at END,
    review_note      = CASE WHEN c.status = 'rejected' THEN NULL ELSE c.review_note END,
    updated_at       = now()
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.coach_submit_application(text, text, text, text, uuid[], text, text[], integer, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.coach_submit_application(text, text, text, text, uuid[], text, text[], integer, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- admin_review_coach: approve, reject or suspend a coach. Admins only.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_review_coach(
  p_coach_id uuid,
  p_status   public.coach_status,
  p_note     text DEFAULT NULL
)
RETURNS public.coach_profile
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
  v_row  public.coach_profile;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'NOT_ADMIN';
  END IF;

  IF p_status = 'pending' THEN
    RAISE EXCEPTION 'INVALID_STATUS';
  END IF;

  IF p_status IN ('rejected', 'suspended') AND v_note IS NULL THEN
    RAISE EXCEPTION 'NOTE_REQUIRED';
  END IF;

  UPDATE public.coach_profile
     SET status      = p_status,
         review_note = CASE WHEN p_status = 'approved' THEN NULL ELSE v_note END,
         reviewed_at = now(),
         reviewed_by = auth.uid(),
         updated_at  = now()
   WHERE id = p_coach_id
  RETURNING * INTO v_row;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'COACH_NOT_FOUND';
  END IF;

  RETURN v_row;
END;
$$;

REVOKE ALL ON FUNCTION public.admin_review_coach(uuid, public.coach_status, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_review_coach(uuid, public.coach_status, text) TO authenticated;
