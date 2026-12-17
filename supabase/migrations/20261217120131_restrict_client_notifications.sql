-- App clients may only notify people they share a game, reference request or booking with.
-- Server paths (definer functions owned by postgres, service_role, cron) are unchanged.
CREATE SCHEMA IF NOT EXISTS private;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.client_may_notify(p_recipient uuid, p_type text, p_target uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT auth.uid() IS NOT NULL AND p_recipient IS NOT NULL AND (
    p_recipient = auth.uid()
    OR (
      p_type IN (
        'match_invitation', 'reminder', 'match_join_request', 'match_join_accepted',
        'match_join_rejected', 'match_player_joined', 'match_cancelled', 'match_updated',
        'match_starting_soon', 'player_kicked', 'player_left', 'feedback_request',
        'feedback_reminder', 'score_confirmation', 'match_spot_opened', 'match_time_suggested',
        'match_time_suggestion_accepted', 'match_time_suggestion_declined'
      )
      AND EXISTS (
        SELECT 1 FROM public.match m
        WHERE m.id = p_target
          AND (m.created_by = auth.uid() OR EXISTS (
                SELECT 1 FROM public.match_participant mp
                WHERE mp.match_id = m.id AND mp.player_id = auth.uid()))
          AND (m.created_by = p_recipient OR EXISTS (
                SELECT 1 FROM public.match_participant mp
                WHERE mp.match_id = m.id AND mp.player_id = p_recipient))
      )
    )
    OR (
      p_type IN ('reference_request_received', 'reference_request_accepted',
                 'reference_request_declined', 'reference_request_dismissed')
      AND (
        EXISTS (SELECT 1 FROM public.rating_reference_request r
                WHERE r.id = p_target
                  AND auth.uid() IN (r.requester_id, r.referee_id)
                  AND p_recipient IN (r.requester_id, r.referee_id))
        OR EXISTS (SELECT 1 FROM public.reference_request r
                   WHERE r.id = p_target
                     AND auth.uid() IN (r.requester_id, r.referee_id)
                     AND p_recipient IN (r.requester_id, r.referee_id))
      )
    )
    OR (
      p_type IN ('booking_created', 'booking_modified', 'booking_confirmed', 'booking_reminder',
                 'booking_cancelled_by_player', 'booking_cancelled_by_org')
      AND EXISTS (
        SELECT 1 FROM public.booking b
        WHERE b.id = p_target
          AND (b.player_id = auth.uid() OR EXISTS (
                SELECT 1 FROM public.organization_member om
                WHERE om.organization_id = b.organization_id
                  AND om.user_id = auth.uid() AND om.left_at IS NULL))
          AND (b.player_id = p_recipient OR EXISTS (
                SELECT 1 FROM public.organization_member om
                WHERE om.organization_id = b.organization_id
                  AND om.user_id = p_recipient AND om.left_at IS NULL))
      )
    )
  );
$function$;

CREATE OR REPLACE FUNCTION private.insert_notification_unchecked(
  p_user_id uuid, p_type public.notification_type_enum, p_target_id uuid, p_title text,
  p_body text, p_payload jsonb, p_priority public.notification_priority_enum,
  p_scheduled_at timestamp with time zone, p_expires_at timestamp with time zone,
  p_organization_id uuid)
 RETURNS public.notification
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  result public.notification;
BEGIN
  INSERT INTO public.notification (
    user_id, type, target_id, title, body, payload, priority, scheduled_at, expires_at, organization_id
  )
  VALUES (
    p_user_id, p_type, p_target_id, p_title, p_body, p_payload, p_priority, p_scheduled_at, p_expires_at, p_organization_id
  )
  RETURNING * INTO result;

  RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION private.insert_notifications_unchecked(p_notifications jsonb)
 RETURNS SETOF public.notification
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  RETURN QUERY
  INSERT INTO public.notification (
    user_id, type, target_id, title, body, payload, priority, scheduled_at, expires_at, organization_id
  )
  SELECT
    (n->>'user_id')::uuid,
    (n->>'type')::public.notification_type_enum,
    (n->>'target_id')::uuid,
    COALESCE(n->>'title', 'Notification'),
    n->>'body',
    COALESCE((n->'payload')::jsonb, '{}'),
    COALESCE((n->>'priority')::public.notification_priority_enum, 'normal'),
    (n->>'scheduled_at')::timestamptz,
    (n->>'expires_at')::timestamptz,
    (n->>'organization_id')::uuid
  FROM jsonb_array_elements(p_notifications) AS n
  RETURNING *;
END;
$function$;

REVOKE ALL ON FUNCTION private.client_may_notify(uuid, text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.insert_notification_unchecked(uuid, public.notification_type_enum, uuid, text, text, jsonb, public.notification_priority_enum, timestamp with time zone, timestamp with time zone, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.insert_notifications_unchecked(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.client_may_notify(uuid, text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.insert_notification_unchecked(uuid, public.notification_type_enum, uuid, text, text, jsonb, public.notification_priority_enum, timestamp with time zone, timestamp with time zone, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.insert_notifications_unchecked(jsonb) TO authenticated, service_role;

-- SECURITY INVOKER so current_user tells a direct app call from a server path.
CREATE OR REPLACE FUNCTION public.insert_notification(p_user_id uuid, p_type notification_type_enum, p_target_id uuid DEFAULT NULL::uuid, p_title text DEFAULT 'Notification'::text, p_body text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb, p_priority notification_priority_enum DEFAULT 'normal'::notification_priority_enum, p_scheduled_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_organization_id uuid DEFAULT NULL::uuid)
 RETURNS notification
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
     AND NOT private.client_may_notify(p_user_id, p_type::text, p_target_id) THEN
    RAISE WARNING 'insert_notification refused: type %, sender %', p_type, auth.uid();
    RETURN NULL;
  END IF;

  RETURN private.insert_notification_unchecked(
    p_user_id, p_type, p_target_id, p_title, p_body, p_payload, p_priority,
    p_scheduled_at, p_expires_at, p_organization_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.insert_notification(p_user_id uuid, p_type text, p_target_id uuid DEFAULT NULL::uuid, p_title text DEFAULT 'Notification'::text, p_body text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb, p_priority text DEFAULT 'normal'::text, p_scheduled_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS notification
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin')
     AND NOT private.client_may_notify(p_user_id, p_type, p_target_id) THEN
    RAISE WARNING 'insert_notification refused: type %, sender %', p_type, auth.uid();
    RETURN NULL;
  END IF;

  RETURN private.insert_notification_unchecked(
    p_user_id, p_type::notification_type_enum, p_target_id, p_title, p_body, p_payload,
    p_priority::notification_priority_enum, p_scheduled_at, p_expires_at, NULL);
END;
$function$;

CREATE OR REPLACE FUNCTION public.insert_notifications(p_notifications jsonb)
 RETURNS SETOF notification
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total integer;
  v_allowed jsonb;
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin') THEN
    v_total := jsonb_array_length(COALESCE(p_notifications, '[]'::jsonb));
    SELECT COALESCE(jsonb_agg(n), '[]'::jsonb) INTO v_allowed
    FROM jsonb_array_elements(COALESCE(p_notifications, '[]'::jsonb)) AS n
    WHERE private.client_may_notify((n->>'user_id')::uuid, n->>'type', (n->>'target_id')::uuid);

    IF jsonb_array_length(v_allowed) < v_total THEN
      RAISE WARNING 'insert_notifications refused % of %, sender %',
        v_total - jsonb_array_length(v_allowed), v_total, auth.uid();
    END IF;
    p_notifications := v_allowed;
  END IF;

  RETURN QUERY SELECT * FROM private.insert_notifications_unchecked(p_notifications);
END;
$function$;
