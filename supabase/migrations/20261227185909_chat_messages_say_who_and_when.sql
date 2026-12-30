-- A message a player sends is a plain message or their own planning card, dated by the server.
CREATE OR REPLACE FUNCTION public.guard_message_card()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF NEW.message_type NOT IN ('user', 'match_organizer')
     OR NEW.metadata ->> 'posted_by' = 'system'
     OR NEW.metadata ?| ARRAY['system_note', 'silent', 'suppress_notification_for']
     OR (NEW.message_type = 'match_organizer' AND NEW.metadata ->> 'tournament_match_id' IS NOT NULL) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  NEW.created_at := clock_timestamp();
  RETURN NEW;
END;
$function$;

DROP TRIGGER guard_message_card ON public.message;
CREATE TRIGGER guard_message_card BEFORE INSERT ON public.message
  FOR EACH ROW EXECUTE FUNCTION public.guard_message_card();

-- New players are added to the community of their area: only Rallia gives one an area.
CREATE OR REPLACE FUNCTION public.guard_network_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_editable CONSTANT text[] := '{name,description,cover_image_url,is_private,sport_id,min_rating_score_id,require_certified_rating,updated_at}';
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.is_certified := false;
    NEW.certified_at := NULL;
    NEW.certified_by := NULL;
    NEW.certification_notes := NULL;
    NEW.conversation_id := NULL;
    NEW.invite_code := NULL;
    NEW.archived_at := NULL;
    NEW.member_count := 0;
    NEW.zone := NULL;
    NEW.skill_level := NULL;
    RETURN NEW;
  END IF;
  IF (to_jsonb(NEW) - v_editable) IS DISTINCT FROM (to_jsonb(OLD) - v_editable)
     OR (NEW.is_private IS DISTINCT FROM OLD.is_private AND NOT private.is_community(OLD.id)) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$function$;
