-- Club rights: a former member keeps none, courts and documents belong to
-- owners and admins, and program sign-ups are written by the server.

-- ---------------------------------------------------------------------------
-- Former members: every club policy now looks at left_at
-- ---------------------------------------------------------------------------
ALTER POLICY availability_block_delete_org_staff ON public.availability_block
  USING ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = availability_block.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY availability_block_insert_org_staff ON public.availability_block
  WITH CHECK ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = availability_block.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY availability_block_select_org_members ON public.availability_block
  USING ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = availability_block.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY availability_block_update_org_staff ON public.availability_block
  USING ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = availability_block.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY cancellation_policy_insert_org_owner ON public.cancellation_policy
  WITH CHECK ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = cancellation_policy.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND (om.role = 'owner')))));
ALTER POLICY cancellation_policy_update_org_staff ON public.cancellation_policy
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = cancellation_policy.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY one_time_availability_delete_org_staff ON public.court_one_time_availability
  USING ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = court_one_time_availability.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY one_time_availability_insert_org_staff ON public.court_one_time_availability
  WITH CHECK ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = court_one_time_availability.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY one_time_availability_select_org_members ON public.court_one_time_availability
  USING ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = court_one_time_availability.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY one_time_availability_update_org_staff ON public.court_one_time_availability
  USING ((EXISTS (SELECT 1 FROM (organization_member om JOIN facility f ON ((f.organization_id = om.organization_id))) WHERE ((f.id = court_one_time_availability.facility_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY instructors_view_own ON public.instructor_profile
  USING ((organization_member_id IN (SELECT m.id FROM organization_member m WHERE m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL)));
ALTER POLICY org_admins_manage_instructors ON public.instructor_profile
  USING ((organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner')))));
ALTER POLICY org_members_view_instructors ON public.instructor_profile
  USING ((organization_id IN (SELECT m.organization_id FROM organization_member m WHERE m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL)));
ALTER POLICY org_player_block_insert_org_staff ON public.organization_player_block
  WITH CHECK ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = organization_player_block.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY org_player_block_select_org_staff ON public.organization_player_block
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = organization_player_block.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner', 'staff')))));
ALTER POLICY org_player_block_update_org_staff ON public.organization_player_block
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = organization_player_block.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY org_settings_insert_org_owner ON public.organization_settings
  WITH CHECK ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = organization_settings.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND (om.role = 'owner')))));
ALTER POLICY org_settings_select_org_members ON public.organization_settings
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = organization_settings.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY org_settings_update_org_staff ON public.organization_settings
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = organization_settings.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY pricing_rule_delete_org_staff ON public.pricing_rule
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = pricing_rule.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY pricing_rule_insert_org_staff ON public.pricing_rule
  WITH CHECK ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = pricing_rule.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY pricing_rule_select_org_members ON public.pricing_rule
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = pricing_rule.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY pricing_rule_update_org_staff ON public.pricing_rule
  USING ((EXISTS (SELECT 1 FROM organization_member om WHERE ((om.organization_id = pricing_rule.organization_id) AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL AND om.role IN ('admin', 'owner')))));
ALTER POLICY org_members_view_all_programs ON public.program
  USING ((organization_id IN (SELECT m.organization_id FROM organization_member m WHERE m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL)));
ALTER POLICY org_staff_manage_programs ON public.program
  USING ((organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff')))));
ALTER POLICY org_staff_manage_program_instructors ON public.program_instructor
  USING ((program_id IN (SELECT program.id FROM program WHERE (program.organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff')))))));
ALTER POLICY view_program_instructors ON public.program_instructor
  USING (((program_id IN (SELECT program.id FROM program WHERE (program.status = 'published'::program_status_enum))) OR (program_id IN (SELECT p.id FROM (program p JOIN organization_member om ON ((p.organization_id = om.organization_id))) WHERE om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY org_staff_view_registrations ON public.program_registration
  USING ((program_id IN (SELECT program.id FROM program WHERE (program.organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff')))))));
ALTER POLICY org_staff_manage_sessions ON public.program_session
  USING ((program_id IN (SELECT program.id FROM program WHERE (program.organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff')))))));
ALTER POLICY view_sessions ON public.program_session
  USING (((program_id IN (SELECT program.id FROM program WHERE (program.status = 'published'::program_status_enum))) OR (program_id IN (SELECT p.id FROM (program p JOIN organization_member om ON ((p.organization_id = om.organization_id))) WHERE om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY org_staff_manage_session_courts ON public.program_session_court
  USING ((session_id IN (SELECT ps.id FROM (program_session ps JOIN program p ON ((ps.program_id = p.id))) WHERE (p.organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff')))))));
ALTER POLICY view_session_courts ON public.program_session_court
  USING (((session_id IN (SELECT ps.id FROM (program_session ps JOIN program p ON ((ps.program_id = p.id))) WHERE (p.status = 'published'::program_status_enum))) OR (session_id IN (SELECT ps.id FROM ((program_session ps JOIN program p ON ((ps.program_id = p.id))) JOIN organization_member om ON ((p.organization_id = om.organization_id))) WHERE om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL))));
ALTER POLICY org_staff_manage_attendance ON public.session_attendance
  USING ((session_id IN (SELECT ps.id FROM (program_session ps JOIN program p ON ((ps.program_id = p.id))) WHERE (p.organization_id IN (SELECT m.organization_id FROM organization_member m WHERE (m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff')))))));

-- ---------------------------------------------------------------------------
-- Courts, photos, contacts, documents: club owners and admins, or a super admin
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.can_manage_facility(p_facility_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT private.admin_can('courts.manage') OR EXISTS (
    SELECT 1 FROM public.facility f
     WHERE f.id = p_facility_id AND public.is_org_admin(f.organization_id, (SELECT auth.uid())));
$$;
REVOKE ALL ON FUNCTION private.can_manage_facility(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.can_manage_facility(uuid) TO anon, authenticated, service_role;

CREATE FUNCTION private.can_see_facility_documents(p_facility_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT private.admin_can('clubs.read') OR EXISTS (
    SELECT 1 FROM public.facility f
     WHERE f.id = p_facility_id AND public.is_org_member(f.organization_id, (SELECT auth.uid())));
$$;
REVOKE ALL ON FUNCTION private.can_see_facility_documents(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.can_see_facility_documents(uuid) TO anon, authenticated, service_role;

-- "<facility id>/<file>", with or without the bucket name in front.
CREATE FUNCTION private.facility_of_path(p_path text)
RETURNS uuid
LANGUAGE sql
IMMUTABLE
SET search_path TO ''
AS $$
  SELECT CASE WHEN p_path ~* '^(facility-(files|images)/)?[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}/'
    THEN substring(p_path FROM '^(?:facility-(?:files|images)/)?([0-9a-fA-F-]{36})/')::uuid END;
$$;
REVOKE ALL ON FUNCTION private.facility_of_path(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.facility_of_path(text) TO anon, authenticated, service_role;

ALTER POLICY "Org staff can create courts" ON public.court WITH CHECK (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can update courts" ON public.court USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org admins can delete courts" ON public.court USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can create facility contacts" ON public.facility_contact WITH CHECK (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can update facility contacts" ON public.facility_contact USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org admins can delete facility contacts" ON public.facility_contact USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can create facility images" ON public.facility_image WITH CHECK (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can update facility images" ON public.facility_image USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org admins can delete facility images" ON public.facility_image USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can create facility sports" ON public.facility_sport WITH CHECK (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can update facility sports" ON public.facility_sport USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org admins can delete facility sports" ON public.facility_sport USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org staff can create court sports" ON public.court_sport
  WITH CHECK (EXISTS (SELECT 1 FROM public.court c WHERE c.id = court_sport.court_id AND private.can_manage_facility(c.facility_id)));
ALTER POLICY "Org staff can create facilities" ON public.facility
  WITH CHECK (public.is_org_admin(organization_id, (SELECT auth.uid())) OR (SELECT private.admin_can('courts.manage')));
ALTER POLICY "Org staff can update court sports" ON public.court_sport
  USING (EXISTS (SELECT 1 FROM public.court c WHERE c.id = court_sport.court_id AND private.can_manage_facility(c.facility_id)));
ALTER POLICY "Org staff can update facilities" ON public.facility
  USING (public.is_org_admin(organization_id, (SELECT auth.uid())) OR (SELECT private.admin_can('courts.manage')));
ALTER POLICY "Org admins can delete court sports" ON public.court_sport
  USING (EXISTS (SELECT 1 FROM public.court c WHERE c.id = court_sport.court_id AND private.can_manage_facility(c.facility_id)));
ALTER POLICY "Org admins can delete facilities" ON public.facility
  USING (public.is_org_admin(organization_id, (SELECT auth.uid())) OR (SELECT private.admin_can('courts.manage')));

-- Documents stay inside the club ----------------------------------------------
ALTER POLICY "Authenticated users can view facility files" ON public.facility_file USING (private.can_see_facility_documents(facility_id));
ALTER POLICY "Org members can insert facility files" ON public.facility_file WITH CHECK (private.can_manage_facility(facility_id));
ALTER POLICY "Org members can update facility files" ON public.facility_file USING (private.can_manage_facility(facility_id));
ALTER POLICY "Org members can delete facility files" ON public.facility_file USING (private.can_manage_facility(facility_id));

ALTER POLICY "Authenticated users can view files" ON public.file
  USING (is_deleted = false AND (storage_key NOT LIKE 'facility-files/%'
         OR private.can_see_facility_documents(private.facility_of_path(storage_key))));
ALTER POLICY "Users can update their own files" ON public.file
  USING ((uploaded_by = (SELECT auth.uid()) AND storage_key NOT LIKE 'facility-files/%')
         OR (storage_key LIKE 'facility-files/%' AND private.can_manage_facility(private.facility_of_path(storage_key))))
  WITH CHECK ((uploaded_by = (SELECT auth.uid()) AND storage_key NOT LIKE 'facility-files/%')
         OR (storage_key LIKE 'facility-files/%' AND private.can_manage_facility(private.facility_of_path(storage_key))));
ALTER POLICY "Users can delete their own files" ON public.file
  USING ((uploaded_by = (SELECT auth.uid()) AND storage_key NOT LIKE 'facility-files/%')
         OR (storage_key LIKE 'facility-files/%' AND private.can_manage_facility(private.facility_of_path(storage_key))));

UPDATE storage.buckets SET public = false WHERE id = 'facility-files';
ALTER POLICY "Public facility files are publicly accessible" ON storage.objects
  USING (bucket_id = 'facility-files' AND private.can_see_facility_documents(private.facility_of_path(name)));

-- These compared the facility's name instead of the file's path, so they
-- refused everyone.
ALTER POLICY "Org members can upload facility files storage" ON storage.objects
  WITH CHECK (bucket_id = 'facility-files' AND private.can_manage_facility(private.facility_of_path(name)));
ALTER POLICY "Org members can update facility files storage" ON storage.objects
  USING (bucket_id = 'facility-files' AND private.can_manage_facility(private.facility_of_path(name)))
  WITH CHECK (bucket_id = 'facility-files' AND private.can_manage_facility(private.facility_of_path(name)));
ALTER POLICY "Org members can delete facility files storage" ON storage.objects
  USING (bucket_id = 'facility-files' AND private.can_manage_facility(private.facility_of_path(name)));
ALTER POLICY "Org members can upload facility images" ON storage.objects
  WITH CHECK (bucket_id = 'facility-images' AND private.can_manage_facility(private.facility_of_path(name)));
ALTER POLICY "Org members can update facility images" ON storage.objects
  USING (bucket_id = 'facility-images' AND private.can_manage_facility(private.facility_of_path(name)))
  WITH CHECK (bucket_id = 'facility-images' AND private.can_manage_facility(private.facility_of_path(name)));
ALTER POLICY "Org members can delete facility images" ON storage.objects
  USING (bucket_id = 'facility-images' AND private.can_manage_facility(private.facility_of_path(name)));

-- ---------------------------------------------------------------------------
-- A facility added by a club waits for Rallia
-- ---------------------------------------------------------------------------
-- The default marks today's facilities, and those the import adds, as checked.
ALTER TABLE public.facility ADD COLUMN reviewed_at timestamptz DEFAULT now();

CREATE FUNCTION public.guard_facility_review()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF private.admin_can('courts.manage') THEN
    IF NEW.is_active THEN NEW.reviewed_at := COALESCE(NEW.reviewed_at, now()); END IF;
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.reviewed_at := NULL;
    NEW.is_active := false;
    RETURN NEW;
  END IF;
  NEW.reviewed_at := OLD.reviewed_at;
  IF NEW.is_active AND NEW.reviewed_at IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'FACILITY_NOT_REVIEWED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_facility_review() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_facility_review BEFORE INSERT OR UPDATE ON public.facility
  FOR EACH ROW EXECUTE FUNCTION public.guard_facility_review();

CREATE FUNCTION public.alert_facility_to_review()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.admin_alert (alert_type, title, message, severity, source_type, source_id, action_url, target_roles)
  SELECT 'system', 'New facility to check', NEW.name || ' was added by ' || o.name || '. Players will not see it until you turn it on.',
         'info', 'facility', NEW.id, '/admin/organizations/' || o.slug || '/facilities/' || NEW.id, '{super_admin}'
    FROM public.organization o WHERE o.id = NEW.organization_id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.alert_facility_to_review() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER alert_facility_to_review AFTER INSERT ON public.facility
  FOR EACH ROW WHEN (NEW.reviewed_at IS NULL) EXECUTE FUNCTION public.alert_facility_to_review();

-- ---------------------------------------------------------------------------
-- The club record
-- ---------------------------------------------------------------------------
ALTER POLICY "Anyone can view organizations" ON public.organization
  USING (is_active IS NOT FALSE OR private.club_role(id) IS NOT NULL OR (SELECT private.admin_can('clubs.read')));
ALTER POLICY "Authenticated users can create organizations" ON public.organization
  WITH CHECK (owner_id = (SELECT auth.uid()) OR (SELECT private.admin_can('clubs.manage')));
ALTER POLICY "Org admins can update their organization" ON public.organization
  USING (public.is_org_admin(id, (SELECT auth.uid())) OR (SELECT private.admin_can('clubs.manage')));
ALTER POLICY "Org admins can delete their organization" ON public.organization
  USING ((SELECT private.admin_can('clubs.manage')));
ALTER POLICY "Org admins can delete their organization" ON public.organization RENAME TO "Super admins can delete organizations";
GRANT EXECUTE ON FUNCTION private.club_role(uuid) TO anon, authenticated;

-- Everything but the owner's account.
REVOKE SELECT ON public.organization FROM anon, authenticated;
GRANT SELECT (id, name, nature, email, phone, slug, address, city, postal_code, type, description, website,
              is_active, created_at, updated_at, country, data_provider_id) ON public.organization TO anon, authenticated;

-- ---------------------------------------------------------------------------
-- Instructors: e-mail, phone and pay for the club's owners and admins
-- ---------------------------------------------------------------------------
REVOKE SELECT ON public.instructor_profile FROM anon, authenticated;
GRANT SELECT (id, organization_id, organization_member_id, display_name, bio, avatar_url, currency, certifications,
              specializations, is_external, is_active, created_at, updated_at) ON public.instructor_profile TO authenticated;

CREATE FUNCTION public.get_instructor_private_details(p_instructor_ids uuid[])
RETURNS TABLE (id uuid, email text, phone text, hourly_rate_cents integer)
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT i.id, i.email::text, i.phone::text, i.hourly_rate_cents
    FROM public.instructor_profile i
   WHERE i.id = ANY (p_instructor_ids)
     AND (public.is_org_admin(i.organization_id, auth.uid())
          OR EXISTS (SELECT 1 FROM public.organization_member m
                      WHERE m.id = i.organization_member_id AND m.user_id = auth.uid() AND m.left_at IS NULL));
$$;
REVOKE ALL ON FUNCTION public.get_instructor_private_details(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_instructor_private_details(uuid[]) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Program sign-ups, payments and waiting lists are written by the server only
-- ---------------------------------------------------------------------------
DROP POLICY org_staff_manage_registrations ON public.program_registration;
DROP POLICY players_create_registrations ON public.program_registration;
DROP POLICY players_cancel_own_registrations ON public.program_registration;
DROP POLICY org_staff_manage_payments ON public.registration_payment;
DROP POLICY org_staff_manage_waitlist ON public.program_waitlist;
DROP POLICY players_join_waitlist ON public.program_waitlist;
DROP POLICY players_leave_waitlist ON public.program_waitlist;

CREATE POLICY org_staff_view_payments ON public.registration_payment FOR SELECT
  USING (registration_id IN (SELECT r.id FROM program_registration r JOIN program p ON p.id = r.program_id
          WHERE p.organization_id IN (SELECT m.organization_id FROM organization_member m
            WHERE m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff'))));
CREATE POLICY org_staff_view_waitlist ON public.program_waitlist FOR SELECT
  USING (program_id IN (SELECT p.id FROM program p
          WHERE p.organization_id IN (SELECT m.organization_id FROM organization_member m
            WHERE m.user_id = (SELECT auth.uid()) AND m.left_at IS NULL AND m.role IN ('admin', 'owner', 'staff'))));

REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.program_registration, public.registration_payment, public.program_waitlist
  FROM anon, authenticated;

-- ---------------------------------------------------------------------------
-- Contact details need a link the player made themselves
-- ---------------------------------------------------------------------------
ALTER TABLE public.booking ADD COLUMN created_by uuid REFERENCES public.profile(id) ON DELETE SET NULL;
COMMENT ON COLUMN public.booking.created_by IS 'Who made the booking. Empty for bookings older than this column.';
CREATE INDEX idx_booking_created_by ON public.booking (created_by) WHERE created_by IS NOT NULL;

CREATE FUNCTION public.stamp_booking_creator()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write() THEN
    NEW.created_by := CASE WHEN TG_OP = 'INSERT' THEN auth.uid() ELSE OLD.created_by END;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.stamp_booking_creator() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER stamp_booking_creator BEFORE INSERT OR UPDATE ON public.booking
  FOR EACH ROW EXECUTE FUNCTION public.stamp_booking_creator();

CREATE OR REPLACE FUNCTION public.get_org_contacts(p_organization_id uuid, p_player_ids uuid[])
RETURNS TABLE (id uuid, email text, phone text)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT (public.is_org_staff(p_organization_id, auth.uid()) OR private.admin_can('people.read')) THEN
    RAISE EXCEPTION 'Organization staff access required' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT pr.id, pr.email, pr.phone
  FROM public.profile pr
  WHERE pr.id = ANY (p_player_ids)
    AND (
      EXISTS (
        SELECT 1 FROM public.organization_member om
        WHERE om.organization_id = p_organization_id AND om.user_id = pr.id AND om.left_at IS NULL
      )
      OR EXISTS (
        SELECT 1 FROM public.booking b
        JOIN public.court c ON c.id = b.court_id
        JOIN public.facility f ON f.id = c.facility_id
        WHERE b.player_id = pr.id AND b.created_by = pr.id AND f.organization_id = p_organization_id
      )
      OR EXISTS (
        SELECT 1 FROM public.program_registration r
        JOIN public.program g ON g.id = r.program_id
        WHERE r.player_id = pr.id AND r.registered_by = pr.id AND g.organization_id = p_organization_id
      )
      OR EXISTS (
        SELECT 1 FROM public.program_waitlist w
        JOIN public.program g ON g.id = w.program_id
        WHERE w.player_id = pr.id AND w.added_by = pr.id AND g.organization_id = p_organization_id
      )
    );
END;
$function$;
