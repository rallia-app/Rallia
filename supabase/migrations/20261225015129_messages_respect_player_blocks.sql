-- Blocking someone now also covers messages.
-- Direct chat: neither side can write to the other. Shared chats: the blocked
-- person stays, but the one who blocked gets no notice, unread count or preview.

CREATE OR REPLACE FUNCTION private.direct_chat_closed(p_conversation_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.conversation c
      JOIN public.conversation_participant cp ON cp.conversation_id = c.id
      JOIN public.player_block b
        ON (b.player_id = cp.player_id AND b.blocked_player_id = auth.uid())
        OR (b.player_id = auth.uid() AND b.blocked_player_id = cp.player_id)
     WHERE c.id = p_conversation_id
       AND c.conversation_type = 'direct'
  );
$$;

-- One way only: what this player hides. The Rallia account is never hidden.
CREATE OR REPLACE FUNCTION private.hidden_sender_ids(p_player_id uuid)
RETURNS uuid[]
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT COALESCE(array_agg(b.blocked_player_id), '{}'::uuid[])
    FROM public.player_block b
   WHERE b.player_id = p_player_id
     AND b.blocked_player_id <> 'a11a0000-0000-4000-8000-000000000001'::uuid;
$$;

-- A card of times in a drawn game's chat: the game must stay plannable.
CREATE OR REPLACE FUNCTION private.is_planning_card(p_message_type text, p_conversation_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT p_message_type = 'match_organizer' AND EXISTS (
    SELECT 1 FROM public.conversation c
     WHERE c.id = p_conversation_id
       AND (c.tournament_match_id IS NOT NULL OR c.session_match_id IS NOT NULL)
  );
$$;

REVOKE ALL ON FUNCTION private.direct_chat_closed(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.hidden_sender_ids(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION private.is_planning_card(text, uuid) FROM PUBLIC, anon, authenticated;
-- Policies run as the caller, so signed-in players need this one.
GRANT EXECUTE ON FUNCTION private.direct_chat_closed(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.hidden_sender_ids(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION private.is_planning_card(text, uuid) TO service_role;

-- 1. Blocking removes the favourite, wherever it is done from. Not the other
--    way round: a favourite vanishing would tell the blocked person.
CREATE OR REPLACE FUNCTION public.tg_block_removes_favorite()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  DELETE FROM public.player_favorite
   WHERE player_id = NEW.player_id AND favorite_player_id = NEW.blocked_player_id;
  RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.tg_block_removes_favorite() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS block_removes_favorite ON public.player_block;
CREATE TRIGGER block_removes_favorite
AFTER INSERT ON public.player_block
FOR EACH ROW EXECUTE FUNCTION public.tg_block_removes_favorite();

-- Favourites that survived a block made from the chat.
DELETE FROM public.player_favorite f
 USING public.player_block b
 WHERE b.player_id = f.player_id AND b.blocked_player_id = f.favorite_player_id;

-- 2. Every way to put something in a closed direct chat.
ALTER POLICY "message_insert_policy" ON public.message
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND conversation_id IN (
      SELECT cp.conversation_id FROM public.conversation_participant cp
       WHERE cp.player_id = (SELECT auth.uid())
    )
    AND NOT public.is_announcement_conversation(conversation_id)
    AND NOT public.lt_pool_room_composer_locked(conversation_id)
    AND NOT private.direct_chat_closed(conversation_id)
  );

-- Editing is writing. Deleting one's own message stays possible.
ALTER POLICY "message_update_policy" ON public.message
  WITH CHECK (
    sender_id = (SELECT auth.uid())
    AND (
      (deleted_at IS NOT NULL AND content = '')
      OR NOT private.direct_chat_closed(conversation_id)
    )
  );

ALTER POLICY "Users can add reactions to messages in their conversations" ON public.message_reaction
  WITH CHECK (
    player_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1
        FROM public.message m
        JOIN public.conversation_participant cp ON cp.conversation_id = m.conversation_id
       WHERE m.id = message_reaction.message_id
         AND cp.player_id = (SELECT auth.uid())
         AND NOT private.direct_chat_closed(m.conversation_id)
    )
  );

ALTER POLICY "add own votes in own conversations" ON public.match_time_vote
  WITH CHECK (
    player_id = (SELECT auth.uid())
    AND EXISTS (
      SELECT 1
        FROM public.message m
        JOIN public.conversation_participant cp ON cp.conversation_id = m.conversation_id
       WHERE m.id = match_time_vote.message_id
         AND cp.player_id = (SELECT auth.uid())
         AND NOT private.direct_chat_closed(m.conversation_id)
    )
  );

-- Turning a closed direct chat into a group would reopen it.
ALTER POLICY "Creator can update conversation" ON public.conversation
  USING (created_by = (SELECT auth.uid()) AND NOT private.direct_chat_closed(id));


-- 3. Notices: no push, no e-mail (the notification row drives both).
create or replace function notify_new_message()
returns trigger as $$
declare
  v_sender_name text;
  v_preview     text;
  v_is_announcement boolean;
  v_max_len     constant int := 178;
begin
  -- System cards that ride along with their own push.
  if NEW.metadata->>'silent' = 'true' then
    return NEW;
  end if;

  select c.conversation_type = 'announcement'
    into v_is_announcement
    from conversation c where c.id = NEW.conversation_id;

  -- Announcements fan out to every player; defer to the cron worker.
  if v_is_announcement then
    insert into announcement_fanout_job (message_id, conversation_id, sender_id)
    values (NEW.id, NEW.conversation_id, NEW.sender_id)
    on conflict (message_id) do nothing;
    return NEW;
  end if;

  select coalesce(p.first_name || ' ' || coalesce(p.last_name, ''), p.first_name, 'Someone')
    into v_sender_name
    from profile p where p.id = NEW.sender_id;

  v_preview := CASE
    WHEN char_length(NEW.content) > v_max_len
      THEN rtrim(left(NEW.content, v_max_len), E' \t\n\r') || '…'
    ELSE NEW.content
  END;

  insert into notification (user_id, type, target_id, title, body, payload, priority, read_at)
  select
    cp.player_id,
    'new_message'::notification_type_enum,
    NEW.conversation_id,
    CASE
      WHEN public.lt_user_is_fr(cp.player_id)
        THEN 'Message de ' || v_sender_name
      ELSE 'Message from ' || v_sender_name
    END,
    v_preview,
    jsonb_build_object(
      'conversationId', NEW.conversation_id,
      'senderName', v_sender_name,
      'messagePreview', v_preview,
      'messageType', NEW.message_type,
      'facilityName', NEW.metadata->>'facility_name',
      'courtLabel', NEW.metadata->>'court_label'
    ),
    'normal'::notification_priority_enum,
    now()
  from conversation_participant cp
  left join active_conversation ac on ac.player_id = cp.player_id
  where cp.conversation_id = NEW.conversation_id
    and cp.player_id != NEW.sender_id
    and cp.player_id is distinct from (NEW.metadata->>'suppress_notification_for')::uuid
    and cp.is_muted = false
    and (
      NEW.sender_id <> all ((select private.hidden_sender_ids(cp.player_id))::uuid[])
      or private.is_planning_card(NEW.message_type, NEW.conversation_id)
    )
    and (
      ac.player_id is null
      or ac.conversation_id is distinct from NEW.conversation_id
      or ac.active_at <= now() - interval '60 seconds'
    );

  return NEW;
end;
$$ language plpgsql security definer;

-- 4. Unread counts.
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
   AND (
     m.sender_id <> ALL ((SELECT private.hidden_sender_ids(p_player_id))::uuid[])
     OR private.is_planning_card(m.message_type, m.conversation_id)
   )
  WHERE cp.player_id = p_player_id
    AND p_player_id = auth.uid()
    AND COALESCE(cp.is_archived, false) = false;
$$;

CREATE OR REPLACE FUNCTION get_unread_conversations_count(p_player_id uuid)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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
    AND (
      m.sender_id <> ALL (v_hidden)
      OR private.is_planning_card(m.message_type, m.conversation_id)
    )
  WHERE cp.player_id = p_player_id
    AND COALESCE(cp.is_archived, false) = false;

  RETURN COALESCE(result, 0);
END;
$$;

-- 5. Inbox: preview the last message this player can read.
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
    WHERE cardinality(v_hidden) > 0
      AND m.sender_id = ANY (v_hidden)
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
    WHERE cardinality(v_hidden) > 0
      AND m.sender_id = ANY (v_hidden)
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
$$;

-- 6. Proposing a time posts as the Rallia account, so the policies above miss it.
CREATE OR REPLACE FUNCTION public.match_organizer_add_custom_option(
    p_message_id  uuid,
    p_slot_start  timestamptz,
    p_facility_id uuid DEFAULT NULL,
    p_place_name  text DEFAULT NULL
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
    v_caller   uuid := auth.uid();
    v_conv     uuid;
    v_meta     jsonb;
    v_parts    uuid[];
    v_place    text := nullif(btrim(coalesce(p_place_name, '')), '');
    v_fac_name text;
    v_fac_tz   text;
    v_key      text;
    v_idx      int;
    v_opt      jsonb;
    v_local    timestamp;
    v_actor    text;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    -- Row-lock the card: two players proposing at once must not clobber each
    -- other's append (the whole options array is rewritten below).
    SELECT m.conversation_id, m.metadata INTO v_conv, v_meta
      FROM message m
     WHERE m.id = p_message_id
       AND m.message_type = 'match_organizer'
       AND m.deleted_at IS NULL
     FOR UPDATE;

    IF v_conv IS NULL OR private.direct_chat_closed(v_conv) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_NOT_FOUND';
    END IF;

    SELECT array_agg(value::uuid) INTO v_parts
      FROM jsonb_array_elements_text(v_meta->'participant_ids');

    IF v_parts IS NULL OR NOT (v_caller = ANY(v_parts)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    IF COALESCE(v_meta->>'created_match_id', '') <> ''
       OR COALESCE(v_meta->>'confirmed_option_index', '') <> '' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_ALREADY_SETTLED';
    END IF;

    IF p_slot_start IS NULL OR p_slot_start <= now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SLOT_IN_PAST';
    END IF;

    IF p_facility_id IS NOT NULL THEN
        SELECT f.name, f.timezone INTO v_fac_name, v_fac_tz
          FROM facility f WHERE f.id = p_facility_id;
        IF v_fac_name IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'FACILITY_NOT_FOUND';
        END IF;
    END IF;

    -- Same identity formula match_organizer_options uses, so proposing a slot
    -- the engine already offered at the same facility dedupes onto that option
    -- (and just records the vote) instead of listing it twice.
    v_key := md5(
        extract(epoch FROM p_slot_start)::text || '|' ||
        COALESCE(p_facility_id::text, v_place, 'none')
    );

    SELECT (ord - 1) INTO v_idx
      FROM jsonb_array_elements(COALESCE(v_meta->'options', '[]'::jsonb))
           WITH ORDINALITY AS x(o, ord)
     WHERE o->>'option_key' = v_key
     LIMIT 1;

    IF v_idx IS NULL THEN
        v_local := p_slot_start AT TIME ZONE COALESCE(v_fac_tz, public.player_timezone(v_caller));

        -- free_count stays NULL on purpose: the engine never vetted this slot,
        -- so the card must not claim "you are both free".
        v_opt := jsonb_build_object(
            'slot_start',      p_slot_start,
            'day_label',       lower(to_char(v_local, 'FMDay')),
            'hour_of_day',     extract(hour FROM v_local)::int,
            'facility_id',     p_facility_id,
            'facility_name',   COALESCE(v_fac_name, v_place),
            'court_name',      NULL,
            'court_count',     0,
            'price_cents',     NULL,
            'court_confirmed', false,
            'tier',            'custom',
            'distance_km',     NULL,
            'free_count',      NULL,
            'option_key',      v_key,
            'place_name',      v_place,
            'proposed_by',     v_caller
        );

        v_idx  := jsonb_array_length(COALESCE(v_meta->'options', '[]'::jsonb));
        v_meta := (v_meta - 'no_overlap')
                  || jsonb_build_object(
                       'options',
                       COALESCE(v_meta->'options', '[]'::jsonb) || jsonb_build_array(v_opt)
                     );

        UPDATE message
           SET metadata   = v_meta,
               content    = 'Suggestions d''heures pour jouer - Suggested times to play',
               updated_at = now()
         WHERE id = p_message_id;
    END IF;

    -- Proposing a slot IS a thumbs-up for it.
    INSERT INTO match_time_vote (message_id, player_id, option_index)
    VALUES (p_message_id, v_caller, v_idx)
    ON CONFLICT DO NOTHING;

    -- Deliberately NOT silent, unlike the ambient availability refresh: a human
    -- proposing a time is exactly the moment the opponent should be pinged.
    SELECT COALESCE(first_name, 'Un joueur') INTO v_actor
      FROM profile WHERE id = v_caller;

    INSERT INTO message (conversation_id, sender_id, content, status, message_type, metadata)
    VALUES (
        v_conv,
        COALESCE(
            (SELECT id FROM player WHERE id = 'a11a0000-0000-4000-8000-000000000001'::uuid),
            v_caller
        ),
        -- Plain-text fallback only; the client renders this from
        -- metadata.system_note + actor_name in the viewer's own locale.
        v_actor || ' a propose un autre moment',
        'sent', 'user',
        jsonb_build_object(
            'system_note', 'custom_option_added',
            'actor_name',  v_actor
        )
    );

    RETURN v_idx;
END;
$fn$;
