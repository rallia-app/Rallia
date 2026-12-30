-- The server decides what a report says about itself, an admin does not handle a report about them,
-- and the activity log is written by the server only.
CREATE FUNCTION public.guard_report_insert()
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
  IF TG_TABLE_NAME = 'player_report' AND v_new ->> v_about = v_new ->> 'reporter_id' THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CANNOT_REPORT_YOURSELF';
  END IF;

  NEW.status := 'pending';
  NEW.reviewed_by := NULL;
  NEW.reviewed_at := NULL;
  NEW.admin_notes := NULL;
  NEW.created_at := now();
  NEW.updated_at := now();
  NEW.priority := CASE
    WHEN v_new ->> v_reason IN ('harassment', 'impersonation', 'permanently_closed', 'fake_proof', 'stolen_content') THEN 'high'
    WHEN v_new ->> v_reason IN ('spam', 'no_show', 'wrong_court_count', 'wrong_surface_types', 'outdated_contact_info',
                                'wrong_amenities', 'outdated') THEN 'low'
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
REVOKE ALL ON FUNCTION public.guard_report_insert() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_report_insert BEFORE INSERT ON public.player_report
  FOR EACH ROW EXECUTE FUNCTION public.guard_report_insert('reported_player_id', 'report_type');
CREATE TRIGGER guard_report_insert BEFORE INSERT ON public.facility_report
  FOR EACH ROW EXECUTE FUNCTION public.guard_report_insert('facility_id', 'reason');
CREATE TRIGGER guard_report_insert BEFORE INSERT ON public.proof_report
  FOR EACH ROW EXECUTE FUNCTION public.guard_report_insert('proof_id', 'reason');

-- Nothing writes this older table any more, and it is empty.
DROP POLICY "Authenticated users can create reports" ON public.report;
REVOKE INSERT ON public.report FROM anon, authenticated;

ALTER POLICY "Admins can view all reports" ON public.player_report
  USING ((SELECT private.admin_can('reports.manage')) AND reported_player_id <> (SELECT auth.uid()));
ALTER POLICY "Admins can update reports" ON public.player_report
  USING ((SELECT private.admin_can('reports.manage')) AND reported_player_id <> (SELECT auth.uid()));

CREATE OR REPLACE FUNCTION public.get_player_reports(p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_status report_status_enum DEFAULT NULL::report_status_enum, p_report_type report_type_enum DEFAULT NULL::report_type_enum, p_priority text DEFAULT NULL::text, p_reported_player_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, reporter_id uuid, reporter_name text, reporter_avatar text, reported_player_id uuid, reported_player_name text, reported_player_avatar text, report_type report_type_enum, description text, evidence_urls text[], related_match_id uuid, status report_status_enum, priority text, reviewed_by uuid, reviewer_name text, reviewed_at timestamp with time zone, action_taken text, admin_notes text, resulting_ban_id uuid, created_at timestamp with time zone, updated_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT private.admin_can('reports.manage') THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT
    pr.id,
    pr.reporter_id,
    COALESCE(rp.first_name || ' ' || rp.last_name, rp.display_name, 'Unknown') AS reporter_name,
    rp.profile_picture_url AS reporter_avatar,
    pr.reported_player_id,
    COALESCE(rep.first_name || ' ' || rep.last_name, rep.display_name, 'Unknown') AS reported_player_name,
    rep.profile_picture_url AS reported_player_avatar,
    pr.report_type,
    pr.description,
    pr.evidence_urls,
    pr.related_match_id,
    pr.status,
    pr.priority,
    pr.reviewed_by,
    COALESCE(ap.first_name || ' ' || ap.last_name, ap.display_name, 'System') AS reviewer_name,
    pr.reviewed_at,
    pr.action_taken,
    pr.admin_notes,
    pr.resulting_ban_id,
    pr.created_at,
    pr.updated_at
  FROM public.player_report pr
  LEFT JOIN public.profile rp ON pr.reporter_id = rp.id
  LEFT JOIN public.profile rep ON pr.reported_player_id = rep.id
  LEFT JOIN public.profile ap ON pr.reviewed_by = ap.id
  WHERE
    pr.reported_player_id IS DISTINCT FROM auth.uid()
    AND (p_status IS NULL OR pr.status = p_status)
    AND (p_report_type IS NULL OR pr.report_type = p_report_type)
    AND (p_priority IS NULL OR pr.priority = p_priority)
    AND (p_reported_player_id IS NULL OR pr.reported_player_id = p_reported_player_id)
  ORDER BY
    CASE pr.priority
      WHEN 'urgent' THEN 1
      WHEN 'high' THEN 2
      WHEN 'normal' THEN 3
      WHEN 'low' THEN 4
    END,
    pr.created_at DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_player_report(p_report_id uuid, p_admin_id uuid, p_status report_status_enum, p_action_taken text DEFAULT NULL::text, p_admin_notes text DEFAULT NULL::text, p_ban_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND (p_admin_id IS DISTINCT FROM auth.uid() OR NOT private.admin_can('reports.manage')) THEN
    RAISE EXCEPTION 'p_admin_id must be the calling admin' USING ERRCODE = '42501';
  END IF;
  UPDATE public.player_report
  SET
    status = p_status,
    reviewed_by = p_admin_id,
    reviewed_at = NOW(),
    action_taken = COALESCE(p_action_taken, action_taken),
    admin_notes = COALESCE(p_admin_notes, admin_notes),
    resulting_ban_id = COALESCE(p_ban_id, resulting_ban_id)
  WHERE id = p_report_id AND reported_player_id IS DISTINCT FROM auth.uid();
  
  RETURN FOUND;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_pending_reports_count()
 RETURNS TABLE(total bigint, pending bigint, under_review bigint, high_priority bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT
    COUNT(*)::BIGINT AS total,
    COUNT(*) FILTER (WHERE pr.status = 'pending')::BIGINT AS pending,
    COUNT(*) FILTER (WHERE pr.status = 'under_review')::BIGINT AS under_review,
    COUNT(*) FILTER (WHERE pr.priority IN ('high', 'urgent') AND pr.status = 'pending')::BIGINT AS high_priority
  FROM public.player_report pr
  WHERE pr.status IN ('pending', 'under_review')
    AND pr.reported_player_id IS DISTINCT FROM auth.uid();
END;
$function$;

CREATE OR REPLACE FUNCTION private.log_admin_action(p_admin_id uuid, p_action_type admin_action_type_enum, p_entity_type admin_entity_type_enum, p_entity_id uuid DEFAULT NULL::uuid, p_entity_name text DEFAULT NULL::text, p_old_data jsonb DEFAULT NULL::jsonb, p_new_data jsonb DEFAULT NULL::jsonb, p_metadata jsonb DEFAULT '{}'::jsonb, p_severity text DEFAULT 'info'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_log_id uuid;
  v_severity text := CASE WHEN p_severity = 'critical' THEN 'critical' ELSE 'info' END;
BEGIN
  IF auth.uid() IS NOT NULL AND (p_admin_id IS DISTINCT FROM auth.uid() OR NOT public.is_admin(auth.uid())) THEN
    RAISE EXCEPTION 'p_admin_id must be the calling admin' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.admin_audit_log
    (admin_id, action_type, entity_type, entity_id, entity_name, old_data, new_data, metadata, severity)
  VALUES
    (p_admin_id, p_action_type, p_entity_type, p_entity_id, p_entity_name, p_old_data, p_new_data,
     COALESCE(p_metadata, '{}'::jsonb), COALESCE(p_severity, 'info'))
  RETURNING id INTO v_log_id;

  IF v_severity = 'critical' OR p_action_type IN ('ban', 'delete', 'settings_change') THEN
    -- A series becomes one alert. Only a critical one reaches phones.
    UPDATE public.admin_alert a
       SET metadata = a.metadata || jsonb_build_object('count', (a.metadata->>'count')::int + 1),
           message = format('%s on %s (%s in a row)', p_action_type, p_entity_type, (a.metadata->>'count')::int + 1)
     WHERE a.id = (
       SELECT b.id FROM public.admin_alert b
        WHERE b.source_type = 'audit_log' AND b.severity = v_severity
          AND NOT b.is_read AND NOT b.is_dismissed
          AND b.created_at > now() - interval '10 minutes'
          AND b.metadata @> jsonb_build_object('admin_id', p_admin_id, 'action_type', p_action_type, 'entity_type', p_entity_type)
          AND b.metadata ? 'count'
        ORDER BY b.created_at DESC LIMIT 1);
    IF NOT FOUND THEN
      INSERT INTO public.admin_alert
        (alert_type, title, message, severity, source_type, source_id, target_roles, metadata)
      VALUES (
        CASE WHEN p_action_type = 'ban' THEN 'user_activity'
             WHEN p_action_type IN ('delete', 'settings_change') THEN 'system'
             ELSE 'security' END,
        CASE WHEN p_action_type = 'ban' THEN 'User Banned'
             WHEN p_action_type = 'delete' THEN 'Data Deleted'
             WHEN p_action_type = 'settings_change' THEN 'Configuration Changed'
             ELSE 'Critical Action Performed' END,
        format('%s on %s: %s', p_action_type, p_entity_type, COALESCE(p_entity_name, p_entity_id::text, 'unknown')),
        v_severity, 'audit_log', v_log_id, ARRAY['super_admin'],
        jsonb_build_object('admin_id', p_admin_id, 'action_type', p_action_type, 'entity_type', p_entity_type, 'count', 1));
    END IF;
  END IF;

  RETURN v_log_id;
END;
$function$;
REVOKE ALL ON FUNCTION private.log_admin_action(uuid, public.admin_action_type_enum, public.admin_entity_type_enum, uuid, text, jsonb, jsonb, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.log_admin_action(uuid, public.admin_action_type_enum, public.admin_entity_type_enum, uuid, text, jsonb, jsonb, jsonb, text) TO authenticated, service_role;

-- Runs with the caller's rights. An admin's phone only records what happens on the phone: an export, a page opened.
CREATE OR REPLACE FUNCTION public.log_admin_action(p_admin_id uuid, p_action_type admin_action_type_enum, p_entity_type admin_entity_type_enum, p_entity_id uuid DEFAULT NULL::uuid, p_entity_name text DEFAULT NULL::text, p_old_data jsonb DEFAULT NULL::jsonb, p_new_data jsonb DEFAULT NULL::jsonb, p_metadata jsonb DEFAULT '{}'::jsonb, p_severity text DEFAULT 'info'::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO ''
AS $function$
BEGIN
  IF private.is_client_write() AND (p_action_type, p_entity_type) NOT IN (('export', 'system'), ('view', 'admin')) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN private.log_admin_action(p_admin_id, p_action_type, p_entity_type, p_entity_id, p_entity_name,
                                  p_old_data, p_new_data, p_metadata, p_severity);
END;
$function$;

DROP POLICY "Audit logs are insert-only via function" ON public.admin_audit_log;
REVOKE INSERT ON public.admin_audit_log FROM anon, authenticated;
