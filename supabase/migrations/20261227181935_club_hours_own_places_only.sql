-- The court and the place named by a club's hours must go together.
ALTER POLICY "Org staff can create court slots" ON public.court_slot
  WITH CHECK (EXISTS (
    SELECT 1 FROM court c JOIN facility f ON f.id = c.facility_id
     WHERE c.id = court_slot.court_id
       AND is_org_staff(f.organization_id, (SELECT auth.uid()))
       AND (court_slot.facility_id IS NULL OR court_slot.facility_id = c.facility_id)));
ALTER POLICY "Org staff can update court slots" ON public.court_slot
  WITH CHECK (EXISTS (
    SELECT 1 FROM court c JOIN facility f ON f.id = c.facility_id
     WHERE c.id = court_slot.court_id
       AND is_org_staff(f.organization_id, (SELECT auth.uid()))
       AND (court_slot.facility_id IS NULL OR court_slot.facility_id = c.facility_id)));

ALTER POLICY one_time_availability_insert_org_staff ON public.court_one_time_availability
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM organization_member om JOIN facility f ON f.organization_id = om.organization_id
       WHERE f.id = court_one_time_availability.facility_id
         AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL
         AND om.role = ANY (ARRAY['admin'::member_role, 'owner'::member_role]))
    AND (court_id IS NULL OR EXISTS (
      SELECT 1 FROM court c WHERE c.id = court_one_time_availability.court_id AND c.facility_id = court_one_time_availability.facility_id)));
ALTER POLICY one_time_availability_update_org_staff ON public.court_one_time_availability
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM organization_member om JOIN facility f ON f.organization_id = om.organization_id
       WHERE f.id = court_one_time_availability.facility_id
         AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL
         AND om.role = ANY (ARRAY['admin'::member_role, 'owner'::member_role]))
    AND (court_id IS NULL OR EXISTS (
      SELECT 1 FROM court c WHERE c.id = court_one_time_availability.court_id AND c.facility_id = court_one_time_availability.facility_id)));
