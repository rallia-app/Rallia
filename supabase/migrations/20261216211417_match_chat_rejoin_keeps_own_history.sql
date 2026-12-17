-- Game chats hide messages older than joined_at: keep a member's own earlier
-- messages visible, and stop players from moving joined_at themselves.

CREATE OR REPLACE FUNCTION public.tg_conversation_participant_joined_at()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_first_own timestamptz;
  v_player_request boolean := COALESCE(auth.role(), '') IN ('authenticated', 'anon');
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.conversation c
    WHERE c.id = NEW.conversation_id AND c.conversation_type = 'match'
  ) THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF v_player_request THEN
      NEW.joined_at := OLD.joined_at;
    END IF;
    RETURN NEW;
  END IF;

  IF v_player_request OR NEW.joined_at IS NULL THEN
    NEW.joined_at := now();
  END IF;

  SELECT min(m.created_at) INTO v_first_own
  FROM public.message m
  WHERE m.conversation_id = NEW.conversation_id
    AND m.sender_id = NEW.player_id
    AND m.deleted_at IS NULL;

  IF v_first_own IS NOT NULL AND v_first_own < NEW.joined_at THEN
    NEW.joined_at := v_first_own;
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.tg_conversation_participant_joined_at() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS conversation_participant_joined_at ON public.conversation_participant;
CREATE TRIGGER conversation_participant_joined_at
  BEFORE INSERT OR UPDATE OF joined_at ON public.conversation_participant
  FOR EACH ROW EXECUTE FUNCTION public.tg_conversation_participant_joined_at();

UPDATE public.conversation_participant cp
SET joined_at = fm.first_own
FROM (
  SELECT m.conversation_id, m.sender_id, min(m.created_at) AS first_own
  FROM public.message m
  JOIN public.conversation c ON c.id = m.conversation_id AND c.conversation_type = 'match'
  WHERE m.deleted_at IS NULL
  GROUP BY m.conversation_id, m.sender_id
) fm
WHERE fm.conversation_id = cp.conversation_id
  AND fm.sender_id = cp.player_id
  AND fm.first_own < cp.joined_at;
