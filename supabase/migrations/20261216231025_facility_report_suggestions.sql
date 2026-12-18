-- Facility reports carry the corrected value, and staff can apply the simple ones in one step.

ALTER TYPE public.facility_report_reason_enum ADD VALUE IF NOT EXISTS 'booking_rules' BEFORE 'other';
ALTER TYPE public.facility_report_reason_enum ADD VALUE IF NOT EXISTS 'permanently_closed' BEFORE 'other';

ALTER TABLE public.facility_report
  ADD COLUMN IF NOT EXISTS suggested_value jsonb,
  ADD CONSTRAINT facility_report_suggested_value_object
    CHECK (suggested_value IS NULL OR jsonb_typeof(suggested_value) = 'object');

COMMENT ON COLUMN public.facility_report.suggested_value IS
  'What the reporter says is correct: {first_come, membership_required} (booking_rules), {court_count} (wrong_court_count), {address} (wrong_address)';

-- Called by the web admin with the service role after its own staff check.
CREATE OR REPLACE FUNCTION public.resolve_facility_report(
  p_report_id uuid,
  p_action text,
  p_admin_id uuid,
  p_notes text DEFAULT NULL
)
RETURNS public.facility_report
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_report public.facility_report;
  v_first_come boolean;
  v_membership boolean;
BEGIN
  IF p_action NOT IN ('apply', 'resolve', 'dismiss') THEN
    RAISE EXCEPTION 'INVALID_ACTION' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_report FROM public.facility_report WHERE id = p_report_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'REPORT_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;
  IF v_report.status IN ('dismissed', 'action_taken') THEN
    RAISE EXCEPTION 'ALREADY_RESOLVED' USING ERRCODE = '22023';
  END IF;

  IF p_action = 'apply' THEN
    IF v_report.reason = 'booking_rules' THEN
      v_first_come := (v_report.suggested_value ->> 'first_come')::boolean;
      v_membership := (v_report.suggested_value ->> 'membership_required')::boolean;
      IF v_first_come IS NULL AND v_membership IS NULL THEN
        RAISE EXCEPTION 'NOTHING_TO_APPLY' USING ERRCODE = '22023';
      END IF;
      UPDATE public.facility
         SET is_first_come_first_serve = COALESCE(v_first_come, is_first_come_first_serve),
             membership_required = COALESCE(v_membership, membership_required),
             updated_at = now()
       WHERE id = v_report.facility_id;
    ELSIF v_report.reason = 'permanently_closed' THEN
      UPDATE public.facility SET is_active = false, updated_at = now()
       WHERE id = v_report.facility_id;
    ELSE
      RAISE EXCEPTION 'NOT_APPLICABLE' USING ERRCODE = '22023';
    END IF;
  END IF;

  UPDATE public.facility_report
     SET status = CASE WHEN p_action = 'dismiss' THEN 'dismissed' ELSE 'action_taken' END::public.report_status_enum,
         reviewed_by = p_admin_id,
         reviewed_at = now(),
         admin_notes = COALESCE(NULLIF(btrim(p_notes), ''), admin_notes)
   WHERE id = p_report_id
  RETURNING * INTO v_report;

  RETURN v_report;
END;
$$;

REVOKE ALL ON FUNCTION public.resolve_facility_report(uuid, text, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.resolve_facility_report(uuid, text, uuid, text) TO service_role;
