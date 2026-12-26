-- One list says what each admin role may do; policies and functions ask it.
-- Mirrored for the screens in packages/shared-utils/src/adminRights.ts.

CREATE TABLE private.admin_right (
  name  text PRIMARY KEY,
  roles public.admin_role_enum[] NOT NULL
);
ALTER TABLE private.admin_right ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.admin_right FROM PUBLIC, anon, authenticated;

INSERT INTO private.admin_right (name, roles) VALUES
  ('people.read',          '{super_admin,moderator,support}'),
  ('people.manage',        '{super_admin,moderator}'),
  ('levels.manage',        '{super_admin,moderator}'),
  ('reports.manage',       '{super_admin,moderator}'),
  ('communities.read',     '{super_admin,moderator,support}'),
  ('communities.manage',   '{super_admin,moderator}'),
  ('feedback.manage',      '{super_admin,moderator}'),
  ('activity_log.read',    '{super_admin,moderator}'),
  ('alerts.read',          '{super_admin,moderator,support}'),
  ('map.read',             '{super_admin,moderator,support}'),
  ('broadcasts.read',      '{super_admin,moderator}'),
  ('communications.send',  '{super_admin,moderator}'),
  ('announcements.send',   '{super_admin}'),
  ('analytics.read',       '{super_admin,analyst}'),
  ('campaigns.manage',     '{super_admin,analyst}'),
  ('app_statistics.read',  '{super_admin,moderator,support,analyst}'),
  ('clubs.read',           '{super_admin,moderator,support}'),
  ('clubs.manage',         '{super_admin}'),
  ('courts.manage',        '{super_admin}'),
  ('catalogue.manage',     '{super_admin}'),
  ('contests.manage',      '{super_admin}'),
  ('settings.manage',      '{super_admin}'),
  ('admins.manage',        '{super_admin}');

CREATE FUNCTION private.admin_can(p_right text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.admin a
      JOIN private.admin_right r ON a.role = ANY (r.roles)
     WHERE a.id = (SELECT auth.uid()) AND r.name = p_right);
$$;
REVOKE ALL ON FUNCTION private.admin_can(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.admin_can(text) TO anon, authenticated, service_role;

CREATE FUNCTION private.assert_admin_right(p_right text)
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.admin_can(p_right) THEN
    RAISE EXCEPTION 'Your admin role does not allow this' USING ERRCODE = '42501';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.assert_admin_right(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.assert_admin_right(text) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Tables an admin reaches directly
-- ---------------------------------------------------------------------------
ALTER POLICY "Admins can view all reports" ON public.player_report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can update reports" ON public.player_report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can view all facility reports" ON public.facility_report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can update facility reports" ON public.facility_report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can view all proof reports" ON public.proof_report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can update proof reports" ON public.proof_report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Reporter or admin can view reports" ON public.report
  USING (reporter_id = (SELECT auth.uid()) OR (SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can update reports" ON public.report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can delete reports" ON public.report USING ((SELECT private.admin_can('reports.manage')));
ALTER POLICY "Admins can delete match results" ON public.match_result USING ((SELECT private.admin_can('reports.manage')));

ALTER POLICY "Admins can view all bans" ON public.player_ban USING ((SELECT private.admin_can('people.read')));
ALTER POLICY "Moderators can create bans" ON public.player_ban WITH CHECK ((SELECT private.admin_can('people.manage')));
ALTER POLICY "Moderators can update bans" ON public.player_ban USING ((SELECT private.admin_can('people.manage')));
ALTER POLICY "Admins can view all delivery attempts" ON public.delivery_attempt USING ((SELECT private.admin_can('people.read')));

ALTER POLICY "Player or admin can update rating scores" ON public.player_rating_score
  USING (player_id = (SELECT auth.uid()) OR (SELECT private.admin_can('levels.manage')));
ALTER POLICY "Player or admin can delete rating scores" ON public.player_rating_score
  USING (player_id = (SELECT auth.uid()) OR (SELECT private.admin_can('levels.manage')));
ALTER POLICY "Rating owner or admin can update proofs" ON public.rating_proof
  USING (EXISTS (SELECT 1 FROM public.player_rating_score prs
                  WHERE prs.id = rating_proof.player_rating_score_id AND prs.player_id = (SELECT auth.uid()))
         OR (SELECT private.admin_can('levels.manage')));
ALTER POLICY "Rating owner or admin can delete proofs" ON public.rating_proof
  USING (EXISTS (SELECT 1 FROM public.player_rating_score prs
                  WHERE prs.id = rating_proof.player_rating_score_id AND prs.player_id = (SELECT auth.uid()))
         OR (SELECT private.admin_can('levels.manage')));

ALTER POLICY "Admins can view audit logs" ON public.admin_audit_log USING ((SELECT private.admin_can('activity_log.read')));
ALTER POLICY "Audit logs are insert-only via function" ON public.admin_audit_log
  WITH CHECK (admin_id = (SELECT auth.uid()) AND (SELECT public.is_admin()));
ALTER POLICY admin_settings_select_policy ON public.admin_settings USING ((SELECT private.admin_can('communities.read')));

DO $$
DECLARE
  t text;
  v_policy text;
BEGIN
  FOREACH t IN ARRAY ARRAY['sport', 'rating_system', 'rating_score', 'network_type', 'play_style', 'play_attribute'] LOOP
    v_policy := replace(t, '_', ' ') || 's';
    EXECUTE format('ALTER POLICY %I ON public.%I WITH CHECK ((SELECT private.admin_can(''catalogue.manage'')))', 'Admins can insert ' || v_policy, t);
    EXECUTE format('ALTER POLICY %I ON public.%I USING ((SELECT private.admin_can(''catalogue.manage'')))', 'Admins can update ' || v_policy, t);
    EXECUTE format('ALTER POLICY %I ON public.%I USING ((SELECT private.admin_can(''catalogue.manage'')))', 'Admins can delete ' || v_policy, t);
  END LOOP;
END;
$$;

-- Daily numbers are written by the scheduled jobs only.
DROP POLICY "System can insert analytics snapshots" ON public.analytics_snapshot;
DROP POLICY "System can update analytics snapshots" ON public.analytics_snapshot;
ALTER POLICY "Admins can read analytics snapshots" ON public.analytics_snapshot USING ((SELECT private.admin_can('app_statistics.read')));
REVOKE ALL ON public.analytics_snapshot FROM anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.analytics_snapshot FROM authenticated;

-- ---------------------------------------------------------------------------
-- Levels: the guards of the previous fix let any admin through
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_player_rating_score()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_client_write() OR (SELECT private.admin_can('levels.manage')) THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.is_certified := false;
    NEW.certified_via := NULL;
    NEW.certified_at := NULL;
    NEW.badge_status := 'self_declared';
    NEW.referrals_count := 0;
    NEW.approved_proofs_count := 0;
    NEW.evaluations_count := 0;
    NEW.last_evaluated_at := NULL;
    NEW.peer_evaluation_average := NULL;
    NEW.peer_evaluation_count := 0;
  ELSE
    -- trigger_check_certification runs next and works out the certification again.
    NEW.player_id := OLD.player_id;
    NEW.is_certified := OLD.is_certified;
    NEW.certified_via := OLD.certified_via;
    NEW.certified_at := OLD.certified_at;
    NEW.badge_status := OLD.badge_status;
    NEW.referrals_count := OLD.referrals_count;
    NEW.approved_proofs_count := OLD.approved_proofs_count;
    NEW.evaluations_count := OLD.evaluations_count;
    NEW.last_evaluated_at := OLD.last_evaluated_at;
    NEW.peer_evaluation_average := OLD.peer_evaluation_average;
    NEW.peer_evaluation_count := OLD.peer_evaluation_count;
  END IF;
  RETURN NEW;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.guard_rating_proof()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_client_write() OR (SELECT private.admin_can('levels.manage')) THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    -- Filled in from the player's level by trigger_set_rating_score_id_on_proof.
    NEW.rating_score_id := NULL;
    NEW.auto_flag_status := 'pending';
    NEW.auto_flag_reason := NULL;
    NEW.auto_flag_confidence := NULL;
    NEW.auto_flag_media_kind := NULL;
    NEW.auto_flag_model := NULL;
    NEW.auto_flagged_at := NULL;
  ELSE
    NEW.player_rating_score_id := OLD.player_rating_score_id;
    NEW.rating_score_id := OLD.rating_score_id;
  END IF;

  -- New content waits for a review; otherwise the decision stands.
  IF TG_OP = 'INSERT' OR NEW.file_id IS DISTINCT FROM OLD.file_id OR NEW.external_url IS DISTINCT FROM OLD.external_url THEN
    NEW.status := 'pending';
    NEW.reviewed_by := NULL;
    NEW.reviewed_at := NULL;
    NEW.review_notes := NULL;
  ELSE
    NEW.status := OLD.status;
    NEW.reviewed_by := OLD.reviewed_by;
    NEW.reviewed_at := OLD.reviewed_at;
    NEW.review_notes := OLD.review_notes;
  END IF;
  RETURN NEW;
END;
$function$
;

-- ---------------------------------------------------------------------------
-- Admins acting on admins
-- ---------------------------------------------------------------------------
-- Suspending an admin is already refused by player_ban_guard.
-- Removing an admin who had acted was refused by these two NOT NULL columns,
-- although their foreign keys say SET NULL.
ALTER TABLE public.player_ban ALTER COLUMN banned_by_admin_id DROP NOT NULL;
ALTER TABLE public.admin_audit_log ALTER COLUMN admin_id DROP NOT NULL;

-- An admin does not lower or remove their own role from the app or the website.
CREATE FUNCTION public.guard_admin()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write() AND OLD.id = auth.uid()
     AND (TG_OP = 'DELETE' OR NEW.role IS DISTINCT FROM OLD.role OR NEW.id IS DISTINCT FROM OLD.id) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'ACCOUNT_PROTECTED';
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_admin() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_admin BEFORE UPDATE OR DELETE ON public.admin
  FOR EACH ROW EXECUTE FUNCTION public.guard_admin();

-- The log keeps who acted after the admin row is gone.
CREATE FUNCTION public.keep_former_admin_in_log()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  UPDATE public.admin_audit_log SET metadata = COALESCE(metadata, '{}') || jsonb_build_object('former_admin_id', OLD.id)
   WHERE admin_id = OLD.id;
  RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION public.keep_former_admin_in_log() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER keep_former_admin_in_log BEFORE DELETE ON public.admin
  FOR EACH ROW EXECUTE FUNCTION public.keep_former_admin_in_log();

-- ---------------------------------------------------------------------------
-- Admin alerts on phones
-- ---------------------------------------------------------------------------
-- Signing out empties the player's push address: the phone then stops getting
-- admin alerts too, and a phone taken over by someone else always does.
CREATE FUNCTION public.release_admin_device()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF NEW.expo_push_token IS NULL THEN
    IF TG_OP = 'UPDATE' THEN
      UPDATE public.admin_device SET is_active = false
       WHERE admin_id = NEW.player_id AND push_token = OLD.expo_push_token AND is_active;
    END IF;
  ELSE
    UPDATE public.admin_device SET is_active = false
     WHERE push_token = NEW.expo_push_token AND admin_id <> NEW.player_id AND is_active;
  END IF;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.release_admin_device() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER release_admin_device AFTER INSERT OR UPDATE OF expo_push_token ON public.player_private
  FOR EACH ROW EXECUTE FUNCTION public.release_admin_device();

SELECT cron.schedule('clean-up-admin-devices', '25 4 * * *',
  $$DELETE FROM public.admin_device WHERE NOT is_active AND last_active < now() - interval '30 days'$$);
