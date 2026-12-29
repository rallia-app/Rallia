-- Files and pictures: people change only their own, and see only what a screen shows them.

-- ---------------------------------------------------------------------------
-- Team notes and automatic checks on a proof move out of the players' reach.
-- ---------------------------------------------------------------------------
CREATE TABLE public.rating_proof_review (
  proof_id uuid PRIMARY KEY REFERENCES public.rating_proof(id) ON DELETE CASCADE,
  review_notes text,
  auto_flag_status public.proof_auto_flag_status_enum NOT NULL DEFAULT 'pending',
  auto_flag_reason text,
  auto_flag_confidence numeric(3, 2),
  auto_flag_media_kind text,
  auto_flag_model text,
  auto_flagged_at timestamptz
);
ALTER TABLE public.rating_proof_review ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.rating_proof_review FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.rating_proof_review TO service_role;
COMMENT ON TABLE public.rating_proof_review IS 'Notes and automatic checks on a rating proof. Server only: rating_proof is readable by players.';

CREATE INDEX idx_rating_proof_review_flagged ON public.rating_proof_review (auto_flagged_at DESC)
  WHERE auto_flag_status IN ('implausible', 'error');

INSERT INTO public.rating_proof_review
  (proof_id, review_notes, auto_flag_status, auto_flag_reason, auto_flag_confidence, auto_flag_media_kind, auto_flag_model, auto_flagged_at)
SELECT id, review_notes, auto_flag_status, auto_flag_reason, auto_flag_confidence, auto_flag_media_kind, auto_flag_model, auto_flagged_at
  FROM public.rating_proof
 WHERE review_notes IS NOT NULL OR auto_flag_status <> 'pending' OR auto_flag_reason IS NOT NULL;

ALTER TABLE public.rating_proof DISABLE TRIGGER USER;
UPDATE public.rating_proof
   SET review_notes = NULL, auto_flag_status = 'pending', auto_flag_reason = NULL, auto_flag_confidence = NULL,
       auto_flag_media_kind = NULL, auto_flag_model = NULL, auto_flagged_at = NULL
 WHERE id IN (SELECT proof_id FROM public.rating_proof_review);
ALTER TABLE public.rating_proof ENABLE TRIGGER USER;
-- The line above also wakes these two: the automatic check of proofs is on hold and stays off.
ALTER TABLE public.rating_proof DISABLE TRIGGER trg_dispatch_rating_proof_auto_flag_insert;
ALTER TABLE public.rating_proof DISABLE TRIGGER trg_dispatch_rating_proof_auto_flag_update;

DROP INDEX IF EXISTS public.idx_rating_proof_auto_flag_status;

-- Writers keep using the old columns; the values land in the private table.
CREATE FUNCTION private.keep_proof_review_private()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF NEW.file_id IS DISTINCT FROM OLD.file_id OR NEW.external_url IS DISTINCT FROM OLD.external_url THEN
    DELETE FROM public.rating_proof_review WHERE proof_id = NEW.id;
  END IF;
  IF NEW.review_notes IS NOT NULL THEN
    INSERT INTO public.rating_proof_review (proof_id, review_notes) VALUES (NEW.id, NEW.review_notes)
    ON CONFLICT (proof_id) DO UPDATE SET review_notes = EXCLUDED.review_notes;
    NEW.review_notes := NULL;
  END IF;
  IF NEW.auto_flag_status <> 'pending' THEN
    INSERT INTO public.rating_proof_review
      (proof_id, auto_flag_status, auto_flag_reason, auto_flag_confidence, auto_flag_media_kind, auto_flag_model, auto_flagged_at)
    VALUES (NEW.id, NEW.auto_flag_status, NEW.auto_flag_reason, NEW.auto_flag_confidence,
            NEW.auto_flag_media_kind, NEW.auto_flag_model, NEW.auto_flagged_at)
    ON CONFLICT (proof_id) DO UPDATE SET
      auto_flag_status = EXCLUDED.auto_flag_status, auto_flag_reason = EXCLUDED.auto_flag_reason,
      auto_flag_confidence = EXCLUDED.auto_flag_confidence, auto_flag_media_kind = EXCLUDED.auto_flag_media_kind,
      auto_flag_model = EXCLUDED.auto_flag_model, auto_flagged_at = EXCLUDED.auto_flagged_at;
    NEW.auto_flag_status := 'pending';
    NEW.auto_flag_reason := NULL;
    NEW.auto_flag_confidence := NULL;
    NEW.auto_flag_media_kind := NULL;
    NEW.auto_flag_model := NULL;
    NEW.auto_flagged_at := NULL;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.keep_proof_review_private() FROM PUBLIC, anon, authenticated;

-- Runs after the other BEFORE triggers (alphabetical order).
CREATE TRIGGER zz_keep_proof_review_private
  BEFORE UPDATE ON public.rating_proof
  FOR EACH ROW EXECUTE FUNCTION private.keep_proof_review_private();

CREATE FUNCTION private.move_new_proof_review()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  UPDATE public.rating_proof SET review_notes = NEW.review_notes WHERE id = NEW.id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.move_new_proof_review() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER zz_move_new_proof_review
  AFTER INSERT ON public.rating_proof
  FOR EACH ROW WHEN (NEW.review_notes IS NOT NULL OR NEW.auto_flag_status <> 'pending')
  EXECUTE FUNCTION private.move_new_proof_review();

-- ---------------------------------------------------------------------------
-- Proofs: other players see the active ones that were not refused.
-- ---------------------------------------------------------------------------
ALTER POLICY "Authenticated users can view rating proofs" ON public.rating_proof
  USING (
    (is_active AND status <> 'rejected')
    OR EXISTS (SELECT 1 FROM public.player_rating_score prs
                WHERE prs.id = rating_proof.player_rating_score_id AND prs.player_id = (SELECT auth.uid()))
    OR (SELECT private.admin_can('levels.manage'))
  );

CREATE INDEX idx_rating_proof_file_id ON public.rating_proof (file_id) WHERE file_id IS NOT NULL;

-- A proof only opens files its own player uploaded.
CREATE FUNCTION private.is_shown_as_proof(p_file_id uuid, p_uploaded_by uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.rating_proof rp
      JOIN public.player_rating_score prs ON prs.id = rp.player_rating_score_id
     WHERE rp.file_id = p_file_id AND prs.player_id = p_uploaded_by
       AND rp.is_active AND rp.status <> 'rejected');
$$;

CREATE FUNCTION private.can_open_proof_object(p_bucket text, p_name text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT split_part(p_name, '/', 1) = (SELECT auth.uid())::text
      OR (SELECT private.admin_can('levels.manage'))
      OR EXISTS (
        SELECT 1 FROM public.file f
         WHERE f.uploaded_by = CASE WHEN pg_input_is_valid(split_part(p_name, '/', 1), 'uuid')
                                    THEN split_part(p_name, '/', 1)::uuid END
           AND NOT f.is_deleted
           AND (f.storage_key = p_bucket || '/' || p_name
                OR right(f.thumbnail_url, length(p_bucket || '/' || p_name) + 1) = '/' || p_bucket || '/' || p_name)
           AND private.is_shown_as_proof(f.id, f.uploaded_by));
$$;

CREATE FUNCTION private.in_own_folder(p_name text)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$ SELECT split_part(p_name, '/', 1) = (SELECT auth.uid())::text; $$;

REVOKE ALL ON FUNCTION private.is_shown_as_proof(uuid, uuid), private.can_open_proof_object(text, text), private.in_own_folder(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_shown_as_proof(uuid, uuid), private.can_open_proof_object(text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.in_own_folder(text) TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- The file list: your own, court pictures, and files shown on a proof you can see.
-- ---------------------------------------------------------------------------
ALTER POLICY "Authenticated users can view files" ON public.file
  USING (
    NOT is_deleted
    AND CASE
          WHEN storage_key LIKE 'facility-files/%'
            THEN private.can_see_facility_documents(private.facility_of_path(storage_key::text))
          ELSE storage_key LIKE 'facility-images/%'
            OR uploaded_by = (SELECT auth.uid())
            OR (SELECT private.admin_can('levels.manage'))
            OR private.is_shown_as_proof(id, uploaded_by)
        END
  );

-- ---------------------------------------------------------------------------
-- Stored proofs, feedback screenshots and report evidence.
-- ---------------------------------------------------------------------------
ALTER POLICY "Authenticated users can view proof images" ON storage.objects
  USING (bucket_id = 'rating-proof-images' AND private.can_open_proof_object(bucket_id, name));
ALTER POLICY "Authenticated users can view proof documents" ON storage.objects
  USING (bucket_id = 'rating-proof-documents' AND private.can_open_proof_object(bucket_id, name));
ALTER POLICY "Authenticated users can view proof videos" ON storage.objects
  USING (bucket_id = 'rating-proof-videos' AND private.can_open_proof_object(bucket_id, name));

ALTER POLICY "Authenticated users can view feedback screenshots" ON storage.objects
  USING (bucket_id = 'feedback-screenshots'
         AND (private.in_own_folder(name) OR (SELECT private.admin_can('feedback.manage'))));
ALTER POLICY "Users can upload feedback screenshots" ON storage.objects
  WITH CHECK (bucket_id = 'feedback-screenshots' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can view report evidence" ON storage.objects
  USING (bucket_id = 'report-evidence'
         AND (private.in_own_folder(name) OR (SELECT private.admin_can('reports.manage'))));

-- ---------------------------------------------------------------------------
-- Group, community, chat, tournament and league pictures. Pages load them by
-- their public address, which these policies do not touch.
-- ---------------------------------------------------------------------------
ALTER POLICY "Authenticated users can upload group images" ON storage.objects
  WITH CHECK (bucket_id = 'group-images' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can update group images" ON storage.objects
  USING (bucket_id = 'group-images' AND private.in_own_folder(name))
  WITH CHECK (bucket_id = 'group-images' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can delete group images" ON storage.objects
  USING (bucket_id = 'group-images' AND private.in_own_folder(name));
ALTER POLICY "Anyone can view group images" ON storage.objects
  USING (bucket_id = 'group-images' AND private.in_own_folder(name));

ALTER POLICY "Authenticated users can upload tournament logos" ON storage.objects
  WITH CHECK (bucket_id = 'tournament-logos' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can update tournament logos" ON storage.objects
  USING (bucket_id = 'tournament-logos' AND private.in_own_folder(name))
  WITH CHECK (bucket_id = 'tournament-logos' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can delete tournament logos" ON storage.objects
  USING (bucket_id = 'tournament-logos' AND private.in_own_folder(name));
ALTER POLICY "Anyone can view tournament logos" ON storage.objects
  USING (bucket_id = 'tournament-logos' AND private.in_own_folder(name));

ALTER POLICY "Authenticated users can upload league logos" ON storage.objects
  WITH CHECK (bucket_id = 'league-logos' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can update league logos" ON storage.objects
  USING (bucket_id = 'league-logos' AND private.in_own_folder(name))
  WITH CHECK (bucket_id = 'league-logos' AND private.in_own_folder(name));
ALTER POLICY "Authenticated users can delete league logos" ON storage.objects
  USING (bucket_id = 'league-logos' AND private.in_own_folder(name));
ALTER POLICY "Anyone can view league logos" ON storage.objects
  USING (bucket_id = 'league-logos' AND private.in_own_folder(name));
