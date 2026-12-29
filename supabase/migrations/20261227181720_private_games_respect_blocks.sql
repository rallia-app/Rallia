-- A private game stays out of sight of anyone its host blocked, or who blocked them,
-- in the communities and groups they share.
CREATE OR REPLACE FUNCTION private.is_blocked_with(p_player_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM public.player_block b
     WHERE (b.player_id = p_player_id AND b.blocked_player_id = (SELECT auth.uid()))
        OR (b.player_id = (SELECT auth.uid()) AND b.blocked_player_id = p_player_id)
  );
$function$;
REVOKE ALL ON FUNCTION private.is_blocked_with(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_blocked_with(uuid) TO authenticated, service_role;

-- Anyone can write a card, so its game number may be anything.
CREATE OR REPLACE FUNCTION private.hides_game_card(p_viewer uuid, p_message_type text, p_metadata jsonb)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT p_message_type = 'match_share' AND EXISTS (
    SELECT 1
      FROM public.match m
      JOIN public.player_block b
        ON (b.player_id = m.created_by AND b.blocked_player_id = p_viewer)
        OR (b.player_id = p_viewer AND b.blocked_player_id = m.created_by)
     WHERE m.id = CASE WHEN pg_catalog.pg_input_is_valid(p_metadata ->> 'match_id', 'uuid') THEN (p_metadata ->> 'match_id')::uuid END
       AND m.visibility = 'private'
  );
$function$;
REVOKE ALL ON FUNCTION private.hides_game_card(uuid, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.hides_game_card(uuid, text, jsonb) TO anon, authenticated, service_role;

ALTER POLICY match_select_private_in_shared_community ON public.match
  USING (visibility = 'private'::match_visibility_enum AND visible_in_communities = true
         AND shares_active_network_of_type(created_by, (SELECT auth.uid()), 'community'::text)
         AND NOT private.is_blocked_with(created_by));
ALTER POLICY match_select_private_in_shared_group ON public.match
  USING (visibility = 'private'::match_visibility_enum AND visible_in_groups = true
         AND shares_active_network_of_type(created_by, (SELECT auth.uid()), 'player_group'::text)
         AND NOT private.is_blocked_with(created_by));

CREATE OR REPLACE FUNCTION public.is_network_shared_match(p_match_id uuid, p_viewer uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT EXISTS (
        SELECT 1
        FROM public.match m
        WHERE m.id = p_match_id
          AND m.visibility = 'private'
          AND NOT EXISTS (SELECT 1 FROM public.player_block b
                           WHERE (b.player_id = m.created_by AND b.blocked_player_id = p_viewer)
                              OR (b.player_id = p_viewer AND b.blocked_player_id = m.created_by))
          AND (
                (m.visible_in_communities
                 AND public.shares_active_network_of_type(m.created_by, p_viewer, 'community'))
             OR (m.visible_in_groups
                 AND public.shares_active_network_of_type(m.created_by, p_viewer, 'player_group'))
              )
    );
$function$;

ALTER POLICY message_select_policy ON public.message
  USING (EXISTS (
           SELECT 1 FROM conversation_participant cp JOIN conversation c ON c.id = cp.conversation_id
            WHERE cp.conversation_id = message.conversation_id
              AND cp.player_id = (SELECT auth.uid())
              AND (c.conversation_type <> 'match'::conversation_type OR cp.joined_at IS NULL
                   OR cp.joined_at <= c.created_at OR message.created_at >= cp.joined_at)
              AND announcement_reaches(cp.player_id, message.conversation_id, message.metadata))
         AND (message_type IS DISTINCT FROM 'match_share'
              OR NOT private.hides_game_card((SELECT auth.uid()), message_type, metadata)));

-- A live update reaches the whole chat at once. When someone there may not see
-- the card, the others get it with their next refresh.
CREATE OR REPLACE FUNCTION public.broadcast_message_changes()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if TG_OP <> 'DELETE' and NEW.message_type = 'match_share' and exists (
       select 1 from public.conversation_participant cp
        where cp.conversation_id = NEW.conversation_id
          and private.hides_game_card(cp.player_id, NEW.message_type, NEW.metadata)
     ) then
    return null;
  end if;
  perform realtime.broadcast_changes(
    'chat:' || coalesce(NEW.conversation_id, OLD.conversation_id)::text, -- topic
    TG_OP,            -- event: client listens on 'INSERT' | 'UPDATE' | 'DELETE'
    TG_OP,            -- operation
    TG_TABLE_NAME,
    TG_TABLE_SCHEMA,
    NEW,
    OLD
  );
  return null;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_player_conversations_optimized(p_player_id uuid, p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, conversation_type text, title text, picture_url text, match_id uuid, created_at timestamp with time zone, updated_at timestamp with time zone, last_message_id uuid, last_message_content text, last_message_at timestamp with time zone, last_message_sender_id uuid, last_message_sender_first_name text, last_message_type text, last_message_meta jsonb, is_pinned boolean, is_muted boolean, is_archived boolean, last_read_at timestamp with time zone, participant_count bigint, unread_count bigint, other_participant_id uuid, other_participant_first_name text, other_participant_last_name text, other_participant_picture_url text, other_participant_last_seen_at timestamp with time zone, network_id uuid, network_type text, network_cover_image_url text, match_format text, match_date date, match_start_time time without time zone, match_sport_name text, tournament_id uuid, tournament_name text, tournament_status text, tournament_sport_name text, tournament_pool_number smallint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hidden uuid[] := private.hidden_sender_ids(p_player_id);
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

  visible_messages AS (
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
      AND NOT private.hides_game_card(p_player_id, m.message_type, m.metadata)
      AND (
        m.sender_id <> ALL (v_hidden)
        OR cv.conversation_type = 'direct'
        OR private.is_planning_card(m.message_type, m.conversation_id)
      )
    ORDER BY m.conversation_id, m.created_at DESC
  ),

  -- Chats where only blocked people wrote stay listed, without their words.
  hidden_messages AS (
    SELECT DISTINCT ON (m.conversation_id)
      m.conversation_id,
      m.id AS message_id,
      ''::text AS content,
      m.created_at AS message_at,
      m.sender_id,
      NULL::text AS sender_first_name,
      'user'::text AS message_type,
      jsonb_build_object('hidden', true) AS meta
    FROM message m
    JOIN player_conversations pcv ON pcv.conversation_id = m.conversation_id
    JOIN conversation cv ON cv.id = m.conversation_id
    WHERE (m.sender_id = ANY (v_hidden) OR private.hides_game_card(p_player_id, m.message_type, m.metadata))
      AND m.deleted_at IS NULL
      AND (
        cv.conversation_type <> 'match'
        OR pcv.joined_at IS NULL
        OR pcv.joined_at <= cv.created_at
        OR m.created_at >= pcv.joined_at
      )
      AND NOT EXISTS (
        SELECT 1 FROM visible_messages vm WHERE vm.conversation_id = m.conversation_id
      )
    ORDER BY m.conversation_id, m.created_at DESC
  ),

  last_messages AS (
    SELECT * FROM visible_messages
    UNION ALL
    SELECT * FROM hidden_messages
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
      AND NOT private.hides_game_card(p_player_id, m.message_type, m.metadata)
      AND (
        m.sender_id <> ALL (v_hidden)
        OR private.is_planning_card(m.message_type, m.conversation_id)
      )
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
$function$;

CREATE OR REPLACE FUNCTION public.get_player_conversations_filtered(p_player_id uuid, p_filter text DEFAULT 'all'::text, p_search text DEFAULT ''::text, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, conversation_type text, title text, picture_url text, match_id uuid, created_at timestamp with time zone, updated_at timestamp with time zone, last_message_id uuid, last_message_content text, last_message_at timestamp with time zone, last_message_sender_id uuid, last_message_sender_first_name text, last_message_type text, last_message_meta jsonb, is_pinned boolean, is_muted boolean, is_archived boolean, last_read_at timestamp with time zone, participant_count bigint, unread_count bigint, other_participant_id uuid, other_participant_first_name text, other_participant_last_name text, other_participant_picture_url text, other_participant_last_seen_at timestamp with time zone, network_id uuid, network_type text, network_cover_image_url text, match_format text, match_date date, match_start_time time without time zone, match_sport_name text, tournament_id uuid, tournament_name text, tournament_status text, tournament_sport_name text, tournament_pool_number smallint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hidden uuid[] := private.hidden_sender_ids(p_player_id);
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

  visible_messages AS (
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
      AND NOT private.hides_game_card(p_player_id, m.message_type, m.metadata)
      AND (
        m.sender_id <> ALL (v_hidden)
        OR cv.conversation_type = 'direct'
        OR private.is_planning_card(m.message_type, m.conversation_id)
      )
    ORDER BY m.conversation_id, m.created_at DESC
  ),

  -- Chats where only blocked people wrote stay listed, without their words.
  hidden_messages AS (
    SELECT DISTINCT ON (m.conversation_id)
      m.conversation_id,
      m.id AS message_id,
      ''::text AS content,
      m.created_at AS message_at,
      m.sender_id,
      NULL::text AS sender_first_name,
      'user'::text AS message_type,
      jsonb_build_object('hidden', true) AS meta
    FROM message m
    JOIN player_conversations pcv ON pcv.conversation_id = m.conversation_id
    JOIN conversation cv ON cv.id = m.conversation_id
    WHERE (m.sender_id = ANY (v_hidden) OR private.hides_game_card(p_player_id, m.message_type, m.metadata))
      AND m.deleted_at IS NULL
      AND (
        cv.conversation_type <> 'match'
        OR pcv.joined_at IS NULL
        OR pcv.joined_at <= cv.created_at
        OR m.created_at >= pcv.joined_at
      )
      AND NOT EXISTS (
        SELECT 1 FROM visible_messages vm WHERE vm.conversation_id = m.conversation_id
      )
    ORDER BY m.conversation_id, m.created_at DESC
  ),

  last_messages AS (
    SELECT * FROM visible_messages
    UNION ALL
    SELECT * FROM hidden_messages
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
      AND NOT private.hides_game_card(p_player_id, m.message_type, m.metadata)
      AND (
        m.sender_id <> ALL (v_hidden)
        OR private.is_planning_card(m.message_type, m.conversation_id)
      )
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
$function$;

CREATE OR REPLACE FUNCTION public.get_total_unread_count(p_player_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COUNT(m.id)::int
  FROM conversation_participant cp
  JOIN message m
    ON m.conversation_id = cp.conversation_id
   AND m.sender_id != p_player_id
   AND m.deleted_at IS NULL
   AND (cp.last_read_at IS NULL OR m.created_at > cp.last_read_at)
   AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
   AND NOT private.hides_game_card(p_player_id, m.message_type, m.metadata)
   AND (
     m.sender_id <> ALL ((SELECT private.hidden_sender_ids(p_player_id))::uuid[])
     OR private.is_planning_card(m.message_type, m.conversation_id)
   )
  WHERE cp.player_id = p_player_id
    AND p_player_id = auth.uid()
    AND COALESCE(cp.is_archived, false) = false;
$function$;

CREATE OR REPLACE FUNCTION public.get_unread_conversations_count(p_player_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  result int;
  v_hidden uuid[] := private.hidden_sender_ids(p_player_id);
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
    AND NOT private.hides_game_card(p_player_id, m.message_type, m.metadata)
    AND (
      m.sender_id <> ALL (v_hidden)
      OR private.is_planning_card(m.message_type, m.conversation_id)
    )
  WHERE cp.player_id = p_player_id
    AND COALESCE(cp.is_archived, false) = false;

  RETURN COALESCE(result, 0);
END;
$function$;

-- Nobody is brought into a community or a group by someone on the other side of a
-- block. Asking to join by oneself stays possible.
CREATE OR REPLACE FUNCTION public.guard_network_member_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_founder uuid;
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.added_by := v_uid;
    IF private.is_blocked_with(NEW.player_id) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'This player cannot be added';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.network_id IS DISTINCT FROM OLD.network_id OR NEW.player_id IS DISTINCT FROM OLD.player_id THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  IF NEW.added_by IS DISTINCT FROM OLD.added_by THEN
    NEW.added_by := v_uid;
  END IF;

  IF NEW.player_id <> v_uid AND NEW.status IN ('active', 'pending')
     AND (NEW.status, NEW.request_type) IS DISTINCT FROM (OLD.status, OLD.request_type)
     AND NOT COALESCE(OLD.status = 'pending' AND OLD.request_type = 'join_request', false)
     AND private.is_blocked_with(NEW.player_id) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'This player cannot be added';
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role
     AND NOT public.is_network_moderator(OLD.network_id, v_uid)
     AND NOT public.is_network_creator(OLD.network_id, v_uid) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  -- Same rules as the app: a community keeps its founder, and only the founder
  -- takes the moderator role away.
  IF OLD.status = 'active' AND OLD.player_id <> v_uid AND private.is_community(OLD.network_id) THEN
    SELECT created_by INTO v_founder FROM public.network WHERE id = OLD.network_id;
    IF (OLD.player_id = v_founder AND (NEW.status <> 'active' OR NEW.role <> 'moderator'))
       OR (v_uid IS DISTINCT FROM v_founder AND NEW.status = 'active' AND OLD.role = 'moderator' AND NEW.role <> 'moderator') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.refer_player_to_community(p_community_id uuid, p_referred_player_id uuid, p_referrer_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_referrer_id UUID;
  v_is_referrer_member BOOLEAN;
  v_existing_member UUID;
  v_member_id UUID;
  -- Rating check variables
  v_min_rating_score_id UUID;
  v_require_certified BOOLEAN;
  v_min_rating_value DOUBLE PRECISION;
  v_min_rating_system_id UUID;
  v_min_rating_label TEXT;
  v_player_rating_value DOUBLE PRECISION;
  v_player_badge_status TEXT;
BEGIN
  PERFORM private.assert_self(p_referrer_id);
  -- Use provided referrer_id or get from auth
  v_referrer_id := COALESCE(p_referrer_id, auth.uid());

  IF v_referrer_id IS NULL THEN
    RAISE EXCEPTION 'Referrer ID is required';
  END IF;

  -- Verify the referrer is an active member
  SELECT EXISTS(
    SELECT 1 FROM public.network_member
    WHERE network_id = p_community_id
      AND player_id = v_referrer_id
      AND status = 'active'
  ) INTO v_is_referrer_member;

  IF NOT v_is_referrer_member THEN
    RAISE EXCEPTION 'Only active members can refer other players';
  END IF;

  IF p_referred_player_id = ANY (private.blocked_player_ids(v_referrer_id)) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'This player cannot be added';
  END IF;

  -- Rating requirement check for the referred player
  SELECT n.min_rating_score_id, n.require_certified_rating
  INTO v_min_rating_score_id, v_require_certified
  FROM public.network n
  WHERE n.id = p_community_id;

  IF v_min_rating_score_id IS NOT NULL THEN
    -- Get the minimum rating value and its rating system
    SELECT rs.value, rs.rating_system_id, rs.label
    INTO v_min_rating_value, v_min_rating_system_id, v_min_rating_label
    FROM public.rating_score rs
    WHERE rs.id = v_min_rating_score_id;

    -- Look up the referred player's rating in the same rating system
    SELECT rs.value, prs.badge_status::TEXT
    INTO v_player_rating_value, v_player_badge_status
    FROM public.player_rating_score prs
    JOIN public.rating_score rs ON rs.id = prs.rating_score_id
    WHERE prs.player_id = p_referred_player_id
      AND rs.rating_system_id = v_min_rating_system_id;

    -- Check: player has no rating in this system
    IF v_player_rating_value IS NULL THEN
      RAISE EXCEPTION 'RATING_REQUIRED: The referred player needs a rating to join this community (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: player rating is below minimum
    IF v_player_rating_value < v_min_rating_value THEN
      RAISE EXCEPTION 'RATING_TOO_LOW: The referred player''s rating does not meet the minimum requirement (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: certified required but player is not certified
    IF v_require_certified AND v_player_badge_status != 'certified' THEN
      RAISE EXCEPTION 'CERTIFIED_REQUIRED: This community requires a certified rating';
    END IF;
  END IF;

  -- Check if player is already a member or has pending request
  SELECT id INTO v_existing_member
  FROM public.network_member
  WHERE network_id = p_community_id AND player_id = p_referred_player_id;

  IF v_existing_member IS NOT NULL THEN
    RAISE EXCEPTION 'Player is already a member or has a pending request';
  END IF;

  -- Create pending membership referral
  INSERT INTO public.network_member (
    network_id,
    player_id,
    status,
    role,
    request_type,
    added_by
  )
  VALUES (
    p_community_id,
    p_referred_player_id,
    'pending',
    'member',
    'member_referral',
    v_referrer_id
  )
  RETURNING id INTO v_member_id;

  -- Log activity
  INSERT INTO public.network_activity (
    network_id,
    activity_type,
    actor_id,
    target_id,
    metadata
  ) VALUES (
    p_community_id,
    'member_joined',
    v_referrer_id,
    p_referred_player_id,
    jsonb_build_object('status', 'pending', 'request_type', 'member_referral')
  );

  RETURN v_member_id;
END;
$function$;
