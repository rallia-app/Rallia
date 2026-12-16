-- =============================================================================
-- Game chats: players who join later don't see what was said before they joined.
-- =============================================================================
-- A game chat is created when the first player joins the host. Anyone joining
-- after that used to read the whole history, including talk with players who
-- had since left. Founding members (in the chat when it was created) still see
-- everything; later joiners see messages from their joined_at on. Leaving a game
-- deletes the participant row, so a rejoin starts a new window.
--
-- Covered paths: the message SELECT policy (direct reads, search, realtime
-- refetches), the inbox preview in both list RPCs, and unread counts (late
-- joiners start with last_read_at = joined_at; the backfill does the same for
-- current members). Other conversation types are unchanged.
--
-- sync_match_chat_participant copied from the live definition (latest file:
-- 20260608120000). List RPC bodies copied from 20260829170000.
-- =============================================================================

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
    )
  );

CREATE OR REPLACE FUNCTION public.sync_match_chat_participant()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_conversation_id uuid;
  v_match_host uuid;
  v_should_add boolean := false;
  v_should_remove boolean := false;
  v_match_id uuid;
  v_player_id uuid;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_match_id := OLD.match_id;
    v_player_id := OLD.player_id;
    v_should_remove := (OLD.status = 'joined');
  ELSIF TG_OP = 'INSERT' THEN
    v_match_id := NEW.match_id;
    v_player_id := NEW.player_id;
    v_should_add := (NEW.status = 'joined');
  ELSE  -- UPDATE
    v_match_id := NEW.match_id;
    v_player_id := NEW.player_id;
    v_should_add := (NEW.status = 'joined' AND OLD.status IS DISTINCT FROM 'joined');
    v_should_remove := (OLD.status = 'joined' AND NEW.status IS DISTINCT FROM 'joined');
  END IF;

  IF NOT v_should_add AND NOT v_should_remove THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  -- The host owns the chat; needed by both the create-guard and the
  -- never-remove-the-host rule below.
  SELECT created_by INTO v_match_host FROM public.match WHERE id = v_match_id;

  SELECT id INTO v_conversation_id
  FROM public.conversation
  WHERE match_id = v_match_id;

  -- Create the chat the first time a participant OTHER than the creator joins.
  -- A host-only match (the creator's own 'joined' row at match creation) has no
  -- one to talk to, so no chat is created here — this is what keeps empty match
  -- chats from being generated. On the remove path a missing conversation just
  -- means there's nothing to do.
  IF v_conversation_id IS NULL
     AND v_should_add
     AND v_match_host IS NOT NULL
     AND v_player_id IS DISTINCT FROM v_match_host THEN
    INSERT INTO public.conversation (conversation_type, match_id, created_by)
    VALUES ('match'::public.conversation_type, v_match_id, v_match_host)
    ON CONFLICT (match_id) WHERE match_id IS NOT NULL DO NOTHING
    RETURNING id INTO v_conversation_id;
    IF v_conversation_id IS NULL THEN
      SELECT id INTO v_conversation_id FROM public.conversation WHERE match_id = v_match_id;
    END IF;
    -- Seed the host so they're in the thread alongside the first joiner.
    INSERT INTO public.conversation_participant (conversation_id, player_id)
    VALUES (v_conversation_id, v_match_host)
    ON CONFLICT DO NOTHING;
  END IF;

  IF v_conversation_id IS NULL THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  IF v_should_add THEN
    -- Late joiners start caught up: earlier messages are hidden from them
    INSERT INTO public.conversation_participant (conversation_id, player_id, last_read_at)
    VALUES (v_conversation_id, v_player_id, now())
    ON CONFLICT DO NOTHING;
  END IF;

  IF v_should_remove THEN
    -- Don't remove the host even if their match_participant row went away.
    IF v_match_host IS DISTINCT FROM v_player_id THEN
      DELETE FROM public.conversation_participant
      WHERE conversation_id = v_conversation_id
        AND player_id = v_player_id;
    END IF;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$function$;

UPDATE public.conversation_participant cp
SET last_read_at = cp.joined_at
FROM public.conversation c
WHERE c.id = cp.conversation_id
  AND c.conversation_type = 'match'
  AND cp.joined_at > c.created_at
  AND (cp.last_read_at IS NULL OR cp.last_read_at < cp.joined_at);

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
