-- The chat tab badge counted unread chats of every sport while the inbox only
-- lists the selected one. This counts what the inbox lists for that sport.
-- get_unread_conversations_count(uuid) is left as is: installed apps call it.
--
-- Unread rules: same as get_unread_conversations_count (20261225015129).
-- Sport rule: same as get_player_conversations_filtered (20261225015129).
-- Change them together.

CREATE FUNCTION public.get_unread_conversations_count_for_sport(
  p_player_id uuid,
  p_sport_id uuid DEFAULT NULL
)
RETURNS int
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count int;
  v_hidden uuid[] := private.hidden_sender_ids(p_player_id);
BEGIN
  IF p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;

  SELECT COUNT(DISTINCT c.id)::int INTO v_count
  FROM conversation_participant cp
  JOIN conversation c ON c.id = cp.conversation_id
  LEFT JOIN match g ON g.id = c.match_id
  LEFT JOIN network n ON n.conversation_id = c.id
  LEFT JOIN tournaments t ON t.id = c.tournament_id
  WHERE cp.player_id = p_player_id
    AND COALESCE(cp.is_archived, false) = false
    AND (
      p_sport_id IS NULL
      OR g.sport_id = p_sport_id
      OR n.sport_id = p_sport_id
      OR t.sport_id = p_sport_id
      OR c.sport_id = p_sport_id
      OR (g.sport_id IS NULL AND n.sport_id IS NULL AND t.sport_id IS NULL AND c.sport_id IS NULL)
    )
    AND EXISTS (
      SELECT 1
      FROM message m
      WHERE m.conversation_id = c.id
        AND m.sender_id != p_player_id
        AND m.deleted_at IS NULL
        AND (cp.last_read_at IS NULL OR m.created_at > cp.last_read_at)
        AND public.announcement_reaches(p_player_id, m.conversation_id, m.metadata)
        AND (
          m.sender_id <> ALL (v_hidden)
          OR private.is_planning_card(m.message_type, m.conversation_id)
        )
    );

  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.get_unread_conversations_count_for_sport(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_unread_conversations_count_for_sport(uuid, uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.get_unread_conversations_count_for_sport(uuid, uuid) IS
  'Chat tab badge: unread, non-archived chats the inbox lists for a sport (chats without a sport always count; NULL = every sport).';
