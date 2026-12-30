-- Takes every lock at once or none, so it cannot deadlock with a player's request.
DO $$
BEGIN
  FOR i IN 1..300 LOOP
    BEGIN
      LOCK TABLE storage.objects, public.player_report IN ACCESS EXCLUSIVE MODE NOWAIT;
      LOCK TABLE public.match_report IN SHARE ROW EXCLUSIVE MODE NOWAIT;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(0.1);
    END;
  END LOOP;
  RAISE EXCEPTION 'tables still busy after 30 seconds, run it again';
END $$;

-- Every report about a player lands in one admin list and is e-mailed to the team.

-- ---------------------------------------------------------------------------
-- Reports made after a game join the list the team works from.
-- ---------------------------------------------------------------------------
ALTER TABLE public.player_report ADD COLUMN match_report_id uuid UNIQUE REFERENCES public.match_report(id) ON DELETE SET NULL;
COMMENT ON COLUMN public.player_report.match_report_id IS 'The report made in the feedback form after a game that this row was copied from.';

-- One report, or with NULL every report not copied yet.
CREATE FUNCTION private.copy_game_reports(p_match_report_id uuid)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
AS $$
  INSERT INTO public.player_report
    (match_report_id, reporter_id, reported_player_id, report_type, priority, description, related_match_id, status, created_at)
  SELECT mr.id, mr.reporter_id, mr.reported_id,
         (CASE mr.reason::text WHEN 'inappropriate' THEN 'inappropriate_content' ELSE mr.reason::text END)::public.report_type_enum,
         CASE WHEN mr.reason IN ('harassment', 'safety') THEN 'high' WHEN mr.reason = 'misrepresented_level' THEN 'low' ELSE 'normal' END,
         mr.details, mr.match_id,
         -- The app writes status and date: only trusted for the old ones.
         (CASE WHEN p_match_report_id IS NOT NULL THEN 'pending' WHEN mr.status = 'reviewed' THEN 'under_review'
               ELSE mr.status::text END)::public.report_status_enum,
         CASE WHEN p_match_report_id IS NOT NULL THEN now() ELSE mr.created_at END
    FROM public.match_report mr
   WHERE (p_match_report_id IS NULL OR mr.id = p_match_report_id) AND mr.reporter_id <> mr.reported_id
  ON CONFLICT (match_report_id) DO NOTHING;
$$;
REVOKE ALL ON FUNCTION private.copy_game_reports(uuid) FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.list_game_report()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  PERFORM private.copy_game_reports(NEW.id);
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.list_game_report() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER list_game_report AFTER INSERT ON public.match_report
  FOR EACH ROW EXECUTE FUNCTION public.list_game_report();

-- The reports already made: listed, without any alert or e-mail.
ALTER TABLE public.player_report DISABLE TRIGGER alert_report_about_admin;
SELECT private.copy_game_reports(NULL);
ALTER TABLE public.player_report ENABLE TRIGGER alert_report_about_admin;

-- The chat form and guard_report_insert read this table as the player to find "already reported today":
-- a report made after a game must not stop one from the chat.
ALTER POLICY "Players can view own reports" ON public.player_report
  USING (reporter_id = (SELECT auth.uid()) AND match_report_id IS NULL);

CREATE OR REPLACE FUNCTION public.guard_report_insert()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
DECLARE
  v_new jsonb := to_jsonb(NEW);
  v_about text := TG_ARGV[0];
  v_reason text := TG_ARGV[1];
  v_repeated boolean;
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_TABLE_NAME = 'player_report' THEN
    IF v_new ->> v_about = v_new ->> 'reporter_id' THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CANNOT_REPORT_YOURSELF';
    END IF;
    NEW.match_report_id := NULL;
  END IF;

  NEW.status := 'pending';
  NEW.reviewed_by := NULL;
  NEW.reviewed_at := NULL;
  NEW.admin_notes := NULL;
  NEW.created_at := now();
  NEW.updated_at := now();
  NEW.priority := CASE
    WHEN v_new ->> v_reason IN ('harassment', 'safety', 'impersonation', 'permanently_closed', 'fake_proof', 'stolen_content') THEN 'high'
    WHEN v_new ->> v_reason IN ('spam', 'no_show', 'misrepresented_level', 'wrong_court_count', 'wrong_surface_types',
                                'outdated_contact_info', 'wrong_amenities', 'outdated') THEN 'low'
    ELSE 'normal' END;

  -- One report a day for the same subject and reason.
  PERFORM pg_advisory_xact_lock(hashtextextended(TG_TABLE_NAME || ':' || NEW.reporter_id::text, 0));
  EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%1$I r WHERE r.reporter_id = $1 AND r.%2$I = $2
                    AND r.%3$I::text = $3 AND r.created_at > now() - interval ''24 hours'')', TG_TABLE_NAME, v_about, v_reason)
    INTO v_repeated USING NEW.reporter_id, (v_new ->> v_about)::uuid, v_new ->> v_reason;
  IF v_repeated THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REPORTED';
  END IF;
  RETURN NEW;
END;
$$;

-- ---------------------------------------------------------------------------
-- The e-mail. It names nobody and leaves the text out: the admin page has them.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.email_report_to_team()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_url text;
  v_key text;
  v_body jsonb;
  v_admins uuid[];
BEGIN
  -- Past 20 reports a day by one person, the list is enough.
  IF (SELECT count(*) FROM public.player_report r
       WHERE r.reporter_id = NEW.reporter_id AND r.created_at > now() - interval '24 hours') > 20 THEN
    RETURN NULL;
  END IF;

  SELECT decrypted_secret INTO v_url FROM vault.decrypted_secrets WHERE name = 'supabase_functions_url' LIMIT 1;
  SELECT decrypted_secret INTO v_key FROM vault.decrypted_secrets WHERE name = 'service_role_key' LIMIT 1;
  IF v_url IS NULL OR v_key IS NULL THEN
    RAISE WARNING '[email_report_to_team] vault secrets missing';
    RETURN NULL;
  END IF;

  v_body := jsonb_build_object(
    'reportId', NEW.id, 'reportType', NEW.report_type, 'priority', NEW.priority,
    'afterGame', NEW.match_report_id IS NOT NULL, 'photoCount', COALESCE(cardinality(NEW.evidence_urls), 0)
  );
  -- About an admin: to the others who handle reports, not to the shared team address.
  IF EXISTS (SELECT 1 FROM public.admin a WHERE a.id = NEW.reported_player_id) THEN
    SELECT array_agg(a.id) INTO v_admins
      FROM public.admin a JOIN private.admin_right r ON r.name = 'reports.manage' AND a.role = ANY (r.roles)
     WHERE a.id <> NEW.reported_player_id;
    IF v_admins IS NULL THEN RETURN NULL; END IF;
    v_body := v_body || jsonb_build_object('adminIds', v_admins);
  END IF;

  PERFORM net.http_post(
    url := v_url || '/functions/v1/send-report-notification',
    body := v_body,
    headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', v_key),
    timeout_milliseconds := 15000
  );
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  -- The report is kept even when the e-mail fails.
  RAISE WARNING '[email_report_to_team] report %: %', NEW.id, SQLERRM;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.email_report_to_team() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER email_report_to_team AFTER INSERT ON public.player_report
  FOR EACH ROW EXECUTE FUNCTION public.email_report_to_team();

-- ---------------------------------------------------------------------------
-- An admin does not open the photos of a report about them: the folder names the reporter.
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.is_photo_of_report_about_me(p_name text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.player_report r, unnest(r.evidence_urls) u
                  WHERE r.reported_player_id = (SELECT auth.uid()) AND position('/report-evidence/' || p_name IN u) > 0);
$$;
REVOKE ALL ON FUNCTION private.is_photo_of_report_about_me(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_photo_of_report_about_me(text) TO authenticated, service_role;

ALTER POLICY "Authenticated users can view report evidence" ON storage.objects
  USING (bucket_id = 'report-evidence'
         AND (private.in_own_folder(name)
              OR ((SELECT private.admin_can('reports.manage')) AND NOT private.is_photo_of_report_about_me(name))));
