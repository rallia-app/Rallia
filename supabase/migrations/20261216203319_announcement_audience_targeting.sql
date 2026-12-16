-- =============================================================================
-- Announcements can target a language and a sport.
-- =============================================================================
-- Every player is a member of the one global announcement channel, so every
-- announcement reached everyone. post_global_announcement now takes an optional
-- language ('en' / 'fr', read from profile.preferred_locale, NULL counts as
-- English) and an optional sport (an active player_sport row). The audience is
-- stored on the message as metadata.audience; messages without it still reach
-- everyone, so past announcements are unchanged.
--
-- announcement_reaches() is the single rule, applied to: the message SELECT
-- policy, the inbox preview and unread counts in both list RPCs, both unread
-- counters, and push notifications. The push filter is a BEFORE INSERT gate on
-- notification (same pattern as momentum_notification_gate) instead of an edit
-- to process_announcement_fanout, which feat/profile-is-demo also redefines.
-- The fanout drains the oldest pending job under an advisory lock, so the gate
-- reads that job's message.
--
-- Bodies copied from: 20261216202339 (message_select_policy, list RPCs),
-- 20260821173000 (get_total_unread_count), 20260821180000
-- (get_unread_conversations_count), 20260724220000 (post_global_announcement).
-- =============================================================================

CREATE OR REPLACE FUNCTION public.announcement_reaches(
  p_player_id uuid,
  p_conversation_id uuid,
  p_metadata jsonb
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p_conversation_id IS DISTINCT FROM 'a11a0002-0000-4000-8000-000000000001'::uuid
    OR p_metadata->'audience' IS NULL
    OR (
      (
        p_metadata->'audience'->>'language' IS NULL
        OR left(COALESCE((SELECT pr.preferred_locale::text FROM profile pr WHERE pr.id = p_player_id), 'en'), 2)
           = p_metadata->'audience'->>'language'
      )
      AND (
        p_metadata->'audience'->>'sport_id' IS NULL
        OR EXISTS (
          SELECT 1 FROM player_sport ps
          WHERE ps.player_id = p_player_id
            AND ps.sport_id = (p_metadata->'audience'->>'sport_id')::uuid
            AND COALESCE(ps.is_active, true)
        )
      )
    );
$$;

REVOKE ALL ON FUNCTION public.announcement_reaches(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.announcement_reaches(uuid, uuid, jsonb) TO authenticated, service_role;

DROP POLICY IF EXISTS message_select_policy ON public.message;
CREATE POLICY message_select_policy ON public.message
  FOR SELECT
  USING (
    EXISTS (
      SELECT 1
      FROM public.conversation_participant cp
      JOIN public.conversation c ON c.id = cp.conversation_id
      WHERE cp.conversation_id = message.conversation_id
        AND cp.player_id = (SELECT auth.uid())
        AND (
          c.conversation_type <> 'match'
          OR cp.joined_at IS NULL
          OR cp.joined_at <= c.created_at
          OR message.created_at >= cp.joined_at
        )
        AND public.announcement_reaches(cp.player_id, message.conversation_id, message.metadata)
    )
  );

DROP FUNCTION IF EXISTS public.post_global_announcement(text);

CREATE FUNCTION public.post_global_announcement(
  p_content text,
  p_language text DEFAULT NULL,
  p_sport_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  c_system_sender constant uuid := 'a11a0000-0000-4000-8000-000000000001';
  c_global_channel constant uuid := 'a11a0002-0000-4000-8000-000000000001';
  v_message_id uuid;
  v_metadata jsonb;
BEGIN
  IF NOT public.is_admin() THEN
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

  IF NOT EXISTS (
    SELECT 1 FROM public.conversation
    WHERE id = c_global_channel AND conversation_type = 'announcement'
  ) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CHANNEL_NOT_FOUND';
  END IF;

  v_metadata := jsonb_build_object('posted_by', auth.uid());
  IF p_language IS NOT NULL OR p_sport_id IS NOT NULL THEN
    v_metadata := v_metadata || jsonb_build_object(
      'audience', jsonb_strip_nulls(jsonb_build_object('language', p_language, 'sport_id', p_sport_id))
    );
  END IF;

  INSERT INTO public.message (conversation_id, sender_id, content, message_type, metadata)
  VALUES (c_global_channel, c_system_sender, btrim(p_content), 'announcement', v_metadata)
  RETURNING id INTO v_message_id;

  RETURN v_message_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.post_global_announcement(text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_global_announcement(text, text, uuid) TO authenticated;

COMMENT ON FUNCTION public.post_global_announcement(text, text, uuid) IS
  'Admin-only. Posts an announcement to the global Rallia channel, optionally limited to a language (en/fr) and a sport.';

CREATE OR REPLACE FUNCTION public.count_announcement_audience(
  p_language text DEFAULT NULL,
  p_sport_id uuid DEFAULT NULL
)
RETURNS int
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_metadata jsonb;
  v_count int;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  v_metadata := CASE
    WHEN p_language IS NULL AND p_sport_id IS NULL THEN '{}'::jsonb
    ELSE jsonb_build_object('audience',
      jsonb_strip_nulls(jsonb_build_object('language', p_language, 'sport_id', p_sport_id)))
  END;

  SELECT count(*)::int INTO v_count
  FROM conversation_participant cp
  WHERE cp.conversation_id = 'a11a0002-0000-4000-8000-000000000001'::uuid
    AND cp.player_id <> 'a11a0000-0000-4000-8000-000000000001'::uuid
    AND public.announcement_reaches(cp.player_id, cp.conversation_id, v_metadata);

  RETURN v_count;
END;
$function$;

REVOKE ALL ON FUNCTION public.count_announcement_audience(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.count_announcement_audience(text, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.tg_announcement_audience_gate()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_metadata jsonb;
BEGIN
  -- The fanout drains the oldest pending job; that job's message is the one being sent
  SELECT m.metadata INTO v_metadata
  FROM announcement_fanout_job j
  JOIN message m ON m.id = j.message_id
  WHERE j.status = 'pending'
    AND j.conversation_id = NEW.target_id
  ORDER BY j.created_at
  LIMIT 1;

  IF v_metadata IS NOT NULL
     AND NOT public.announcement_reaches(NEW.user_id, NEW.target_id, v_metadata) THEN
    RETURN NULL;
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS announcement_audience_gate ON public.notification;
CREATE TRIGGER announcement_audience_gate
  BEFORE INSERT ON public.notification
  FOR EACH ROW
  WHEN (NEW.type = 'new_message'::notification_type_enum
        AND NEW.target_id = 'a11a0002-0000-4000-8000-000000000001'::uuid)
  EXECUTE FUNCTION public.tg_announcement_audience_gate();

CREATE OR REPLACE FUNCTION public.get_total_unread_count(p_player_id uuid)
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COUNT(m.id)::int
  FROM conversation_participant cp
  JOIN message m
    ON m.conversation_id = cp.conversation_id
   AND m.sender_id != p_player_id
   AND m.deleted_at IS NULL
   AND (cp.last_read_at IS NULL OR m.created_at > cp.last_read_at)
   AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
  WHERE cp.player_id = p_player_id
    AND p_player_id = auth.uid()
    AND COALESCE(cp.is_archived, false) = false;
$$;;

CREATE OR REPLACE FUNCTION get_unread_conversations_count(p_player_id uuid)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  result int;
BEGIN
  IF p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  SELECT COUNT(DISTINCT m.conversation_id)::int INTO result
  FROM conversation_participant cp
  JOIN message m ON m.conversation_id = cp.conversation_id
    AND m.sender_id != p_player_id
    AND m.deleted_at IS NULL
    AND (cp.last_read_at IS NULL OR m.created_at > cp.last_read_at)
    AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
  WHERE cp.player_id = p_player_id
    AND COALESCE(cp.is_archived, false) = false;

  RETURN COALESCE(result, 0);
END;
$$;

CREATE OR REPLACE FUNCTION get_player_conversations_optimized(
  p_player_id uuid,
  p_sport_id uuid DEFAULT NULL
)
RETURNS TABLE (
  id uuid,
  conversation_type text,
  title text,
  picture_url text,
  match_id uuid,
  created_at timestamptz,
  updated_at timestamptz,
  last_message_id uuid,
  last_message_content text,
  last_message_at timestamptz,
  last_message_sender_id uuid,
  last_message_sender_first_name text,
  last_message_type text,
  last_message_meta jsonb,
  is_pinned boolean,
  is_muted boolean,
  is_archived boolean,
  last_read_at timestamptz,
  participant_count bigint,
  unread_count bigint,
  other_participant_id uuid,
  other_participant_first_name text,
  other_participant_last_name text,
  other_participant_picture_url text,
  other_participant_last_seen_at timestamptz,
  network_id uuid,
  network_type text,
  network_cover_image_url text,
  match_format text,
  match_date date,
  match_start_time time,
  match_sport_name text,
  tournament_id uuid,
  tournament_name text,
  tournament_status text,
  tournament_sport_name text,
  tournament_pool_number smallint
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  WITH
  player_conversations AS (
    SELECT
      cp.conversation_id,
      cp.is_pinned,
      cp.is_muted,
      cp.is_archived,
      cp.last_read_at,
      cp.joined_at
    FROM conversation_participant cp
    WHERE cp.player_id = p_player_id
  ),

  last_messages AS (
    SELECT DISTINCT ON (m.conversation_id)
      m.conversation_id,
      m.id AS message_id,
      m.content,
      m.created_at AS message_at,
      m.sender_id,
      p.first_name AS sender_first_name,
      m.message_type,
      jsonb_strip_nulls(jsonb_build_object(
        'kind',        m.metadata->'kind',
        'no_overlap',  m.metadata->'no_overlap',
        'system_note', m.metadata->'system_note',
        'actor_name',  m.metadata->'actor_name'
      )) AS meta
    FROM message m
    JOIN player pl ON pl.id = m.sender_id
    JOIN profile p ON p.id = pl.id
    JOIN player_conversations pcv ON pcv.conversation_id = m.conversation_id
    JOIN conversation cv ON cv.id = m.conversation_id
    WHERE m.deleted_at IS NULL
      AND (
        cv.conversation_type <> 'match'
        OR pcv.joined_at IS NULL
        OR pcv.joined_at <= cv.created_at
        OR m.created_at >= pcv.joined_at
      )
      AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
    ORDER BY m.conversation_id, m.created_at DESC
  ),

  participant_counts AS (
    SELECT
      cp.conversation_id,
      COUNT(*) AS participant_count
    FROM conversation_participant cp
    WHERE cp.conversation_id IN (SELECT conversation_id FROM player_conversations)
    GROUP BY cp.conversation_id
  ),

  unread_counts AS (
    SELECT
      pc.conversation_id,
      COUNT(m.id) AS unread_count
    FROM player_conversations pc
    LEFT JOIN message m ON m.conversation_id = pc.conversation_id
      AND m.sender_id != p_player_id
      AND m.deleted_at IS NULL
      AND (pc.last_read_at IS NULL OR m.created_at > pc.last_read_at)
      AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
    GROUP BY pc.conversation_id
  ),

  other_participants AS (
    SELECT
      c.id AS conversation_id,
      pl.id AS other_player_id,
      pr.first_name,
      pr.last_name,
      pr.profile_picture_url,
      pl.last_seen_at
    FROM conversation c
    JOIN conversation_participant cp ON cp.conversation_id = c.id
    JOIN player pl ON pl.id = cp.player_id
    JOIN profile pr ON pr.id = pl.id
    WHERE c.conversation_type = 'direct'
      AND c.id IN (SELECT conversation_id FROM player_conversations)
      AND cp.player_id != p_player_id
  ),

  network_info AS (
    SELECT
      n.conversation_id,
      n.id AS network_id,
      nt.name AS network_type,
      n.cover_image_url,
      n.sport_id AS network_sport_id
    FROM network n
    JOIN network_type nt ON nt.id = n.network_type_id
    WHERE n.conversation_id IN (SELECT conversation_id FROM player_conversations)
  ),

  match_info AS (
    SELECT
      c.id AS conversation_id,
      m.format::text AS match_format,
      m.match_date,
      m.start_time AS match_start_time,
      s.name::text AS sport_name,
      m.sport_id AS match_sport_id
    FROM conversation c
    JOIN match m ON m.id = c.match_id
    JOIN sport s ON s.id = m.sport_id
    WHERE c.match_id IS NOT NULL
      AND c.id IN (SELECT conversation_id FROM player_conversations)
  ),

  tournament_info AS (
    SELECT
      c.id AS conversation_id,
      t.id AS t_id,
      t.name AS t_name,
      t.status::text AS t_status,
      s.name::text AS t_sport_name,
      t.sport_id AS t_sport_id
    FROM conversation c
    JOIN tournaments t ON t.id = c.tournament_id
    JOIN sport s ON s.id = t.sport_id
    WHERE c.tournament_id IS NOT NULL
      AND c.id IN (SELECT conversation_id FROM player_conversations)
  )

  SELECT
    c.id,
    c.conversation_type::text,
    c.title,
    c.picture_url,
    c.match_id,
    c.created_at,
    c.updated_at,
    lm.message_id AS last_message_id,
    lm.content AS last_message_content,
    lm.message_at AS last_message_at,
    lm.sender_id AS last_message_sender_id,
    lm.sender_first_name AS last_message_sender_first_name,
    lm.message_type AS last_message_type,
    lm.meta AS last_message_meta,
    COALESCE(pc.is_pinned, false) AS is_pinned,
    COALESCE(pc.is_muted, false) AS is_muted,
    COALESCE(pc.is_archived, false) AS is_archived,
    pc.last_read_at,
    COALESCE(pcount.participant_count, 0) AS participant_count,
    COALESCE(uc.unread_count, 0) AS unread_count,
    op.other_player_id AS other_participant_id,
    op.first_name AS other_participant_first_name,
    op.last_name AS other_participant_last_name,
    op.profile_picture_url AS other_participant_picture_url,
    op.last_seen_at AS other_participant_last_seen_at,
    ni.network_id,
    ni.network_type,
    COALESCE(ni.cover_image_url, c.picture_url) AS network_cover_image_url,
    mi.match_format,
    mi.match_date,
    mi.match_start_time,
    mi.sport_name AS match_sport_name,
    ti.t_id AS tournament_id,
    ti.t_name AS tournament_name,
    ti.t_status AS tournament_status,
    ti.t_sport_name AS tournament_sport_name,
    c.tournament_pool_number
  FROM conversation c
  JOIN player_conversations pc ON pc.conversation_id = c.id
  LEFT JOIN last_messages lm ON lm.conversation_id = c.id
  LEFT JOIN participant_counts pcount ON pcount.conversation_id = c.id
  LEFT JOIN unread_counts uc ON uc.conversation_id = c.id
  LEFT JOIN other_participants op ON op.conversation_id = c.id
  LEFT JOIN network_info ni ON ni.conversation_id = c.id
  LEFT JOIN match_info mi ON mi.conversation_id = c.id
  LEFT JOIN tournament_info ti ON ti.conversation_id = c.id
  WHERE (
      lm.message_id IS NOT NULL
      OR c.match_id IS NOT NULL
      OR c.tournament_id IS NOT NULL
      OR c.conversation_type = 'announcement'
    )
    AND (
      p_sport_id IS NULL
      OR mi.match_sport_id = p_sport_id
      OR ni.network_sport_id = p_sport_id
      OR ti.t_sport_id = p_sport_id
      OR c.sport_id = p_sport_id
      OR (
        mi.match_sport_id IS NULL
        AND ni.network_sport_id IS NULL
        AND ti.t_sport_id IS NULL
        AND c.sport_id IS NULL
      )
    )
  ORDER BY
    COALESCE(pc.is_pinned, false) DESC,
    lm.message_at DESC NULLS LAST;
END;
$$;

CREATE OR REPLACE FUNCTION get_player_conversations_filtered(
  p_player_id uuid,
  p_filter text DEFAULT 'all',
  p_search text DEFAULT '',
  p_limit int DEFAULT 20,
  p_offset int DEFAULT 0,
  p_sport_id uuid DEFAULT NULL
)
RETURNS TABLE (
  id uuid,
  conversation_type text,
  title text,
  picture_url text,
  match_id uuid,
  created_at timestamptz,
  updated_at timestamptz,
  last_message_id uuid,
  last_message_content text,
  last_message_at timestamptz,
  last_message_sender_id uuid,
  last_message_sender_first_name text,
  last_message_type text,
  last_message_meta jsonb,
  is_pinned boolean,
  is_muted boolean,
  is_archived boolean,
  last_read_at timestamptz,
  participant_count bigint,
  unread_count bigint,
  other_participant_id uuid,
  other_participant_first_name text,
  other_participant_last_name text,
  other_participant_picture_url text,
  other_participant_last_seen_at timestamptz,
  network_id uuid,
  network_type text,
  network_cover_image_url text,
  match_format text,
  match_date date,
  match_start_time time,
  match_sport_name text,
  tournament_id uuid,
  tournament_name text,
  tournament_status text,
  tournament_sport_name text,
  tournament_pool_number smallint
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  WITH
  player_conversations AS (
    SELECT
      cp.conversation_id,
      cp.is_pinned,
      cp.is_muted,
      cp.is_archived,
      cp.last_read_at,
      cp.joined_at
    FROM conversation_participant cp
    WHERE cp.player_id = p_player_id
  ),

  last_messages AS (
    SELECT DISTINCT ON (m.conversation_id)
      m.conversation_id,
      m.id AS message_id,
      m.content,
      m.created_at AS message_at,
      m.sender_id,
      p.first_name AS sender_first_name,
      m.message_type,
      jsonb_strip_nulls(jsonb_build_object(
        'kind',        m.metadata->'kind',
        'no_overlap',  m.metadata->'no_overlap',
        'system_note', m.metadata->'system_note',
        'actor_name',  m.metadata->'actor_name'
      )) AS meta
    FROM message m
    JOIN player pl ON pl.id = m.sender_id
    JOIN profile p ON p.id = pl.id
    JOIN player_conversations pcv ON pcv.conversation_id = m.conversation_id
    JOIN conversation cv ON cv.id = m.conversation_id
    WHERE m.deleted_at IS NULL
      AND (
        cv.conversation_type <> 'match'
        OR pcv.joined_at IS NULL
        OR pcv.joined_at <= cv.created_at
        OR m.created_at >= pcv.joined_at
      )
      AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
    ORDER BY m.conversation_id, m.created_at DESC
  ),

  participant_counts AS (
    SELECT
      cp.conversation_id,
      COUNT(*) AS participant_count
    FROM conversation_participant cp
    WHERE cp.conversation_id IN (SELECT conversation_id FROM player_conversations)
    GROUP BY cp.conversation_id
  ),

  unread_counts AS (
    SELECT
      pc.conversation_id,
      COUNT(m.id) AS unread_count
    FROM player_conversations pc
    LEFT JOIN message m ON m.conversation_id = pc.conversation_id
      AND m.sender_id != p_player_id
      AND m.deleted_at IS NULL
      AND (pc.last_read_at IS NULL OR m.created_at > pc.last_read_at)
      AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
    GROUP BY pc.conversation_id
  ),

  other_participants AS (
    SELECT
      c.id AS conversation_id,
      pl.id AS other_player_id,
      pr.first_name,
      pr.last_name,
      pr.profile_picture_url,
      pl.last_seen_at
    FROM conversation c
    JOIN conversation_participant cp ON cp.conversation_id = c.id
    JOIN player pl ON pl.id = cp.player_id
    JOIN profile pr ON pr.id = pl.id
    WHERE c.conversation_type = 'direct'
      AND c.id IN (SELECT conversation_id FROM player_conversations)
      AND cp.player_id != p_player_id
  ),

  network_info AS (
    SELECT
      n.conversation_id,
      n.id AS network_id,
      nt.name AS network_type,
      n.cover_image_url,
      n.sport_id AS network_sport_id
    FROM network n
    JOIN network_type nt ON nt.id = n.network_type_id
    WHERE n.conversation_id IN (SELECT conversation_id FROM player_conversations)
  ),

  match_info AS (
    SELECT
      c.id AS conversation_id,
      m.format::text AS match_format,
      m.match_date,
      m.start_time AS match_start_time,
      s.name::text AS sport_name,
      m.sport_id AS match_sport_id
    FROM conversation c
    JOIN match m ON m.id = c.match_id
    JOIN sport s ON s.id = m.sport_id
    WHERE c.match_id IS NOT NULL
      AND c.id IN (SELECT conversation_id FROM player_conversations)
  ),

  tournament_info AS (
    SELECT
      c.id AS conversation_id,
      t.id AS t_id,
      t.name AS t_name,
      t.status::text AS t_status,
      s.name::text AS t_sport_name,
      t.sport_id AS t_sport_id
    FROM conversation c
    JOIN tournaments t ON t.id = c.tournament_id
    JOIN sport s ON s.id = t.sport_id
    WHERE c.tournament_id IS NOT NULL
      AND c.id IN (SELECT conversation_id FROM player_conversations)
  ),

  full_results AS (
    SELECT
      c.id,
      c.conversation_type::text,
      c.title,
      c.picture_url,
      c.match_id,
      c.created_at,
      c.updated_at,
      lm.message_id AS last_message_id,
      lm.content AS last_message_content,
      lm.message_at AS last_message_at,
      lm.sender_id AS last_message_sender_id,
      lm.sender_first_name AS last_message_sender_first_name,
      lm.message_type AS last_message_type,
      lm.meta AS last_message_meta,
      COALESCE(pc.is_pinned, false) AS is_pinned,
      COALESCE(pc.is_muted, false) AS is_muted,
      COALESCE(pc.is_archived, false) AS is_archived,
      pc.last_read_at,
      COALESCE(pcount.participant_count, 0) AS participant_count,
      COALESCE(uc.unread_count, 0) AS unread_count,
      op.other_player_id AS other_participant_id,
      op.first_name AS other_participant_first_name,
      op.last_name AS other_participant_last_name,
      op.profile_picture_url AS other_participant_picture_url,
      op.last_seen_at AS other_participant_last_seen_at,
      ni.network_id,
      ni.network_type,
      COALESCE(ni.cover_image_url, c.picture_url) AS network_cover_image_url,
      mi.match_format,
      mi.match_date,
      mi.match_start_time,
      mi.sport_name AS match_sport_name,
      mi.match_sport_id,
      ni.network_sport_id,
      ti.t_id AS tournament_id,
      ti.t_name AS tournament_name,
      ti.t_status AS tournament_status,
      ti.t_sport_name AS tournament_sport_name,
      ti.t_sport_id AS tournament_sport_id,
      c.tournament_pool_number
    FROM conversation c
    JOIN player_conversations pc ON pc.conversation_id = c.id
    LEFT JOIN last_messages lm ON lm.conversation_id = c.id
    LEFT JOIN participant_counts pcount ON pcount.conversation_id = c.id
    LEFT JOIN unread_counts uc ON uc.conversation_id = c.id
    LEFT JOIN other_participants op ON op.conversation_id = c.id
    LEFT JOIN network_info ni ON ni.conversation_id = c.id
    LEFT JOIN match_info mi ON mi.conversation_id = c.id
    LEFT JOIN tournament_info ti ON ti.conversation_id = c.id
    WHERE (
        lm.message_id IS NOT NULL
        OR c.match_id IS NOT NULL
        OR c.tournament_id IS NOT NULL
        OR c.conversation_type = 'announcement'
      )
      AND COALESCE(pc.is_archived, false) = false
      AND (
        p_sport_id IS NULL
        OR mi.match_sport_id = p_sport_id
        OR ni.network_sport_id = p_sport_id
        OR ti.t_sport_id = p_sport_id
        OR c.sport_id = p_sport_id
        OR (
          mi.match_sport_id IS NULL
          AND ni.network_sport_id IS NULL
          AND ti.t_sport_id IS NULL
          AND c.sport_id IS NULL
        )
      )
  )

  SELECT
    fr.id,
    fr.conversation_type,
    fr.title,
    fr.picture_url,
    fr.match_id,
    fr.created_at,
    fr.updated_at,
    fr.last_message_id,
    fr.last_message_content,
    fr.last_message_at,
    fr.last_message_sender_id,
    fr.last_message_sender_first_name,
    fr.last_message_type,
    fr.last_message_meta,
    fr.is_pinned,
    fr.is_muted,
    fr.is_archived,
    fr.last_read_at,
    fr.participant_count,
    fr.unread_count,
    fr.other_participant_id,
    fr.other_participant_first_name,
    fr.other_participant_last_name,
    fr.other_participant_picture_url,
    fr.other_participant_last_seen_at,
    fr.network_id,
    fr.network_type,
    fr.network_cover_image_url,
    fr.match_format,
    fr.match_date,
    fr.match_start_time,
    fr.match_sport_name,
    fr.tournament_id,
    fr.tournament_name,
    fr.tournament_status,
    fr.tournament_sport_name,
    fr.tournament_pool_number
  FROM full_results fr
  WHERE
    CASE p_filter
      WHEN 'all' THEN true
      WHEN 'unread' THEN fr.unread_count > 0
      WHEN 'direct' THEN fr.conversation_type = 'direct'
                          AND fr.network_type IS NULL
                          AND fr.match_id IS NULL
      WHEN 'group_chat' THEN fr.network_type = 'friends'
      WHEN 'player_group' THEN fr.network_type = 'player_group'
      WHEN 'community' THEN fr.network_type = 'community'
      WHEN 'club' THEN fr.network_type = 'club'
      WHEN 'match' THEN fr.match_id IS NOT NULL
      WHEN 'tournament' THEN fr.conversation_type = 'tournament'
      WHEN 'announcement' THEN fr.conversation_type = 'announcement'
      ELSE true
    END
    AND (
      p_search = ''
      OR p_search IS NULL
      OR fr.title ILIKE '%' || p_search || '%'
      OR fr.other_participant_first_name ILIKE '%' || p_search || '%'
      OR fr.other_participant_last_name ILIKE '%' || p_search || '%'
      OR fr.match_sport_name ILIKE '%' || p_search || '%'
      OR fr.tournament_name ILIKE '%' || p_search || '%'
    )
  ORDER BY
    fr.is_pinned DESC,
    COALESCE(fr.last_message_at, fr.created_at) DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$$;

REVOKE ALL ON FUNCTION public.get_player_conversations_optimized(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_player_conversations_optimized(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.get_player_conversations_filtered(uuid, text, text, int, int, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_player_conversations_filtered(uuid, text, text, int, int, uuid) TO authenticated;
