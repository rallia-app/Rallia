-- Who may open a chat and put people in it. Game, tournament, league, community
-- and announcement chats get their members from our own triggers; a direct
-- request can only build direct chats and group chats between friends.
CREATE FUNCTION private.may_add_to_conversation(p_conversation_id uuid, p_player_id uuid)
RETURNS boolean
LANGUAGE plpgsql
VOLATILE SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_chat public.conversation%ROWTYPE;
  v_network uuid;
BEGIN
  SELECT * INTO v_chat FROM public.conversation WHERE id = p_conversation_id;
  IF NOT FOUND OR v_uid IS NULL
     OR num_nonnulls(v_chat.tournament_id, v_chat.tournament_match_id, v_chat.session_match_id) > 0 THEN
    RETURN false;
  END IF;

  -- Someone in the game may come back to its chat after leaving it.
  IF v_chat.match_id IS NOT NULL THEN
    RETURN p_player_id = v_uid
       AND EXISTS (SELECT 1 FROM public.match_participant
                    WHERE match_id = v_chat.match_id AND player_id = v_uid AND status = 'joined');
  END IF;

  SELECT id INTO v_network FROM public.network WHERE conversation_id = p_conversation_id LIMIT 1;
  IF v_network IS NOT NULL THEN
    RETURN public.is_network_moderator(v_network, v_uid)
        OR public.is_network_creator(v_network, v_uid)
        OR (public.is_network_member(v_network, v_uid) AND public.is_network_member(v_network, p_player_id));
  END IF;

  IF v_chat.conversation_type = 'direct' THEN
    IF v_chat.created_by <> v_uid THEN
      RETURN false;
    END IF;
    -- Two people, and nobody walks into words exchanged with someone else.
    PERFORM pg_advisory_xact_lock(hashtextextended('direct-chat:' || p_conversation_id::text, 0));
    RETURN (SELECT count(*) FROM public.conversation_participant WHERE conversation_id = p_conversation_id) < 2
       AND NOT EXISTS (SELECT 1 FROM public.message m
                        WHERE m.conversation_id = p_conversation_id AND m.sender_id NOT IN (v_uid, p_player_id));
  END IF;

  IF v_chat.conversation_type = 'group' THEN
    RETURN v_chat.created_by = v_uid
        OR EXISTS (SELECT 1 FROM public.conversation_participant
                    WHERE conversation_id = p_conversation_id AND player_id = v_uid);
  END IF;

  RETURN false;
END;
$$;
REVOKE ALL ON FUNCTION private.may_add_to_conversation(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.may_add_to_conversation(uuid, uuid) TO anon, authenticated, service_role;

ALTER POLICY "Users can add participants to conversations" ON public.conversation_participant
  WITH CHECK (private.may_add_to_conversation(conversation_id, player_id));

ALTER POLICY "Authenticated users can create conversations" ON public.conversation
  WITH CHECK (created_by = (SELECT auth.uid())
    AND conversation_type IN ('direct', 'group')
    AND num_nonnulls(match_id, tournament_id, tournament_match_id, session_match_id, tournament_pool_number, sport_id) = 0);

-- A chat, a seat in it and a sent message stay what they are.
CREATE FUNCTION public.guard_conversation_identity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write()
     AND (to_jsonb(NEW) - '{title,picture_url,updated_at}'::text[]) IS DISTINCT FROM (to_jsonb(OLD) - '{title,picture_url,updated_at}'::text[]) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_conversation_identity() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_conversation_identity BEFORE UPDATE ON public.conversation
  FOR EACH ROW EXECUTE FUNCTION public.guard_conversation_identity();

CREATE FUNCTION public.guard_conversation_participant_identity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write()
     AND (NEW.conversation_id IS DISTINCT FROM OLD.conversation_id OR NEW.player_id IS DISTINCT FROM OLD.player_id) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_conversation_participant_identity() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_conversation_participant_identity BEFORE UPDATE ON public.conversation_participant
  FOR EACH ROW EXECUTE FUNCTION public.guard_conversation_participant_identity();

CREATE FUNCTION public.guard_message_identity()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write()
     AND (NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_message_identity() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_message_identity BEFORE UPDATE ON public.message
  FOR EACH ROW EXECUTE FUNCTION public.guard_message_identity();
