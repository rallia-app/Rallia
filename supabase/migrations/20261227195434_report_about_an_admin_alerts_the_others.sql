-- A report about an admin alerts the other admins who handle reports, never the one it is about.
ALTER TABLE public.admin_alert ADD COLUMN hidden_from uuid;
COMMENT ON COLUMN public.admin_alert.hidden_from IS 'The admin this alert is about: they never see it.';

ALTER POLICY "Admins can view their alerts" ON public.admin_alert
  USING (hidden_from IS DISTINCT FROM (SELECT auth.uid())
         AND EXISTS (SELECT 1 FROM public.admin WHERE admin.id = (SELECT auth.uid()) AND admin.role::text = ANY (admin_alert.target_roles)));
ALTER POLICY "Admins can update their alerts" ON public.admin_alert
  USING (hidden_from IS DISTINCT FROM (SELECT auth.uid())
         AND EXISTS (SELECT 1 FROM public.admin WHERE admin.id = (SELECT auth.uid()) AND admin.role::text = ANY (admin_alert.target_roles)));

CREATE OR REPLACE FUNCTION public.get_admin_alerts(
  p_admin_id uuid,
  p_limit int DEFAULT 20,
  p_include_read boolean DEFAULT false
)
RETURNS TABLE (
  id uuid,
  alert_type text,
  title text,
  message text,
  severity text,
  source_type text,
  source_id uuid,
  action_url text,
  metadata jsonb,
  is_read boolean,
  read_at timestamp with time zone,
  created_at timestamp with time zone
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_role text;
BEGIN
  IF p_admin_id IS DISTINCT FROM auth.uid() OR NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'p_admin_id must be the calling admin' USING ERRCODE = '42501';
  END IF;
  SELECT adm.role INTO v_admin_role FROM public.admin adm WHERE adm.id = p_admin_id;

  RETURN QUERY
  SELECT
    a.id,
    a.alert_type,
    a.title,
    a.message,
    a.severity,
    a.source_type,
    a.source_id,
    a.action_url,
    a.metadata,
    a.is_read,
    a.read_at,
    a.created_at
  FROM public.admin_alert a
  WHERE
    v_admin_role = ANY(a.target_roles)
    AND a.hidden_from IS DISTINCT FROM auth.uid()
    AND a.is_dismissed = false
    AND (a.expires_at IS NULL OR a.expires_at > now())
    AND (p_include_read = true OR a.is_read = false)
  ORDER BY
    CASE a.severity
      WHEN 'critical' THEN 1
      WHEN 'warning' THEN 2
      ELSE 3
    END,
    a.created_at DESC
  LIMIT p_limit;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_alert_counts(
  p_admin_id uuid
)
RETURNS TABLE (
  total bigint,
  critical bigint,
  warning bigint,
  info bigint
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_role text;
BEGIN
  IF p_admin_id IS DISTINCT FROM auth.uid() OR NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'p_admin_id must be the calling admin' USING ERRCODE = '42501';
  END IF;
  SELECT adm.role INTO v_admin_role FROM public.admin adm WHERE adm.id = p_admin_id;

  RETURN QUERY
  SELECT
    count(*) as total,
    count(*) FILTER (WHERE a.severity = 'critical') as critical,
    count(*) FILTER (WHERE a.severity = 'warning') as warning,
    count(*) FILTER (WHERE a.severity = 'info') as info
  FROM public.admin_alert a
  WHERE
    v_admin_role = ANY(a.target_roles)
    AND a.hidden_from IS DISTINCT FROM auth.uid()
    AND a.is_dismissed = false
    AND a.is_read = false
    AND (a.expires_at IS NULL OR a.expires_at > now());
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_alert_read(p_alert_id uuid, p_admin_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF p_admin_id IS DISTINCT FROM auth.uid() OR NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'p_admin_id must be the calling admin' USING ERRCODE = '42501';
  END IF;
  UPDATE public.admin_alert a
  SET
    is_read = true,
    read_by = p_admin_id,
    read_at = now()
  WHERE a.id = p_alert_id
    AND a.hidden_from IS DISTINCT FROM auth.uid()
    AND a.is_read = false
    AND EXISTS (SELECT 1 FROM public.admin adm WHERE adm.id = p_admin_id AND adm.role::text = ANY (a.target_roles));

  RETURN FOUND;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.dismiss_alert(p_alert_id uuid, p_admin_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF p_admin_id IS DISTINCT FROM auth.uid() OR NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'p_admin_id must be the calling admin' USING ERRCODE = '42501';
  END IF;
  UPDATE public.admin_alert a
  SET
    is_dismissed = true,
    dismissed_by = p_admin_id,
    dismissed_at = now()
  WHERE a.id = p_alert_id
    AND a.hidden_from IS DISTINCT FROM auth.uid()
    AND a.is_dismissed = false
    AND EXISTS (SELECT 1 FROM public.admin adm WHERE adm.id = p_admin_id AND adm.role::text = ANY (a.target_roles));

  RETURN FOUND;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.notify_admin_push_on_critical_alert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
  functions_url TEXT;
  service_key TEXT;
  v_request_body JSONB;
  v_admins uuid[];
BEGIN
  IF NEW.severity NOT IN ('critical', 'warning') THEN RETURN NEW; END IF;

  SELECT decrypted_secret INTO functions_url FROM vault.decrypted_secrets WHERE name = 'supabase_functions_url' LIMIT 1;
  SELECT decrypted_secret INTO service_key FROM vault.decrypted_secrets WHERE name = 'service_role_key' LIMIT 1;

  IF functions_url IS NULL OR service_key IS NULL THEN
    RAISE WARNING '[notify_admin_push_on_critical_alert] vault secrets missing';
    RETURN NEW;
  END IF;

  v_request_body := jsonb_build_object(
    'alertId', NEW.id, 'alertType', NEW.alert_type, 'title', NEW.title,
    'message', COALESCE(NEW.message, ''), 'severity', NEW.severity,
    'data', jsonb_build_object('action_url', NEW.action_url, 'created_at', NEW.created_at)
  );

  -- The list is sent, so the phones of the hidden admin are left out whatever the function's version.
  IF NEW.hidden_from IS NOT NULL THEN
    SELECT array_agg(a.id) INTO v_admins FROM public.admin a
     WHERE a.id <> NEW.hidden_from AND a.role::text = ANY (NEW.target_roles);
    IF v_admins IS NULL THEN RETURN NEW; END IF;
    v_request_body := v_request_body || jsonb_build_object('adminIds', v_admins);
  END IF;

  BEGIN
    PERFORM net.http_post(
      url := functions_url || '/functions/v1/send-admin-push',
      body := v_request_body,
      headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', service_key)
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Failed to send admin push notification: %', SQLERRM;
  END;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.alert_report_about_admin()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_reason text := replace(NEW.report_type::text, '_', ' ');
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.admin a WHERE a.id = NEW.reported_player_id) THEN
    RETURN NULL;
  END IF;
  -- The report is kept even when the alert fails.
  BEGIN
    -- While nobody has read it, one alert a day speaks for all the reports about that admin.
    UPDATE public.admin_alert a
       SET metadata = a.metadata || jsonb_build_object('count', (a.metadata->>'count')::int + 1),
           message = format('An admin was reported %s times. Last reason: %s. See the player reports.', (a.metadata->>'count')::int + 1, v_reason)
     WHERE a.source_type = 'player_report' AND a.hidden_from = NEW.reported_player_id
       AND NOT a.is_read AND NOT a.is_dismissed AND a.created_at > now() - interval '24 hours';
    IF NOT FOUND THEN
      INSERT INTO public.admin_alert (alert_type, title, message, severity, source_type, source_id, target_roles, hidden_from, metadata)
      SELECT 'security', 'Report about an admin', format('An admin was reported. Reason: %s. See the player reports.', v_reason),
             'critical', 'player_report', NEW.id, r.roles::text[], NEW.reported_player_id, '{"count": 1}'
        FROM private.admin_right r WHERE r.name = 'reports.manage';
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Alert about report % failed: %', NEW.id, SQLERRM;
  END;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.alert_report_about_admin() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER alert_report_about_admin AFTER INSERT ON public.player_report
  FOR EACH ROW EXECUTE FUNCTION public.alert_report_about_admin();
