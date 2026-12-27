-- Same bodies as before; only the check of who calls has changed.


-- people.read ---------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.admin_profiles()
 RETURNS SETOF profile
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM private.assert_admin_right('people.read');
  RETURN QUERY SELECT p.* FROM public.profile p;
END;
$function$;


-- levels.manage -------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.admin_clear_rating_ceiling(p_player_id uuid, p_sport_id uuid, p_reason text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller  uuid := (SELECT auth.uid());
    v_current double precision;
    v_count   integer;
BEGIN
    IF NOT private.admin_can('levels.manage') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ADMIN';
    END IF;

    IF p_reason IS NULL OR btrim(p_reason) = '' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REASON_REQUIRED';
    END IF;

    SELECT rs.value
      INTO v_current
      FROM player_sport ps
      JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
      JOIN rating_score rs         ON rs.id  = prs.rating_score_id
     WHERE ps.player_id = p_player_id
       AND ps.sport_id  = p_sport_id;

    IF v_current IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NO_ACTIVE_RATING';
    END IF;

    UPDATE player_rating_history h
       SET admin_cleared_at   = now(),
           admin_cleared_by   = v_caller,
           admin_clear_reason = p_reason
     WHERE h.player_id = p_player_id
       AND h.sport_id  = p_sport_id
       AND h.admin_cleared_at IS NULL
       AND h.rating_value > v_current
       AND h.recorded_at >= now() - make_interval(days => public.lt_prize_rating_ceiling_days());

    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$function$;


-- reports.manage ------------------------------------------------------------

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
    (p_status IS NULL OR pr.status = p_status)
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
  WHERE id = p_report_id;
  
  RETURN FOUND;
END;
$function$;


-- communities.read ----------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_admin_networks(p_search text DEFAULT NULL::text, p_network_type text DEFAULT NULL::text, p_is_certified boolean DEFAULT NULL::boolean, p_sport_id uuid DEFAULT NULL::uuid, p_is_private boolean DEFAULT NULL::boolean, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0)
 RETURNS TABLE(id uuid, name text, description text, network_type text, network_type_display text, is_private boolean, is_certified boolean, certified_at timestamp with time zone, member_count integer, max_members integer, cover_image_url text, sport_id uuid, sport_name text, created_by uuid, creator_name text, created_at timestamp with time zone, total_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total BIGINT;
BEGIN
  -- Verify caller is an admin
  PERFORM private.assert_admin_right('communities.read');
  
  -- Get total count first
  -- Sport filter logic: if p_sport_id is provided, include networks with that sport OR with NULL (both sports)
  SELECT COUNT(*) INTO v_total
  FROM network n
  JOIN network_type nt ON nt.id = n.network_type_id
  WHERE 
    (p_search IS NULL OR n.name ILIKE '%' || p_search || '%')
    AND (p_network_type IS NULL OR nt.name = p_network_type)
    AND (p_is_certified IS NULL OR COALESCE(n.is_certified, FALSE) = p_is_certified)
    AND (p_sport_id IS NULL OR n.sport_id = p_sport_id OR n.sport_id IS NULL)
    AND (p_is_private IS NULL OR n.is_private = p_is_private)
    AND n.archived_at IS NULL;
  
  RETURN QUERY
  SELECT 
    n.id,
    n.name::TEXT,
    n.description::TEXT,
    nt.name::TEXT AS network_type,
    nt.display_name::TEXT AS network_type_display,
    n.is_private,
    COALESCE(n.is_certified, FALSE) AS is_certified,
    n.certified_at,
    COALESCE(n.member_count, 0)::INTEGER AS member_count,
    n.max_members::INTEGER,
    n.cover_image_url::TEXT,
    n.sport_id,
    COALESCE(s.name, 'Both Sports')::TEXT AS sport_name,
    n.created_by,
    COALESCE(p.display_name, CONCAT(p.first_name, ' ', p.last_name))::TEXT AS creator_name,
    n.created_at,
    v_total AS total_count
  FROM network n
  JOIN network_type nt ON nt.id = n.network_type_id
  LEFT JOIN sport s ON s.id = n.sport_id
  LEFT JOIN profile p ON p.id = n.created_by
  WHERE 
    (p_search IS NULL OR n.name ILIKE '%' || p_search || '%')
    AND (p_network_type IS NULL OR nt.name = p_network_type)
    AND (p_is_certified IS NULL OR COALESCE(n.is_certified, FALSE) = p_is_certified)
    AND (p_sport_id IS NULL OR n.sport_id = p_sport_id OR n.sport_id IS NULL)
    AND (p_is_private IS NULL OR n.is_private = p_is_private)
    AND n.archived_at IS NULL
  ORDER BY n.created_at DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_admin_network_detail(p_network_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_result JSONB;
BEGIN
  -- Verify caller is an admin
  PERFORM private.assert_admin_right('communities.read');
  
  SELECT jsonb_build_object(
    'id', n.id,
    'name', n.name,
    'description', n.description,
    'network_type', nt.name,
    'network_type_display', nt.display_name,
    'is_private', n.is_private,
    'is_certified', COALESCE(n.is_certified, FALSE),
    'certified_at', n.certified_at,
    'certified_by', n.certified_by,
    'certification_notes', n.certification_notes,
    'certified_by_name', (
      SELECT COALESCE(cp.display_name, CONCAT(cp.first_name, ' ', cp.last_name))
      FROM profile cp
      WHERE cp.id = n.certified_by
    ),
    'member_count', COALESCE(n.member_count, 0),
    'max_members', n.max_members,
    'cover_image_url', n.cover_image_url,
    'sport_id', n.sport_id,
    'sport_name', s.name,
    'invite_code', n.invite_code,
    'created_by', n.created_by,
    'creator_name', (
      SELECT COALESCE(cp.display_name, CONCAT(cp.first_name, ' ', cp.last_name))
      FROM profile cp
      WHERE cp.id = n.created_by
    ),
    'created_at', n.created_at,
    'updated_at', n.updated_at,
    'archived_at', n.archived_at,
    'members', (
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', nm.id,
        'player_id', nm.player_id,
        'player_name', COALESCE(mp.display_name, CONCAT(mp.first_name, ' ', mp.last_name)),
        'player_avatar', mp.profile_picture_url,  -- FIXED: was avatar_url
        'role', nm.role,
        'status', nm.status,
        'joined_at', nm.joined_at
      ) ORDER BY nm.joined_at), '[]'::jsonb)
      FROM network_member nm
      JOIN profile mp ON mp.id = nm.player_id
      WHERE nm.network_id = n.id
        AND nm.status = 'active'
    ),
    'favorite_facilities', (
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', f.id,
        'name', f.name,
        'address', f.address
      )), '[]'::jsonb)
      FROM network_favorite_facility nff
      JOIN facility f ON f.id = nff.facility_id
      WHERE nff.network_id = n.id
    )
  ) INTO v_result
  FROM network n
  JOIN network_type nt ON nt.id = n.network_type_id
  LEFT JOIN sport s ON s.id = n.sport_id
  WHERE n.id = p_network_id;
  
  IF v_result IS NULL THEN
    RAISE EXCEPTION 'Network not found';
  END IF;
  
  RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_admin_setting(p_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_value JSONB;
BEGIN
  PERFORM private.assert_admin_right('communities.read');
  SELECT value INTO v_value
  FROM admin_settings
  WHERE key = p_key;
  
  RETURN v_value;
END;
$function$;


-- communities.manage --------------------------------------------------------

CREATE OR REPLACE FUNCTION public.admin_certify_network(p_network_id uuid, p_is_certified boolean, p_notes text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_admin_id UUID;
  v_network_type TEXT;
BEGIN
  -- Get calling user's admin ID
  SELECT a.id INTO v_admin_id
  FROM admin a
  WHERE a.id = auth.uid() AND private.admin_can('communities.manage');
  
  IF v_admin_id IS NULL THEN
    RETURN jsonb_build_object('success', FALSE, 'error', 'Not authorized');
  END IF;
  
  -- Check network exists and get its type via JOIN
  SELECT nt.name INTO v_network_type
  FROM network n
  JOIN network_type nt ON nt.id = n.network_type_id
  WHERE n.id = p_network_id;
  
  IF v_network_type IS NULL THEN
    RETURN jsonb_build_object('success', FALSE, 'error', 'Network not found');
  END IF;
  
  -- Only communities can be certified
  IF v_network_type != 'community' THEN
    RETURN jsonb_build_object('success', FALSE, 'error', 'Only communities can be certified');
  END IF;
  
  -- Update certification status
  UPDATE network
  SET 
    is_certified = p_is_certified,
    certified_at = CASE WHEN p_is_certified THEN NOW() ELSE NULL END,
    certified_by = CASE WHEN p_is_certified THEN v_admin_id ELSE NULL END,
    certification_notes = p_notes,
    updated_at = NOW()
  WHERE id = p_network_id;
  
  RETURN jsonb_build_object('success', TRUE);
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_delete_network(p_network_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_admin_id UUID;
  v_network_name TEXT;
  v_network_type TEXT;
  v_member_ids UUID[];
  v_member_id UUID;
  v_title_en TEXT;
  v_body_en TEXT;
  v_title_fr TEXT;
  v_body_fr TEXT;
  v_is_fr BOOLEAN;
  v_members_count INTEGER;
BEGIN
  -- Get calling user's admin ID
  SELECT a.id INTO v_admin_id
  FROM admin a
  WHERE a.id = auth.uid() AND private.admin_can('communities.manage');
  
  IF v_admin_id IS NULL THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error', 'Unauthorized: Admin access required'
    );
  END IF;

  -- Get network info via JOIN
  SELECT n.name, nt.name
  INTO v_network_name, v_network_type
  FROM network n
  JOIN network_type nt ON nt.id = n.network_type_id
  WHERE n.id = p_network_id;

  IF v_network_name IS NULL THEN
    RETURN jsonb_build_object(
      'success', FALSE,
      'error', 'Network not found'
    );
  END IF;

  -- Get all member user IDs (player.id references profile.id which is the user ID)
  SELECT ARRAY_AGG(DISTINCT p.id)
  INTO v_member_ids
  FROM network_member nm
  JOIN player p ON nm.player_id = p.id
  WHERE nm.network_id = p_network_id
  AND nm.status = 'active';

  v_members_count := COALESCE(array_length(v_member_ids, 1), 0);

  -- Prepare bilingual notification content based on network type; the loop
  -- below picks per-recipient by preferred_locale.
  IF v_network_type = 'player_group' THEN
    v_title_en := 'Group Deleted';
    v_body_en  := format('The group "%s" has been deleted by an administrator.', v_network_name);
    v_title_fr := 'Groupe supprimé';
    v_body_fr  := format('Le groupe « %s » a été supprimé par un administrateur.', v_network_name);
  ELSE
    v_title_en := 'Community Deleted';
    v_body_en  := format('The community "%s" has been deleted by an administrator.', v_network_name);
    v_title_fr := 'Communauté supprimée';
    v_body_fr  := format('La communauté « %s » a été supprimée par un administrateur.', v_network_name);
  END IF;
  IF p_reason IS NOT NULL AND p_reason != '' THEN
    v_body_en := v_body_en || format(' Reason: %s', p_reason);
    v_body_fr := v_body_fr || format(' Raison : %s', p_reason);
  END IF;

  -- Send notifications to all members
  IF v_member_ids IS NOT NULL AND v_members_count > 0 THEN
    FOREACH v_member_id IN ARRAY v_member_ids
    LOOP
      v_is_fr := public.lt_user_is_fr(v_member_id);
      BEGIN
        PERFORM insert_notification(
          p_user_id := v_member_id,
          p_type := 'network_deleted'::notification_type_enum,
          p_target_id := p_network_id,
          p_title := CASE WHEN v_is_fr THEN v_title_fr ELSE v_title_en END,
          p_body := CASE WHEN v_is_fr THEN v_body_fr ELSE v_body_en END,
          p_payload := jsonb_build_object(
            'network_name', v_network_name,
            'network_type', v_network_type,
            'reason', COALESCE(p_reason, ''),
            'deleted_by', v_admin_id
          )
        );
      EXCEPTION WHEN OTHERS THEN
        -- Continue even if notification fails
        NULL;
      END;
    END LOOP;
  END IF;

  -- Log the deletion in admin_audit_log (correct table name)
  INSERT INTO admin_audit_log (
    admin_id,
    action_type,
    entity_type,
    entity_id,
    old_data,
    metadata
  ) VALUES (
    v_admin_id,
    'delete'::admin_action_type_enum,
    'network'::admin_entity_type_enum,
    p_network_id,
    jsonb_build_object(
      'network_name', v_network_name,
      'network_type', v_network_type
    ),
    jsonb_build_object(
      'reason', COALESCE(p_reason, ''),
      'members_notified', v_members_count
    )
  );

  -- Delete the network (cascades to members, matches, etc.)
  DELETE FROM network WHERE id = p_network_id;

  RETURN jsonb_build_object(
    'success', TRUE,
    'network_name', v_network_name,
    'members_notified', v_members_count
  );

EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object(
    'success', FALSE,
    'error', SQLERRM
  );
END;
$function$;


-- activity_log.read ---------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_admin_audit_log(p_limit integer DEFAULT 50, p_offset integer DEFAULT 0, p_admin_id uuid DEFAULT NULL::uuid, p_action_type text DEFAULT NULL::text, p_entity_type text DEFAULT NULL::text, p_severity text DEFAULT NULL::text, p_start_date timestamp with time zone DEFAULT NULL::timestamp with time zone, p_end_date timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS TABLE(id uuid, admin_id uuid, admin_name text, admin_email text, admin_role text, action_type text, entity_type text, entity_id uuid, entity_name text, old_data jsonb, new_data jsonb, metadata jsonb, severity text, created_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT private.admin_can('activity_log.read') THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT
    l.id,
    l.admin_id,
    COALESCE(p.first_name || ' ' || p.last_name, p.display_name, 'Unknown Admin') as admin_name,
    p.email as admin_email,
    adm.role::text as admin_role,
    l.action_type::text,
    l.entity_type::text,
    l.entity_id,
    l.entity_name,
    l.old_data,
    l.new_data,
    l.metadata,
    l.severity,
    l.created_at
  FROM public.admin_audit_log l
  LEFT JOIN public.admin adm ON adm.id = l.admin_id
  LEFT JOIN public.profile p ON p.id = l.admin_id
  WHERE
    (p_admin_id IS NULL OR l.admin_id = p_admin_id)
    AND (p_action_type IS NULL OR l.action_type = p_action_type::admin_action_type_enum)
    AND (p_entity_type IS NULL OR l.entity_type = p_entity_type::admin_entity_type_enum)
    AND (p_severity IS NULL OR l.severity = p_severity)
    AND (p_start_date IS NULL OR l.created_at >= p_start_date)
    AND (p_end_date IS NULL OR l.created_at <= p_end_date)
  ORDER BY l.created_at DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_audit_log_stats(p_days integer DEFAULT 7)
 RETURNS TABLE(total_actions bigint, actions_by_type jsonb, actions_by_admin jsonb, actions_by_severity jsonb, daily_counts jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  PERFORM private.assert_admin_right('activity_log.read');
  RETURN QUERY
  WITH date_range AS (
    SELECT now() - (p_days || ' days')::interval as start_date
  ),
  logs AS (
    SELECT * FROM public.admin_audit_log
    WHERE created_at >= (SELECT start_date FROM date_range)
  ),
  by_type AS (
    SELECT jsonb_object_agg(action_type, cnt) as data
    FROM (
      SELECT action_type, count(*) as cnt
      FROM logs
      GROUP BY action_type
    ) t
  ),
  by_admin AS (
    SELECT jsonb_object_agg(
      COALESCE(p.first_name || ' ' || p.last_name, p.display_name, l.admin_id::text), 
      cnt
    ) as data
    FROM (
      SELECT admin_id, count(*) as cnt
      FROM logs
      GROUP BY admin_id
    ) l
    LEFT JOIN public.profile p ON p.id = l.admin_id
  ),
  by_severity AS (
    SELECT jsonb_object_agg(severity, cnt) as data
    FROM (
      SELECT severity, count(*) as cnt
      FROM logs
      GROUP BY severity
    ) t
  ),
  daily AS (
    SELECT jsonb_agg(
      jsonb_build_object('date', d, 'count', cnt)
      ORDER BY d
    ) as data
    FROM (
      SELECT date_trunc('day', created_at)::date as d, count(*) as cnt
      FROM logs
      GROUP BY date_trunc('day', created_at)::date
    ) t
  )
  SELECT 
    (SELECT count(*) FROM logs),
    COALESCE((SELECT data FROM by_type), '{}'::jsonb),
    COALESCE((SELECT data FROM by_admin), '{}'::jsonb),
    COALESCE((SELECT data FROM by_severity), '{}'::jsonb),
    COALESCE((SELECT data FROM daily), '[]'::jsonb);
END;
$function$;


-- announcements.send --------------------------------------------------------

CREATE OR REPLACE FUNCTION public.count_announcement_audience(p_language text DEFAULT NULL::text, p_sport_id uuid DEFAULT NULL::uuid, p_market_id uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_metadata jsonb;
  v_count int;
BEGIN
  IF NOT private.admin_can('announcements.send') THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  v_metadata := CASE
    WHEN p_language IS NULL AND p_sport_id IS NULL AND p_market_id IS NULL THEN '{}'::jsonb
    ELSE jsonb_build_object('audience',
      jsonb_strip_nulls(jsonb_build_object(
        'language', p_language, 'sport_id', p_sport_id, 'market_id', p_market_id)))
  END;

  SELECT count(*)::int INTO v_count
  FROM conversation_participant cp
  WHERE cp.conversation_id = 'a11a0002-0000-4000-8000-000000000001'::uuid
    AND cp.player_id <> 'a11a0000-0000-4000-8000-000000000001'::uuid
    AND public.announcement_reaches(cp.player_id, cp.conversation_id, v_metadata);

  RETURN v_count;
END;
$function$;

CREATE OR REPLACE FUNCTION public.post_global_announcement(p_content text, p_language text DEFAULT NULL::text, p_sport_id uuid DEFAULT NULL::uuid, p_market_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  c_system_sender constant uuid := 'a11a0000-0000-4000-8000-000000000001';
  c_global_channel constant uuid := 'a11a0002-0000-4000-8000-000000000001';
  v_message_id uuid;
  v_metadata jsonb;
BEGIN
  IF NOT private.admin_can('announcements.send') THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  IF p_content IS NULL OR btrim(p_content) = '' THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'EMPTY_CONTENT';
  END IF;

  IF p_language IS NOT NULL AND p_language NOT IN ('en', 'fr') THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_LANGUAGE';
  END IF;

  IF p_sport_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.sport WHERE id = p_sport_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_SPORT';
  END IF;

  IF p_market_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.market WHERE id = p_market_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_MARKET';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.conversation
    WHERE id = c_global_channel AND conversation_type = 'announcement'
  ) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CHANNEL_NOT_FOUND';
  END IF;

  v_metadata := jsonb_build_object('posted_by', auth.uid());
  IF p_language IS NOT NULL OR p_sport_id IS NOT NULL OR p_market_id IS NOT NULL THEN
    v_metadata := v_metadata || jsonb_build_object(
      'audience', jsonb_strip_nulls(jsonb_build_object(
        'language', p_language, 'sport_id', p_sport_id, 'market_id', p_market_id))
    );
  END IF;

  INSERT INTO public.message (conversation_id, sender_id, content, message_type, metadata)
  VALUES (c_global_channel, c_system_sender, btrim(p_content), 'announcement', v_metadata)
  RETURNING id INTO v_message_id;

  RETURN v_message_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_broadcast_recipients(p_sport_ids uuid[] DEFAULT NULL::uuid[], p_locales text[] DEFAULT NULL::text[], p_city text DEFAULT NULL::text, p_province text DEFAULT NULL::text, p_country text DEFAULT NULL::text, p_active_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_inactive_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_joined_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_joined_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_subscription text DEFAULT NULL::text, p_genders text[] DEFAULT NULL::text[], p_min_age integer DEFAULT NULL::integer, p_max_age integer DEFAULT NULL::integer)
 RETURNS TABLE(user_id uuid, email text, first_name text, preferred_locale text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT private.admin_can('announcements.send') THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY

  SELECT
    p.id                                        AS user_id,
    p.email,
    p.first_name,
    COALESCE(p.preferred_locale::text, 'en-US') AS preferred_locale
  FROM public.profile p
  LEFT JOIN public.player pl ON pl.id = p.id
  WHERE p.onboarding_completed = TRUE
    AND p.email IS NOT NULL
    AND p.email_status = 'ok'
    AND NOT p.is_demo
    AND (p.account_status IS NULL OR p.account_status = 'active')
    -- Locale (multi)
    AND (p_locales IS NULL OR p.preferred_locale::text = ANY(p_locales))
    -- Location
    AND (p_city IS NULL OR pl.city ILIKE p_city)
    AND (p_province IS NULL OR pl.province ILIKE p_province)
    AND (p_country IS NULL OR pl.country ILIKE p_country)
    -- Activity window
    AND (p_active_since IS NULL OR p.last_active_at >= p_active_since)
    AND (p_inactive_before IS NULL OR p.last_active_at < p_inactive_before)
    -- Signup window
    AND (p_joined_since IS NULL OR p.created_at >= p_joined_since)
    AND (p_joined_before IS NULL OR p.created_at < p_joined_before)
    -- Demographics
    AND (p_genders IS NULL OR pl.gender::text = ANY(p_genders))
    AND (
      p_min_age IS NULL
      OR (p.birth_date IS NOT NULL
          AND p.birth_date <= (CURRENT_DATE - make_interval(years => p_min_age)))
    )
    AND (
      p_max_age IS NULL
      OR (p.birth_date IS NOT NULL
          AND p.birth_date > (CURRENT_DATE - make_interval(years => p_max_age + 1)))
    )
    -- Sport (multi, OR)
    AND (
      p_sport_ids IS NULL OR EXISTS (
        SELECT 1 FROM public.player_sport ps
        WHERE ps.player_id = p.id AND ps.sport_id = ANY(p_sport_ids)
      )
    )
    -- Subscription state
    AND (
      p_subscription IS NULL
      OR (p_subscription = 'subscribers' AND EXISTS (
            SELECT 1 FROM public.player_subscription sub
            WHERE sub.player_id = p.id AND sub.status = 'active'))
      OR (p_subscription = 'non_subscribers' AND NOT EXISTS (
            SELECT 1 FROM public.player_subscription sub
            WHERE sub.player_id = p.id AND sub.status = 'active'))
    )
    -- Consent
    AND NOT EXISTS (
      SELECT 1 FROM public.notification_preference np
      WHERE np.user_id           = p.id
        AND np.notification_type = 'admin_broadcast'
        AND np.channel           = 'email'
        AND np.enabled           = FALSE
    );
END;
$function$;


-- campaigns.manage ----------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_utm_campaign(p_slug text, p_display_name text, p_description text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_id UUID;
  v_slug TEXT;
BEGIN
  PERFORM private.assert_admin_right('campaigns.manage');

  IF p_slug IS NULL OR p_slug = '' THEN
    RAISE EXCEPTION 'create_utm_campaign: slug is required';
  END IF;

  -- Normalize to lowercase before validating + storing. Prevents the same
  -- campaign existing twice with different casing.
  v_slug := lower(p_slug);

  IF v_slug !~ '^[a-z0-9_]+$' THEN
    RAISE EXCEPTION 'create_utm_campaign: slug must be snake_case (a-z, 0-9, _)';
  END IF;

  IF p_display_name IS NULL OR p_display_name = '' THEN
    RAISE EXCEPTION 'create_utm_campaign: display_name is required';
  END IF;

  INSERT INTO public.utm_campaign (slug, display_name, description, created_by)
  VALUES (v_slug, p_display_name, NULLIF(p_description, ''), auth.uid())
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.archive_utm_campaign(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM private.assert_admin_right('campaigns.manage');

  UPDATE public.utm_campaign
  SET is_active = false,
      archived_at = now()
  WHERE id = p_id AND is_active;
END;
$function$;


-- analytics.read ------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.list_utm_campaigns(p_include_archived boolean DEFAULT false)
 RETURNS TABLE(id uuid, slug text, display_name text, description text, is_active boolean, created_at timestamp with time zone, archived_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
#variable_conflict use_column
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  RETURN QUERY
  SELECT c.id, c.slug, c.display_name, c.description, c.is_active,
         c.created_at, c.archived_at
  FROM public.utm_campaign c
  WHERE p_include_archived OR c.is_active
  ORDER BY c.is_active DESC, c.created_at DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_utm_signup_stats(p_days integer DEFAULT 30)
 RETURNS TABLE(utm_source text, utm_medium text, utm_campaign text, signups bigint, matches_created bigint, matches_played bigint, match_creators bigint, match_players bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_since timestamptz := now() - make_interval(days => GREATEST(p_days, 1));
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  RETURN QUERY
  WITH cohort AS (
    SELECT
      p.id,
      COALESCE(p.utm_source,   '(none)') AS u_source,
      COALESCE(p.utm_medium,   '(none)') AS u_medium,
      COALESCE(p.utm_campaign, '(none)') AS u_campaign
    FROM public.profile p
    WHERE p.created_at >= v_since
      AND NOT p.is_demo
      AND (p.utm_source IS NOT NULL
           OR p.utm_medium IS NOT NULL
           OR p.utm_campaign IS NOT NULL)
  ),
  match_created AS (
    SELECT m.created_by AS player_id, COUNT(*)::bigint AS n
    FROM public.match m
    WHERE m.created_at >= v_since
    GROUP BY m.created_by
  ),
  match_played AS (
    SELECT mp.player_id, COUNT(DISTINCT mp.match_id)::bigint AS n
    FROM public.match_participant mp
    JOIN public.match_result mr ON mr.match_id = mp.match_id
    WHERE mr.created_at >= v_since
    GROUP BY mp.player_id
  )
  -- cohort LEFT JOIN the two per-player aggregates yields exactly one row per
  -- cohort player, so COUNT(*) FILTER (...) counts distinct players, never the
  -- match fan-out.
  SELECT
    c.u_source AS utm_source,
    c.u_medium AS utm_medium,
    c.u_campaign AS utm_campaign,
    COUNT(*)::bigint AS signups,
    COALESCE(SUM(mc.n), 0)::bigint AS matches_created,
    COALESCE(SUM(mp.n), 0)::bigint AS matches_played,
    COUNT(*) FILTER (WHERE mc.n IS NOT NULL)::bigint AS match_creators,
    COUNT(*) FILTER (WHERE mp.n IS NOT NULL)::bigint AS match_players
  FROM cohort c
  LEFT JOIN match_created mc ON mc.player_id = c.id
  LEFT JOIN match_played  mp ON mp.player_id = c.id
  GROUP BY c.u_source, c.u_medium, c.u_campaign
  ORDER BY signups DESC, c.u_campaign;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_utm_totals_with_comparison(p_days integer DEFAULT 7)
 RETURNS TABLE(current_signups bigint, current_total_signups bigint, current_matches_created bigint, current_matches_played bigint, previous_signups bigint, previous_total_signups bigint, previous_matches_created bigint, previous_matches_played bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
#variable_conflict use_column
DECLARE
  v_days       integer     := GREATEST(p_days, 1);
  v_now        timestamptz := now();
  v_cur_start  timestamptz := v_now - make_interval(days => v_days);
  v_prev_start timestamptz := v_now - make_interval(days => v_days * 2);
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  RETURN QUERY
  WITH cohort_current AS (
    SELECT p.id FROM public.profile p
    WHERE p.created_at >= v_cur_start
      AND NOT p.is_demo
      AND (p.utm_source IS NOT NULL
           OR p.utm_medium IS NOT NULL
           OR p.utm_campaign IS NOT NULL)
  ),
  cohort_previous AS (
    SELECT p.id FROM public.profile p
    WHERE p.created_at >= v_prev_start AND p.created_at < v_cur_start
      AND NOT p.is_demo
      AND (p.utm_source IS NOT NULL
           OR p.utm_medium IS NOT NULL
           OR p.utm_campaign IS NOT NULL)
  ),
  -- Pre-aggregate per-player match counts so the cohort join doesn't
  -- multiply rows. Same pattern as get_utm_signup_stats.
  cur_match_created AS (
    SELECT m.created_by AS player_id, COUNT(*)::bigint AS n
    FROM public.match m
    WHERE m.created_at >= v_cur_start
    GROUP BY m.created_by
  ),
  cur_match_played AS (
    SELECT mp.player_id, COUNT(DISTINCT mp.match_id)::bigint AS n
    FROM public.match_participant mp
    JOIN public.match_result mr ON mr.match_id = mp.match_id
    WHERE mr.created_at >= v_cur_start
    GROUP BY mp.player_id
  ),
  prev_match_created AS (
    SELECT m.created_by AS player_id, COUNT(*)::bigint AS n
    FROM public.match m
    WHERE m.created_at >= v_prev_start AND m.created_at < v_cur_start
    GROUP BY m.created_by
  ),
  prev_match_played AS (
    SELECT mp.player_id, COUNT(DISTINCT mp.match_id)::bigint AS n
    FROM public.match_participant mp
    JOIN public.match_result mr ON mr.match_id = mp.match_id
    WHERE mr.created_at >= v_prev_start AND mr.created_at < v_cur_start
    GROUP BY mp.player_id
  )
  SELECT
    -- current period
    (SELECT count(*)::bigint FROM cohort_current),
    (SELECT count(*)::bigint FROM public.profile WHERE created_at >= v_cur_start AND NOT is_demo),
    COALESCE((
      SELECT SUM(mc.n)::bigint
      FROM cohort_current c
      LEFT JOIN cur_match_created mc ON mc.player_id = c.id
    ), 0),
    COALESCE((
      SELECT SUM(mp.n)::bigint
      FROM cohort_current c
      LEFT JOIN cur_match_played mp ON mp.player_id = c.id
    ), 0),
    -- previous period
    (SELECT count(*)::bigint FROM cohort_previous),
    (SELECT count(*)::bigint FROM public.profile
      WHERE created_at >= v_prev_start AND created_at < v_cur_start AND NOT is_demo),
    COALESCE((
      SELECT SUM(mc.n)::bigint
      FROM cohort_previous c
      LEFT JOIN prev_match_created mc ON mc.player_id = c.id
    ), 0),
    COALESCE((
      SELECT SUM(mp.n)::bigint
      FROM cohort_previous c
      LEFT JOIN prev_match_played mp ON mp.player_id = c.id
    ), 0);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_invitation_stats(p_days integer DEFAULT 30)
 RETURNS TABLE(invitation_type text, clicks bigint, unique_devices bigint, attributed_signups bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_since timestamptz := now() - make_interval(days => GREATEST(p_days, 1));
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  RETURN QUERY
  WITH click_agg AS (
    SELECT
      COALESCE(rlc.invitation_type, 'referral') AS itype,
      COUNT(*)::bigint AS clicks,
      -- Visitor identity: prefer PostHog distinct_id (set by UtmCapture from
      -- the ph_did cookie); fall back to ip+ua for visitors whose cookie
      -- hadn't been written yet on first-touch SSR.
      COUNT(DISTINCT COALESCE(
        rlc.web_distinct_id,
        rlc.ip_address || '|' || COALESCE(rlc.user_agent, '')
      ))::bigint AS unique_devices
    FROM public.referral_link_click rlc
    WHERE rlc.created_at >= v_since
    GROUP BY 1
  ),
  signup_agg AS (
    SELECT
      p.referral_invitation_type AS itype,
      COUNT(*)::bigint AS attributed_signups
    FROM public.profile p
    WHERE p.referral_invitation_type IS NOT NULL
      AND NOT p.is_demo
      AND p.created_at >= v_since
    GROUP BY 1
  ),
  combined AS (
    SELECT itype FROM click_agg
    UNION
    SELECT itype FROM signup_agg
  )
  SELECT
    t.itype AS invitation_type,
    COALESCE(c.clicks, 0)::bigint AS clicks,
    COALESCE(c.unique_devices, 0)::bigint AS unique_devices,
    COALESCE(s.attributed_signups, 0)::bigint AS attributed_signups
  FROM combined t
  LEFT JOIN click_agg  c ON c.itype = t.itype
  LEFT JOIN signup_agg s ON s.itype = t.itype
  ORDER BY COALESCE(c.clicks, 0) DESC, t.itype;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_invitation_top_targets(p_invitation_type text, p_days integer DEFAULT 30, p_limit integer DEFAULT 5)
 RETURNS TABLE(target_id text, clicks bigint, unique_devices bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_since timestamptz := now() - make_interval(days => GREATEST(p_days, 1));
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  RETURN QUERY
  SELECT
    agg.tid AS target_id,
    agg.c::bigint AS clicks,
    agg.u::bigint AS unique_devices
  FROM (
    SELECT
      COALESCE(rlc.target_id, '(none)') AS tid,
      COUNT(*) AS c,
      COUNT(DISTINCT COALESCE(
        rlc.web_distinct_id,
        rlc.ip_address || '|' || COALESCE(rlc.user_agent, '')
      )) AS u
    FROM public.referral_link_click rlc
    WHERE rlc.created_at >= v_since
      AND COALESCE(rlc.invitation_type, 'referral') = p_invitation_type
    GROUP BY COALESCE(rlc.target_id, '(none)')
  ) agg
  ORDER BY agg.c DESC, agg.tid
  LIMIT GREATEST(p_limit, 1);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_invitation_clicks_timeseries(p_days integer DEFAULT 30)
 RETURNS TABLE(invitation_type text, bucket_date date, clicks bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_start date := (now() - make_interval(days => GREATEST(p_days, 1)))::date;
  v_end   date := now()::date;
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  -- Cross-join distinct types × all days so empty days appear as zero.
  RETURN QUERY
  WITH active_types AS (
    SELECT DISTINCT COALESCE(rlc.invitation_type, 'referral') AS itype
    FROM public.referral_link_click rlc
    WHERE rlc.created_at::date >= v_start
  ),
  days AS (
    SELECT generated::date AS d
    FROM generate_series(v_start, v_end, INTERVAL '1 day') AS generated
  ),
  click_counts AS (
    SELECT
      COALESCE(rlc.invitation_type, 'referral') AS itype,
      rlc.created_at::date AS d,
      COUNT(*)::bigint AS c
    FROM public.referral_link_click rlc
    WHERE rlc.created_at::date >= v_start
    GROUP BY 1, 2
  )
  SELECT
    t.itype AS invitation_type,
    d.d AS bucket_date,
    COALESCE(cc.c, 0)::bigint AS clicks
  FROM active_types t
  CROSS JOIN days d
  LEFT JOIN click_counts cc ON cc.itype = t.itype AND cc.d = d.d
  ORDER BY t.itype, d.d;
END;
$function$;

CREATE OR REPLACE FUNCTION public.resolve_invitation_targets(p_invitation_type text, p_target_ids text[])
 RETURNS TABLE(target_id text, display_name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM private.assert_admin_right('analytics.read');

  IF p_target_ids IS NULL OR array_length(p_target_ids, 1) IS NULL THEN
    RETURN;
  END IF;

  IF p_invitation_type = 'match' THEN
    RETURN QUERY
    SELECT
      tid AS target_id,
      COALESCE(
        NULLIF(
          concat_ws(' · ',
            initcap(s.name::text),
            to_char(m.match_date, 'YYYY-MM-DD'),
            substring(m.start_time::text FROM 1 FOR 5),
            COALESCE(NULLIF(f.name::text, ''), NULLIF(m.location_name, ''))
          ),
          ''
        ),
        tid
      ) AS display_name
    FROM unnest(p_target_ids) AS tid
    LEFT JOIN public.match m ON m.id::text = tid
    LEFT JOIN public.sport s ON s.id = m.sport_id
    LEFT JOIN public.facility f ON f.id = m.facility_id;

  ELSIF p_invitation_type = 'tournament' THEN
    RETURN QUERY
    SELECT
      tid AS target_id,
      COALESCE(
        NULLIF(
          concat_ws(' · ',
            NULLIF(t.name::text, ''),
            to_char(t.start_date, 'YYYY-MM-DD')
          ),
          ''
        ),
        tid
      ) AS display_name
    FROM unnest(p_target_ids) AS tid
    LEFT JOIN public.tournaments t ON t.id::text = tid;

  ELSIF p_invitation_type IN ('group', 'community') THEN
    RETURN QUERY
    SELECT
      tid AS target_id,
      COALESCE(NULLIF(n.name::text, ''), tid) AS display_name
    FROM unnest(p_target_ids) AS tid
    LEFT JOIN public.network n ON n.invite_code = upper(tid);

  ELSIF p_invitation_type = 'referral' THEN
    RETURN QUERY
    SELECT
      tid AS target_id,
      COALESCE(
        NULLIF(concat_ws(' ', p.first_name, p.last_name), ''),
        tid
      ) AS display_name
    FROM unnest(p_target_ids) AS tid
    LEFT JOIN public.profile p ON p.referral_code = upper(tid);

  ELSE
    -- flyer / poster / social / unknown types: return raw target_id unchanged.
    RETURN QUERY
    SELECT tid AS target_id, tid AS display_name
    FROM unnest(p_target_ids) AS tid;
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_fill_analytics(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, sport_id uuid, sport_name text, matches_created bigint, matches_filled bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin_right('analytics.read');
  RETURN QUERY
  WITH participant_counts AS (
    SELECT
      mp.match_id,
      COUNT(*) FILTER (WHERE mp.status = 'joined') AS joined_count
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE m.created_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY mp.match_id
  ),
  match_fill AS (
    SELECT
      m.id            AS match_id,
      m.created_at::date AS match_date,
      m.sport_id,
      s.display_name::text AS sport_name,
      CASE
        WHEN COALESCE(pc.joined_count, 0) >= CASE m.format
          WHEN 'doubles' THEN 4
          ELSE 2
        END THEN 1
        ELSE 0
      END AS is_filled
    FROM match m
    INNER JOIN sport s ON s.id = m.sport_id
    LEFT JOIN participant_counts pc ON pc.match_id = m.id
    WHERE m.created_at::date BETWEEN p_start_date AND p_end_date
      AND m.cancelled_at IS NULL
  )
  SELECT
    mf.match_date        AS date,
    mf.sport_id,
    mf.sport_name,
    COUNT(*)             AS matches_created,
    SUM(mf.is_filled)   AS matches_filled
  FROM match_fill mf
  GROUP BY mf.match_date, mf.sport_id, mf.sport_name
  ORDER BY mf.match_date, mf.sport_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_quality_analytics(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, sport_id uuid, sport_name text, is_auto_generated boolean, matches_created bigint, matches_filled bigint, matches_all_checked_in bigint, matches_all_feedback bigint, matches_played bigint, matches_quality bigint, matches_cancelled bigint, matches_mutual_cancel bigint, matches_fell_through bigint, matches_pending bigint, played_no_show bigint, played_late bigint, played_low_rating bigint, played_reported bigint, played_incomplete bigint, rating_sum bigint, rating_count bigint, feedback_expected bigint, feedback_present bigint, feedback_checked_in bigint, feedback_rated bigint, feedback_done bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin_right('analytics.read');
  RETURN QUERY
  WITH joined AS (
    SELECT
      mp.match_id,
      COUNT(*)                                                       AS joined_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS TRUE)                   AS present_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS FALSE)                  AS noshow_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS NULL)                   AS unknown_count,
      COUNT(*) FILTER (WHERE mp.was_late IS TRUE)                    AS late_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS NOT NULL)               AS feedback_count,
      COUNT(*) FILTER (WHERE mp.checked_in_at IS NOT NULL)           AS checked_in_count,
      COUNT(*) FILTER (WHERE mp.feedback_completed IS TRUE)          AS feedback_done_count,
      COUNT(*) FILTER (WHERE mp.star_rating IS NOT NULL)             AS rating_count,
      COALESCE(SUM(mp.star_rating) FILTER (WHERE mp.star_rating IS NOT NULL), 0) AS rating_sum,
      AVG(mp.star_rating) FILTER (WHERE mp.star_rating IS NOT NULL)  AS avg_rating
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
      AND mp.status = 'joined'
    GROUP BY mp.match_id
  ),
  reports AS (
    SELECT mr.match_id, COUNT(*) AS report_count
    FROM match_report mr
    INNER JOIN match m ON m.id = mr.match_id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
    GROUP BY mr.match_id
  ),
  per_match AS (
    SELECT
      m.match_date                                  AS date,
      m.sport_id,
      s.display_name::text                          AS sport_name,
      COALESCE(m.is_auto_generated, false)          AS is_auto_generated,
      COALESCE(j.joined_count, 0)                   AS jc,
      COALESCE(j.present_count, 0)                  AS pc,
      COALESCE(j.noshow_count, 0)                   AS nsc,
      COALESCE(j.unknown_count, 0)                  AS unk,
      COALESCE(j.late_count, 0)                     AS lc,
      COALESCE(j.feedback_count, 0)                 AS fbc,
      COALESCE(j.checked_in_count, 0)               AS cic,
      COALESCE(j.feedback_done_count, 0)            AS fdc,
      COALESCE(j.rating_count, 0)                   AS rc,
      COALESCE(j.rating_sum, 0)                     AS rs,
      j.avg_rating,
      COALESCE(r.report_count, 0)                   AS rep,
      (m.cancelled_at IS NOT NULL)                  AS is_cancelled,
      (m.closed_at IS NOT NULL)                     AS is_closed,
      (m.mutually_cancelled IS TRUE)                AS is_mutual,
      COALESCE(j.joined_count, 0) >= CASE m.format WHEN 'doubles' THEN 4 ELSE 2 END AS is_filled
    FROM match m
    INNER JOIN sport s ON s.id = m.sport_id
    LEFT JOIN joined j  ON j.match_id = m.id
    LEFT JOIN reports r ON r.match_id = m.id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
  ),
  flagged AS (
    SELECT
      pm.*,
      -- Single, mutually-exclusive lifecycle outcome (precedence top-to-bottom),
      -- so the buckets partition `created` exactly. Played requires is_filled so it
      -- stays a subset of Filled; any other closed match falls to fell_through.
      CASE
        WHEN pm.is_mutual                                     THEN 'mutual'
        WHEN pm.is_cancelled                                  THEN 'cancelled'
        WHEN pm.is_closed AND pm.is_filled AND pm.pc >= 2     THEN 'played'
        WHEN pm.is_closed                                     THEN 'fell_through'
        ELSE 'pending'  -- not cancelled, not yet closed (closure window not elapsed)
      END                                                                       AS outcome,
      -- Strict quality gates (only meaningful when outcome = 'played').
      (pm.nsc = 0 AND pm.unk = 0)                                                AS gate_attendance,
      (pm.lc = 0)                                                                AS gate_punctual,
      (pm.rc > 0 AND pm.avg_rating >= 4)                                         AS gate_rated,
      (pm.rep = 0)                                                               AS gate_clean
    FROM per_match pm
  )
  SELECT
    f.date,
    f.sport_id,
    f.sport_name,
    f.is_auto_generated,
    COUNT(*)                                                              AS matches_created,
    COUNT(*) FILTER (WHERE f.is_filled)                                   AS matches_filled,
    -- Confirmation milestones over filled matches (is_filled implies jc >= 2).
    COUNT(*) FILTER (WHERE f.is_filled AND f.cic = f.jc)                  AS matches_all_checked_in,
    COUNT(*) FILTER (WHERE f.is_filled AND f.fdc = f.jc)                  AS matches_all_feedback,
    COUNT(*) FILTER (WHERE f.outcome = 'played')                          AS matches_played,
    COUNT(*) FILTER (
      WHERE f.outcome = 'played' AND f.gate_attendance AND f.gate_punctual
        AND f.gate_rated AND f.gate_clean
    )                                                                     AS matches_quality,
    COUNT(*) FILTER (WHERE f.outcome = 'cancelled')                       AS matches_cancelled,
    COUNT(*) FILTER (WHERE f.outcome = 'mutual')                          AS matches_mutual_cancel,
    COUNT(*) FILTER (WHERE f.outcome = 'fell_through')                    AS matches_fell_through,
    COUNT(*) FILTER (WHERE f.outcome = 'pending')                         AS matches_pending,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.nsc > 0)                     AS played_no_show,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.lc > 0)                      AS played_late,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.rc > 0 AND f.avg_rating < 4) AS played_low_rating,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.rep > 0)                     AS played_reported,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND (f.unk > 0 OR f.rc = 0))       AS played_incomplete,
    COALESCE(SUM(f.rs) FILTER (WHERE f.outcome = 'played'), 0)::bigint    AS rating_sum,
    COALESCE(SUM(f.rc) FILTER (WHERE f.outcome = 'played'), 0)::bigint    AS rating_count,
    COALESCE(SUM(f.jc)  FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_expected,
    COALESCE(SUM(f.fbc) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_present,
    COALESCE(SUM(f.cic) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_checked_in,
    COALESCE(SUM(f.rc)  FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_rated,
    COALESCE(SUM(f.fdc) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_done
  FROM flagged f
  GROUP BY f.date, f.sport_id, f.sport_name, f.is_auto_generated
  ORDER BY f.date, f.sport_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_auto_invite_funnel(p_start_date date, p_end_date date, p_settle_hours integer DEFAULT 48, p_is_auto boolean DEFAULT true, p_bucket text DEFAULT 'total'::text)
 RETURNS TABLE(bucket_start date, sport_id uuid, sport_name text, matches_created bigint, invites_sent bigint, invites_settled bigint, invites_in_flight bigint, responded bigint, accepted bigint, declined bigint, time_suggested bigint, no_response bigint, requests_total bigint, requests_approved bigint, requests_refused bigint, requests_pending bigint, decline_reasons jsonb, median_response_hours numeric, no_response_expired bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
  v_settle_before timestamptz := now() - make_interval(hours => GREATEST(p_settle_hours, 0));
  v_bucket text := lower(coalesce(p_bucket, 'total'));
BEGIN
  PERFORM private.assert_admin_right('analytics.read');
  RETURN QUERY
  WITH created AS (
    SELECT
      CASE v_bucket
        WHEN 'week' THEN date_trunc('week', m.created_at)::date
        WHEN 'day'  THEN m.created_at::date
      END AS bucket_start,
      m.sport_id,
      COUNT(*) AS n
    FROM match m
    WHERE (p_is_auto IS NULL OR m.is_auto_generated = p_is_auto)
      AND m.created_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY 1, m.sport_id
  ),
  invited AS (
    SELECT
      CASE v_bucket
        WHEN 'week' THEN date_trunc('week', mp.created_at)::date
        WHEN 'day'  THEN mp.created_at::date
      END AS bucket_start,
      m.sport_id,
      mp.status,
      mp.cancellation_reason,
      mp.created_at,
      mp.responded_at,
      mp.expired_at,
      (mp.created_at <= v_settle_before)                                                  AS is_settled,
      (mp.joined_at IS NOT NULL OR mp.status IN ('joined','left','kicked','waitlisted'))  AS is_accepted,
      (mp.status = 'declined')                                                            AS is_declined,
      EXISTS (
        SELECT 1 FROM match_time_suggestion ts
        WHERE ts.match_id = mp.match_id AND ts.suggester_id = mp.player_id
      )                                                                                   AS has_suggestion
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE (p_is_auto IS NULL OR m.is_auto_generated = p_is_auto)
      AND mp.is_host = false
      AND mp.requested_at IS NULL
      AND mp.status <> 'cancelled'
      AND mp.created_at::date BETWEEN p_start_date AND p_end_date
  ),
  invited_cat AS (
    SELECT
      i.*,
      (NOT i.is_accepted AND i.is_declined)                          AS cat_declined,
      (NOT i.is_accepted AND NOT i.is_declined AND i.has_suggestion) AS cat_suggested
    FROM invited i
  ),
  invited_agg AS (
    SELECT
      bucket_start,
      sport_id,
      COUNT(*)                                                              AS sent,
      COUNT(*) FILTER (WHERE is_settled)                                    AS settled,
      COUNT(*) FILTER (WHERE is_settled AND (is_accepted OR cat_declined OR cat_suggested)) AS responded,
      COUNT(*) FILTER (WHERE is_settled AND is_accepted)                    AS accepted,
      COUNT(*) FILTER (WHERE is_settled AND cat_declined)                   AS declined,
      COUNT(*) FILTER (WHERE is_settled AND cat_suggested)                  AS time_suggested,
      COUNT(*) FILTER (WHERE status = 'pending' AND expired_at IS NOT NULL) AS no_response_expired,
      percentile_cont(0.5) WITHIN GROUP (
        ORDER BY EXTRACT(epoch FROM (responded_at - created_at)) / 3600.0
      ) FILTER (WHERE responded_at IS NOT NULL)                             AS median_response_hours
    FROM invited_cat
    GROUP BY bucket_start, sport_id
  ),
  reasons AS (
    SELECT bucket_start,
           sport_id,
           COALESCE(cancellation_reason::text, 'unspecified') AS reason,
           COUNT(*) AS n
    FROM invited_cat
    WHERE cat_declined
    GROUP BY bucket_start, sport_id, COALESCE(cancellation_reason::text, 'unspecified')
  ),
  reasons_agg AS (
    SELECT bucket_start, sport_id, jsonb_object_agg(reason, n) AS decline_reasons
    FROM reasons
    GROUP BY bucket_start, sport_id
  ),
  requests AS (
    SELECT
      CASE v_bucket
        WHEN 'week' THEN date_trunc('week', mp.requested_at)::date
        WHEN 'day'  THEN mp.requested_at::date
      END AS bucket_start,
      m.sport_id,
      COUNT(*)                                          AS total,
      COUNT(*) FILTER (WHERE mp.joined_at IS NOT NULL)  AS approved,
      COUNT(*) FILTER (WHERE mp.status = 'refused')     AS refused,
      COUNT(*) FILTER (WHERE mp.status = 'requested')   AS pending
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE (p_is_auto IS NULL OR m.is_auto_generated = p_is_auto)
      AND mp.requested_at IS NOT NULL
      AND mp.requested_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY 1, m.sport_id
  ),
  buckets AS (
    SELECT bucket_start, sport_id FROM created
    UNION SELECT bucket_start, sport_id FROM invited_agg
    UNION SELECT bucket_start, sport_id FROM requests
  )
  SELECT
    b.bucket_start,
    b.sport_id,
    s.display_name::text                                  AS sport_name,
    COALESCE(c.n, 0)::bigint                              AS matches_created,
    COALESCE(ia.sent, 0)::bigint                          AS invites_sent,
    COALESCE(ia.settled, 0)::bigint                       AS invites_settled,
    COALESCE(ia.sent - ia.settled, 0)::bigint             AS invites_in_flight,
    COALESCE(ia.responded, 0)::bigint                     AS responded,
    COALESCE(ia.accepted, 0)::bigint                      AS accepted,
    COALESCE(ia.declined, 0)::bigint                      AS declined,
    COALESCE(ia.time_suggested, 0)::bigint                AS time_suggested,
    COALESCE(ia.settled - ia.responded, 0)::bigint        AS no_response,
    COALESCE(rq.total, 0)::bigint                         AS requests_total,
    COALESCE(rq.approved, 0)::bigint                      AS requests_approved,
    COALESCE(rq.refused, 0)::bigint                       AS requests_refused,
    COALESCE(rq.pending, 0)::bigint                       AS requests_pending,
    COALESCE(ra.decline_reasons, '{}'::jsonb)             AS decline_reasons,
    ROUND(ia.median_response_hours::numeric, 1)           AS median_response_hours,
    COALESCE(ia.no_response_expired, 0)::bigint           AS no_response_expired
  FROM buckets b
  INNER JOIN sport s ON s.id = b.sport_id
  LEFT JOIN created c
    ON c.sport_id = b.sport_id AND c.bucket_start IS NOT DISTINCT FROM b.bucket_start
  LEFT JOIN invited_agg ia
    ON ia.sport_id = b.sport_id AND ia.bucket_start IS NOT DISTINCT FROM b.bucket_start
  LEFT JOIN reasons_agg ra
    ON ra.sport_id = b.sport_id AND ra.bucket_start IS NOT DISTINCT FROM b.bucket_start
  LEFT JOIN requests rq
    ON rq.sport_id = b.sport_id AND rq.bucket_start IS NOT DISTINCT FROM b.bucket_start
  ORDER BY b.bucket_start NULLS FIRST, s.display_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_compat_supply_snapshot()
 RETURNS TABLE(goal_bucket text, players bigint, density_mean numeric, density_median numeric, density_p25 numeric, density_p75 numeric, pct_zero_density numeric, compatible_mean numeric, compatible_median numeric, played_mean numeric, pct_played_any numeric, played_compatible_mean numeric, pct_played_compatible numeric, realization_pct numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET work_mem TO '64MB'
AS $function$
  SELECT private.assert_admin_right('analytics.read');
  with prof as (
    select ps.player_id, ps.sport_id, rs.value as rating
    from player_sport ps
    join player_rating_score prs on prs.id = ps.active_rating_score_id
    join rating_score rs on rs.id = prs.rating_score_id
    where ps.is_active
      and NOT EXISTS (SELECT 1 FROM public.profile dp WHERE dp.id = ps.player_id AND dp.is_demo)
  ),
  avail as (
    select player_id, array_agg(distinct (
      (case day when 'monday' then 0 when 'tuesday' then 1 when 'wednesday' then 2
                when 'thursday' then 3 when 'friday' then 4 when 'saturday' then 5
                when 'sunday' then 6 end) * 24 + hour_of_day)) as slots
    from player_availability where is_active group by player_id
  ),
  prof2 as (select p.*, a.slots from prof p join avail a on a.player_id = p.player_id),
  fav as (select distinct player_id, sport_id, facility_id from player_favorite_facility),
  goals as (
    select distinct on (player_id) player_id, frequency_goal as goal
    from player_weekly_checkin where frequency_goal is not null
    order by player_id, week_start_date desc
  ),
  goal_of as (
    select p.player_id, coalesce(g.goal, 1) as goal
    from (select distinct player_id from prof2) p left join goals g on g.player_id = p.player_id
  ),
  compat as (
    select distinct a.player_id p, b.player_id q
    from prof2 a
    join prof2 b on a.sport_id = b.sport_id and a.player_id <> b.player_id and a.rating = b.rating
    join fav fa on fa.player_id = a.player_id and fa.sport_id = a.sport_id
    join fav fb on fb.player_id = b.player_id and fb.sport_id = a.sport_id and fb.facility_id = fa.facility_id
  ),
  played as (
    select distinct mp1.player_id p, mp2.player_id q
    from match_participant mp1
    join match_participant mp2 on mp2.match_id = mp1.match_id and mp2.player_id <> mp1.player_id and mp2.status = 'joined'
    join match m on m.id = mp1.match_id
    where mp1.status = 'joined' and m.cancelled_at is null and m.match_date < current_date
  ),
  ps as (select player_id, unnest(slots) slot from prof2),
  pair_slots as (
    select c.p, sp.slot
    from compat c
    join ps sp on sp.player_id = c.p
    join ps sq on sq.player_id = c.q and sq.slot = sp.slot
  ),
  slot_overlap as (select p, slot, count(*) cnt from pair_slots group by p, slot),
  ranked as (select p, cnt, row_number() over (partition by p order by cnt desc) rk from slot_overlap),
  topn as (
    select r.p, sum(r.cnt) filter (where r.rk <= g.goal) sum_topn
    from ranked r join goal_of g on g.player_id = r.p group by r.p
  ),
  per_player as (
    select
      coalesce(g.goal::text, 'none') as bucket,
      coalesce(t.sum_topn, 0)::numeric / go.goal as avg_topn,
      (select count(*) from compat c where c.p = e.player_id) as compatible,
      (select count(*) from played pl where pl.p = e.player_id) as played_total,
      (select count(*) from compat c where c.p = e.player_id
         and exists (select 1 from played pl where pl.p = e.player_id and pl.q = c.q)) as played_compat
    from (select distinct player_id from prof2) e
    join goal_of go on go.player_id = e.player_id
    left join goals g on g.player_id = e.player_id
    left join topn t on t.p = e.player_id
  )
  select
    coalesce(bucket, 'all') as goal_bucket,
    count(*)::bigint as players,
    round(avg(avg_topn), 2) as density_mean,
    round(percentile_cont(0.5) within group (order by avg_topn)::numeric, 2) as density_median,
    round(percentile_cont(0.25) within group (order by avg_topn)::numeric, 2) as density_p25,
    round(percentile_cont(0.75) within group (order by avg_topn)::numeric, 2) as density_p75,
    round(100.0 * avg((avg_topn = 0)::int), 1) as pct_zero_density,
    round(avg(compatible), 1) as compatible_mean,
    round(percentile_cont(0.5) within group (order by compatible)::numeric, 1) as compatible_median,
    round(avg(played_total), 2) as played_mean,
    round(100.0 * avg((played_total > 0)::int), 1) as pct_played_any,
    round(avg(played_compat), 2) as played_compatible_mean,
    round(100.0 * avg((played_compat > 0)::int), 1) as pct_played_compatible,
    round(100.0 * sum(played_compat)::numeric / nullif(sum(compatible), 0), 2) as realization_pct
  from per_player
  group by grouping sets ((bucket), ())
  order by goal_bucket;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_demographics()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT private.assert_admin_right('analytics.read');
WITH
-- Primary sport + active rating per player (one row per player).
primary_sport AS (
  SELECT DISTINCT ON (ps.player_id)
    ps.player_id,
    s.name AS sport_name,
    rs.value AS rating_value,
    rs.label AS rating_label,
    rs.skill_level::text AS skill_level
  FROM player_sport ps
  JOIN sport s ON s.id = ps.sport_id
  LEFT JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
  LEFT JOIN rating_score rs ON rs.id = prs.rating_score_id
  WHERE ps.is_primary
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
  ORDER BY ps.player_id, ps.updated_at DESC
),
-- Distinct past games actually played (joined participant, match date in the past).
games AS (
  SELECT mp.player_id, count(DISTINCT mp.match_id) AS games
  FROM match_participant mp
  JOIN match m ON m.id = mp.match_id
  WHERE mp.status = 'joined' AND m.match_date < current_date
  GROUP BY mp.player_id
)
SELECT jsonb_build_object(
  'generated_at', now(),
  'totals', (
    SELECT jsonb_build_object(
      'profiles', (SELECT count(*) FROM profile WHERE NOT is_demo),
      'players', (SELECT count(*) FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'onboarded', (SELECT count(*) FROM profile WHERE onboarding_completed AND NOT is_demo),
      'active_today', (SELECT count(*) FROM player WHERE last_seen_at >= current_date AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'active_week', (SELECT count(*) FROM player WHERE last_seen_at >= current_date - interval '7 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'active_month', (SELECT count(*) FROM player WHERE last_seen_at >= current_date - interval '30 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'new_week', (SELECT count(*) FROM profile WHERE created_at >= now() - interval '7 days' AND NOT is_demo),
      'new_month', (SELECT count(*) FROM profile WHERE created_at >= now() - interval '30 days' AND NOT is_demo)
    )
  ),
  'signups_by_week', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('week', week, 'count', n) ORDER BY week), '[]'::jsonb)
    FROM (
      SELECT to_char(date_trunc('week', created_at), 'YYYY-MM-DD') AS week, count(*) AS n
      FROM profile
      WHERE created_at >= date_trunc('week', now()) - interval '15 weeks'
        AND NOT is_demo
      GROUP BY 1
    ) w
  ),
  'age_bands', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY sort), '[]'::jsonb)
    FROM (
      SELECT bucket, min(sort) AS sort, count(*) AS n FROM (
        SELECT
          CASE
            WHEN pr.birth_date IS NULL THEN 'Unknown'
            WHEN date_part('year', age(pr.birth_date)) < 25 THEN '18-24'
            WHEN date_part('year', age(pr.birth_date)) < 35 THEN '25-34'
            WHEN date_part('year', age(pr.birth_date)) < 45 THEN '35-44'
            WHEN date_part('year', age(pr.birth_date)) < 55 THEN '45-54'
            WHEN date_part('year', age(pr.birth_date)) < 65 THEN '55-64'
            ELSE '65+'
          END AS bucket,
          CASE
            WHEN pr.birth_date IS NULL THEN 99
            WHEN date_part('year', age(pr.birth_date)) < 25 THEN 1
            WHEN date_part('year', age(pr.birth_date)) < 35 THEN 2
            WHEN date_part('year', age(pr.birth_date)) < 45 THEN 3
            WHEN date_part('year', age(pr.birth_date)) < 55 THEN 4
            WHEN date_part('year', age(pr.birth_date)) < 65 THEN 5
            ELSE 6
          END AS sort
        FROM player p JOIN profile pr ON pr.id = p.id
        WHERE NOT pr.is_demo
      ) a GROUP BY bucket
    ) x
  ),
  'gender', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(gender::text, 'unknown') AS bucket, count(*) AS n FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo) GROUP BY 1) g
  ),
  'locale', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (
      SELECT COALESCE(pr.preferred_locale::text, 'unknown') AS bucket, count(*) AS n
      FROM player p JOIN profile pr ON pr.id = p.id WHERE NOT pr.is_demo GROUP BY 1
    ) l
  ),
  'geography', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('zone', zone, 'count', n) ORDER BY sort), '[]'::jsonb)
    FROM (
      SELECT zone, min(sort) AS sort, count(*) AS n FROM (
        SELECT
          CASE
            WHEN postal_code IS NULL THEN 'Unknown'
            WHEN upper(left(postal_code, 1)) = 'H' THEN 'Montréal Island'
            WHEN upper(left(postal_code, 1)) = 'J' THEN 'Greater Montréal (off-island)'
            ELSE 'Other'
          END AS zone,
          CASE
            WHEN postal_code IS NULL THEN 99
            WHEN upper(left(postal_code, 1)) = 'H' THEN 1
            WHEN upper(left(postal_code, 1)) = 'J' THEN 2
            ELSE 3
          END AS sort
        FROM player
        WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)
      ) z GROUP BY zone
    ) g
  ),
  'top_cities', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('city', city, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (
      SELECT initcap(trim(city)) AS city, count(*) AS n
      FROM player
      WHERE city IS NOT NULL AND trim(city) <> ''
        AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)
      GROUP BY initcap(trim(city))
      ORDER BY n DESC
      LIMIT 8
    ) c
  ),
  'sports', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sport', sport_name, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT sport_name, count(*) AS n FROM primary_sport GROUP BY sport_name) s
  ),
  'skill_levels', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sport', sport_name, 'skill', skill, 'count', n) ORDER BY sport_name, sort), '[]'::jsonb)
    FROM (
      SELECT sport_name, skill, min(sort) AS sort, count(*) AS n FROM (
        SELECT sport_name,
          COALESCE(skill_level, 'unrated') AS skill,
          CASE skill_level WHEN 'beginner' THEN 1 WHEN 'intermediate' THEN 2 WHEN 'advanced' THEN 3 ELSE 9 END AS sort
        FROM primary_sport
      ) sk GROUP BY sport_name, skill
    ) x
  ),
  'rating_histogram', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sport', sport_name, 'label', rating_label, 'value', rating_value, 'count', n) ORDER BY sport_name, rating_value), '[]'::jsonb)
    FROM (
      SELECT sport_name, rating_label, rating_value, count(*) AS n
      FROM primary_sport
      WHERE rating_value IS NOT NULL
      GROUP BY sport_name, rating_label, rating_value
    ) r
  ),
  'match_type', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(preferred_match_type::text, 'unset') AS bucket, count(*) AS n FROM player_sport WHERE is_primary AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_sport.player_id AND d.is_demo) GROUP BY 1) m
  ),
  'match_duration', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY bucket), '[]'::jsonb)
    FROM (SELECT COALESCE(preferred_match_duration::text, 'unset') AS bucket, count(*) AS n FROM player_sport WHERE is_primary AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_sport.player_id AND d.is_demo) GROUP BY 1) d
  ),
  'playing_hand', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(playing_hand::text, 'unknown') AS bucket, count(*) AS n FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo) GROUP BY 1) h
  ),
  'games_played', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY sort), '[]'::jsonb)
    FROM (
      SELECT bucket, min(sort) AS sort, count(*) AS n FROM (
        SELECT
          CASE
            WHEN COALESCE(g.games, 0) = 0 THEN '0'
            WHEN g.games <= 2 THEN '1-2'
            WHEN g.games <= 5 THEN '3-5'
            WHEN g.games <= 10 THEN '6-10'
            ELSE '11+'
          END AS bucket,
          CASE
            WHEN COALESCE(g.games, 0) = 0 THEN 0
            WHEN g.games <= 2 THEN 1
            WHEN g.games <= 5 THEN 2
            WHEN g.games <= 10 THEN 3
            ELSE 4
          END AS sort
        FROM player p LEFT JOIN games g ON g.player_id = p.id
        WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
      ) gp GROUP BY bucket
    ) x
  ),
  'engagement', (
    SELECT jsonb_build_object(
      'ever_checked_in', (SELECT count(DISTINCT player_id) FROM player_weekly_checkin WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_weekly_checkin.player_id AND d.is_demo)),
      'active_streaks', (SELECT count(DISTINCT player_id) FROM player_streak WHERE current_streak > 0 AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_streak.player_id AND d.is_demo)),
      'avg_active_streak', (SELECT COALESCE(round(avg(current_streak), 1), 0) FROM player_streak WHERE current_streak > 0 AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_streak.player_id AND d.is_demo)),
      'max_streak', (SELECT COALESCE(max(longest_streak), 0) FROM player_streak WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_streak.player_id AND d.is_demo)),
      'have_fav_facility', (SELECT count(DISTINCT player_id) FROM player_favorite_facility WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_favorite_facility.player_id AND d.is_demo)),
      'have_availability', (SELECT count(DISTINCT player_id) FROM player_availability WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_availability.player_id AND d.is_demo)),
      'auto_invite_on', (SELECT count(*) FROM player_check_in_preferences WHERE auto_invite_players AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_check_in_preferences.player_id AND d.is_demo))
    )
  ),
  'acquisition', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('channel', channel, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(acquisition_channel, 'unknown') AS channel, count(*) AS n FROM profile WHERE NOT is_demo GROUP BY 1) a
  ),
  'referred', (
    SELECT jsonb_build_object(
      'referred', (SELECT count(*) FROM profile WHERE referred_by IS NOT NULL AND NOT is_demo),
      'not_referred', (SELECT count(*) FROM profile WHERE referred_by IS NULL AND NOT is_demo)
    )
  )
);
$function$;


-- app_statistics.read -------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_realtime_user_count()
 RETURNS TABLE(total_users bigint, active_today bigint, active_week bigint, active_month bigint, new_today bigint, new_week bigint)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
  PERFORM private.assert_admin_right('app_statistics.read');
  RETURN QUERY
  SELECT
    (SELECT COUNT(*) FROM profile WHERE NOT is_demo)::bigint as total_users,
    (SELECT COUNT(DISTINCT id) FROM player WHERE last_seen_at >= CURRENT_DATE AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo))::bigint as active_today,
    (SELECT COUNT(DISTINCT id) FROM player WHERE last_seen_at >= CURRENT_DATE - INTERVAL '7 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo))::bigint as active_week,
    (SELECT COUNT(DISTINCT id) FROM player WHERE last_seen_at >= CURRENT_DATE - INTERVAL '30 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo))::bigint as active_month,
    (SELECT COUNT(*) FROM profile WHERE created_at >= CURRENT_DATE AND NOT is_demo)::bigint as new_today,
    (SELECT COUNT(*) FROM profile WHERE created_at >= CURRENT_DATE - INTERVAL '7 days' AND NOT is_demo)::bigint as new_week;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_statistics(p_sport_id uuid DEFAULT NULL::uuid, p_days integer DEFAULT 30)
 RETURNS TABLE(total_matches bigint, scheduled_matches bigint, completed_matches bigint, cancelled_matches bigint, avg_participants numeric)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
  PERFORM private.assert_admin_right('app_statistics.read');
  RETURN QUERY
  SELECT
    COUNT(*)::bigint as total_matches,
    -- Scheduled: not closed and not cancelled
    COUNT(*) FILTER (WHERE m.closed_at IS NULL AND m.cancelled_at IS NULL)::bigint as scheduled_matches,
    -- Completed: has closed_at and not cancelled
    COUNT(*) FILTER (WHERE m.closed_at IS NOT NULL AND m.cancelled_at IS NULL)::bigint as completed_matches,
    -- Cancelled: has cancelled_at
    COUNT(*) FILTER (WHERE m.cancelled_at IS NOT NULL)::bigint as cancelled_matches,
    COALESCE(AVG(
      (SELECT COUNT(*) FROM match_participant mp WHERE mp.match_id = m.id)
    ), 0)::numeric as avg_participants
  FROM match m
  WHERE 
    (p_sport_id IS NULL OR m.sport_id = p_sport_id)
    AND m.created_at >= CURRENT_DATE - p_days;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_metric_trend(p_metric_type text, p_metric_name text, p_days integer DEFAULT 7, p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(snapshot_date date, metric_value numeric)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
  PERFORM private.assert_admin_right('app_statistics.read');
  RETURN QUERY
  SELECT 
    s.snapshot_date,
    s.metric_value
  FROM analytics_snapshot s
  WHERE s.metric_type = p_metric_type
    AND s.metric_name = p_metric_name
    AND (p_sport_id IS NULL AND s.sport_id IS NULL OR s.sport_id = p_sport_id)
    AND s.snapshot_date >= CURRENT_DATE - p_days
  ORDER BY s.snapshot_date ASC;
END;
$function$;

-- alerts: only those addressed to the role ----------------------------------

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
    AND a.is_dismissed = false
    AND EXISTS (SELECT 1 FROM public.admin adm WHERE adm.id = p_admin_id AND adm.role::text = ANY (a.target_roles));

  RETURN FOUND;
END;
$function$
;

-- App statistics are read by signed-in admins only; the three functions keep
-- the caller's rights, so their grants are closed here.
REVOKE EXECUTE ON FUNCTION public.get_realtime_user_count() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_match_statistics(uuid, integer) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.get_metric_trend(text, text, integer, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_realtime_user_count() TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_match_statistics(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_metric_trend(text, text, integer, uuid) TO authenticated;
