-- What a direct request may write about a seat in a game. Our own functions and
-- the server are not concerned; places and blocks keep their own guards.
CREATE FUNCTION private.my_gender()
RETURNS public.gender_enum
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$ SELECT gender FROM public.player WHERE id = (SELECT auth.uid()) $$;
REVOKE ALL ON FUNCTION private.my_gender() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.my_gender() TO authenticated, service_role;

-- Runs as the caller on purpose: a game they cannot see is a game they cannot enter.
CREATE FUNCTION public.guard_match_participant_write()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_game record;
  v_old public.match_participant_status_enum;
  v_over boolean;
  v_self boolean;
  v_host boolean;
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;

  v_self := NEW.player_id = v_uid;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.match_id IS DISTINCT FROM OLD.match_id THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
    IF NEW.player_id IS DISTINCT FROM OLD.player_id THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
    v_old := OLD.status;
    NEW.is_host := OLD.is_host;
    NEW.showed_up := OLD.showed_up;
    NEW.was_late := OLD.was_late;
    NEW.star_rating := OLD.star_rating;
    NEW.aggregated_at := OLD.aggregated_at;
    NEW.has_paid := OLD.has_paid;
    NEW.payment_intent_id := OLD.payment_intent_id;
    IF NOT v_self THEN
      NEW.match_outcome := OLD.match_outcome;
      NEW.feedback_completed := OLD.feedback_completed;
      NEW.cancellation_reason := OLD.cancellation_reason;
      NEW.cancellation_notes := OLD.cancellation_notes;
    END IF;
    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
      RETURN NEW;
    END IF;
  END IF;

  SELECT m.created_by, m.join_mode, m.cancelled_at, m.closed_at, m.preferred_opponent_gender, m.match_date,
         ((m.match_date + m.end_time + CASE WHEN m.end_time < m.start_time THEN interval '1 day' ELSE interval '0' END)
            AT TIME ZONE COALESCE(m.timezone, 'UTC')) AS ends_at,
         (now() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::date AS today
    INTO v_game
    FROM public.match m
   WHERE m.id = NEW.match_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
  END IF;

  v_host := v_game.created_by = v_uid;
  v_over := v_game.cancelled_at IS NOT NULL OR v_game.ends_at < now();

  IF TG_OP = 'INSERT' THEN
    NEW.is_host := COALESCE(NEW.is_host, false) AND v_self AND v_host;
    NEW.showed_up := NULL;
    NEW.was_late := NULL;
    NEW.star_rating := NULL;
    NEW.aggregated_at := NULL;
    NEW.checked_in_at := NULL;
    NEW.check_in_verified := false;
    NEW.has_paid := false;
    NEW.payment_intent_id := NULL;

    -- Logging a game already played: created closed, with everyone in it.
    IF v_host AND NEW.status = 'joined' AND v_game.closed_at IS NOT NULL
       AND v_game.cancelled_at IS NULL AND v_game.match_date <= v_game.today THEN
      RETURN NEW;
    END IF;
  END IF;

  IF v_self AND NOT v_host THEN
    IF NEW.status IN ('left', 'declined') THEN
      RETURN NEW;
    END IF;
    IF NEW.status IS NULL OR NEW.status NOT IN ('requested', 'waitlisted', 'joined') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
    IF v_over THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
    IF v_game.preferred_opponent_gender IS NOT NULL
       AND private.my_gender() IS DISTINCT FROM v_game.preferred_opponent_gender THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'GENDER_MISMATCH';
    END IF;
    IF NEW.status = 'joined' AND v_game.join_mode = 'request' AND v_old IS DISTINCT FROM 'pending' THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
    RETURN NEW;
  END IF;

  IF v_host THEN
    IF NEW.status = 'joined' AND NOT v_self AND v_old = 'requested' THEN
      IF v_over THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
      END IF;
      RETURN NEW;
    END IF;
    IF NEW.status = 'joined' AND v_self AND NOT v_over THEN
      RETURN NEW;
    END IF;
    IF NEW.status = 'left' AND v_self THEN
      RETURN NEW;
    END IF;
    IF NEW.status = 'pending' AND NOT v_self
       AND (TG_OP = 'INSERT' OR v_old IN ('declined', 'left', 'refused', 'cancelled')) THEN
      RETURN NEW;
    END IF;
    IF NEW.status IN ('refused', 'kicked', 'cancelled') AND NOT v_self AND TG_OP = 'UPDATE' THEN
      RETURN NEW;
    END IF;
  END IF;

  RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
END;
$$;
REVOKE ALL ON FUNCTION public.guard_match_participant_write() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_match_participant_write BEFORE INSERT OR UPDATE ON public.match_participant
  FOR EACH ROW EXECUTE FUNCTION public.guard_match_participant_write();

-- A logged game seats people without asking them, so it stays a past, closed game.
CREATE FUNCTION public.guard_closed_match()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write()
     AND (NEW.closed_at IS NULL OR NEW.match_date > OLD.match_date) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_closed_match() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_closed_match BEFORE UPDATE OF closed_at, match_date ON public.match
  FOR EACH ROW WHEN (OLD.closed_at IS NOT NULL) EXECUTE FUNCTION public.guard_closed_match();
