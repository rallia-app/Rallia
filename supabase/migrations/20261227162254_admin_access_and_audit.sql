-- Staff access to players' data, and the record of what staff do.

-- ---------------------------------------------------------------------------
-- Rights: the map and the player export are for super admins, support no
-- longer opens communities (the website already refused it).
-- ---------------------------------------------------------------------------
DELETE FROM private.admin_right;
INSERT INTO private.admin_right (name, roles) VALUES
  ('people.read',          '{super_admin,moderator,support}'),
  ('people.manage',        '{super_admin,moderator}'),
  ('people.export',        '{super_admin}'),
  ('levels.manage',        '{super_admin,moderator}'),
  ('reports.manage',       '{super_admin,moderator}'),
  ('communities.read',     '{super_admin,moderator}'),
  ('communities.manage',   '{super_admin,moderator}'),
  ('feedback.manage',      '{super_admin,moderator}'),
  ('activity_log.read',    '{super_admin,moderator}'),
  ('alerts.read',          '{super_admin,moderator,support}'),
  ('map.read',             '{super_admin}'),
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

-- Suspensions ask the same list instead of naming roles.
CREATE OR REPLACE FUNCTION private.assert_moderator()
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
BEGIN
  PERFORM private.assert_admin_right('people.manage');
END;
$$;

-- ---------------------------------------------------------------------------
-- One log function. The version with a name and a severity wrote text into enum
-- columns, so every call to it failed.
-- ---------------------------------------------------------------------------
DROP FUNCTION public.log_admin_action(uuid, public.admin_action_type_enum, public.admin_entity_type_enum, uuid, jsonb, jsonb, jsonb);
DROP FUNCTION public.log_admin_action(uuid, text, text, uuid, text, jsonb, jsonb, jsonb, text);

CREATE FUNCTION public.log_admin_action(
  p_admin_id uuid,
  p_action_type public.admin_action_type_enum,
  p_entity_type public.admin_entity_type_enum,
  p_entity_id uuid DEFAULT NULL,
  p_entity_name text DEFAULT NULL,
  p_old_data jsonb DEFAULT NULL,
  p_new_data jsonb DEFAULT NULL,
  p_metadata jsonb DEFAULT '{}'::jsonb,
  p_severity text DEFAULT 'info'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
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
$$;
REVOKE ALL ON FUNCTION public.log_admin_action(uuid, public.admin_action_type_enum, public.admin_entity_type_enum, uuid, text, jsonb, jsonb, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_admin_action(uuid, public.admin_action_type_enum, public.admin_entity_type_enum, uuid, text, jsonb, jsonb, jsonb, text) TO authenticated, service_role;

-- Clients add lines (the installed app does) and read them, nothing else.
REVOKE ALL ON public.admin_audit_log FROM anon;
REVOKE UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.admin_audit_log FROM authenticated;

-- ---------------------------------------------------------------------------
-- What staff change on another player by a direct request
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.log_admin_player_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_old jsonb := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;
  v_new jsonb := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
  v_row jsonb := COALESCE(v_new, v_old);
  v_player uuid;
  v_action text := CASE TG_OP WHEN 'INSERT' THEN 'create' WHEN 'DELETE' THEN 'delete' ELSE 'update' END;
BEGIN
  IF NOT public.is_admin(auth.uid()) THEN
    RETURN NULL;
  END IF;

  IF TG_TABLE_NAME = 'rating_proof' THEN
    SELECT s.player_id INTO v_player FROM public.player_rating_score s
     WHERE s.id = (v_row->>'player_rating_score_id')::uuid;
  ELSE
    v_player := (v_row->>'player_id')::uuid;
  END IF;
  IF v_player = auth.uid() THEN
    RETURN NULL;
  END IF;

  IF TG_TABLE_NAME = 'player_ban' AND TG_OP = 'INSERT' THEN
    v_action := 'ban';
  ELSIF TG_TABLE_NAME = 'player_ban' AND TG_OP = 'UPDATE'
        AND (v_old->>'is_active')::boolean AND NOT (v_new->>'is_active')::boolean THEN
    v_action := 'unban';
  END IF;

  IF TG_OP = 'UPDATE' THEN
    SELECT jsonb_object_agg(o.key, o.value), jsonb_object_agg(o.key, v_new->o.key)
      INTO v_old, v_new
      FROM jsonb_each(v_old) o
     WHERE o.key <> 'updated_at' AND v_new->o.key IS DISTINCT FROM o.value;
    IF v_old IS NULL THEN
      RETURN NULL;
    END IF;
  END IF;

  PERFORM public.log_admin_action(
    p_admin_id => auth.uid(),
    p_action_type => v_action::public.admin_action_type_enum,
    p_entity_type => 'player'::public.admin_entity_type_enum,
    p_entity_id => v_player,
    p_old_data => v_old,
    p_new_data => v_new,
    p_metadata => jsonb_build_object('table', TG_TABLE_NAME, 'row_id', v_row->>'id'));
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.log_admin_player_write() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER log_admin_write AFTER INSERT OR UPDATE OR DELETE ON public.player_ban
  FOR EACH ROW WHEN (private.is_client_write()) EXECUTE FUNCTION private.log_admin_player_write();
CREATE TRIGGER log_admin_write AFTER INSERT OR UPDATE OR DELETE ON public.player_rating_score
  FOR EACH ROW WHEN (private.is_client_write()) EXECUTE FUNCTION private.log_admin_player_write();
CREATE TRIGGER log_admin_write AFTER INSERT OR UPDATE OR DELETE ON public.rating_proof
  FOR EACH ROW WHEN (private.is_client_write()) EXECUTE FUNCTION private.log_admin_player_write();

-- Same body as 20261226030452, plus the line in the log.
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

    PERFORM public.log_admin_action(
      p_admin_id => v_caller,
      p_action_type => 'update'::public.admin_action_type_enum,
      p_entity_type => 'player'::public.admin_entity_type_enum,
      p_entity_id => p_player_id,
      p_metadata => jsonb_build_object('table', 'player_rating_history', 'sport_id', p_sport_id,
                                       'levels_cleared', v_count, 'reason', p_reason));
    RETURN v_count;
END;
$function$;

-- ---------------------------------------------------------------------------
-- Reading players: a page at a time for staff, a recorded export for super admins
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.admin_players(
  p_player_id uuid DEFAULT NULL,
  p_search text DEFAULT NULL,
  p_joined_from timestamptz DEFAULT NULL,
  p_joined_to timestamptz DEFAULT NULL,
  p_sort text DEFAULT 'created_at',
  p_ascending boolean DEFAULT false,
  p_limit integer DEFAULT 20,
  p_offset integer DEFAULT 0
)
RETURNS TABLE (
  id uuid, email text, first_name text, last_name text, display_name text, profile_picture_url text,
  phone text, birth_date date, created_at timestamptz, updated_at timestamptz, last_active_at timestamptz,
  onboarding_completed boolean, gender text, city text, country text, playing_hand text, total_count bigint
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_search text := lower(NULLIF(btrim(p_search), ''));
BEGIN
  PERFORM private.assert_admin_right('people.read');
  RETURN QUERY
  SELECT p.id, p.email::text, p.first_name::text, p.last_name::text, p.display_name::text, p.profile_picture_url::text,
         p.phone::text, p.birth_date, p.created_at, p.updated_at, p.last_active_at,
         p.onboarding_completed, pl.gender::text, pl.city::text, pl.country::text, pl.playing_hand::text,
         count(*) OVER ()
    FROM public.profile p
    LEFT JOIN public.player pl ON pl.id = p.id
   WHERE (p_player_id IS NOT NULL OR NOT p.is_demo)
     AND (p_player_id IS NULL OR p.id = p_player_id)
     AND (v_search IS NULL OR strpos(lower(concat_ws(E'\n', p.first_name, p.last_name, p.display_name, p.email)), v_search) > 0)
     AND (p_joined_from IS NULL OR p.created_at >= p_joined_from)
     AND (p_joined_to IS NULL OR p.created_at <= p_joined_to)
   ORDER BY
     CASE WHEN p_sort = 'display_name' AND p_ascending THEN p.display_name END ASC NULLS LAST,
     CASE WHEN p_sort = 'display_name' AND NOT p_ascending THEN p.display_name END DESC NULLS LAST,
     CASE WHEN p_sort = 'last_sign_in_at' AND p_ascending THEN p.last_active_at END ASC NULLS LAST,
     CASE WHEN p_sort = 'last_sign_in_at' AND NOT p_ascending THEN p.last_active_at END DESC NULLS LAST,
     CASE WHEN p_ascending THEN p.created_at END ASC,
     CASE WHEN NOT p_ascending THEN p.created_at END DESC,
     p.id
   LIMIT LEAST(GREATEST(p_limit, 1), 50) OFFSET GREATEST(p_offset, 0);
END;
$$;
REVOKE ALL ON FUNCTION public.admin_players(uuid, text, timestamptz, timestamptz, text, boolean, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_players(uuid, text, timestamptz, timestamptz, text, boolean, integer, integer) TO authenticated;

-- The rows and the line in the log come from one transaction: no line, no rows.
CREATE FUNCTION public.admin_export_players(p_player_ids uuid[], p_format text)
RETURNS TABLE (id uuid, email text, first_name text, last_name text, created_at timestamptz, last_active_at timestamptz, status text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_ids uuid[];
BEGIN
  PERFORM private.assert_admin_right('people.export');
  SELECT array_agg(p.id) INTO v_ids FROM public.profile p WHERE p.id = ANY (p_player_ids);
  IF v_ids IS NULL OR cardinality(v_ids) > 1000 THEN
    RAISE EXCEPTION 'An export holds between 1 and 1000 players' USING ERRCODE = '22023';
  END IF;

  PERFORM public.log_admin_action(
    p_admin_id => auth.uid(),
    p_action_type => 'export'::public.admin_action_type_enum,
    p_entity_type => 'player'::public.admin_entity_type_enum,
    p_metadata => jsonb_build_object('format', p_format, 'count', cardinality(v_ids), 'player_ids', to_jsonb(v_ids)),
    p_severity => 'warning');

  RETURN QUERY
  SELECT p.id, p.email::text, p.first_name::text, p.last_name::text, p.created_at, p.last_active_at,
         CASE WHEN EXISTS (SELECT 1 FROM public.player_ban b WHERE b.player_id = p.id AND b.is_active) THEN 'banned'
              WHEN p.last_active_at > now() - interval '30 days' THEN 'active'
              ELSE 'inactive' END
    FROM public.profile p
   WHERE p.id = ANY (v_ids)
   ORDER BY p.created_at DESC;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_export_players(uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_export_players(uuid[], text) TO authenticated;

-- Every profile in one request is an export. Kept for super admins until no
-- installed app calls it any more; nothing in this repository does.
CREATE OR REPLACE FUNCTION public.admin_profiles()
 RETURNS SETOF public.profile
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM private.assert_admin_right('people.export');
  RETURN QUERY SELECT p.* FROM public.profile p;
END;
$function$;
