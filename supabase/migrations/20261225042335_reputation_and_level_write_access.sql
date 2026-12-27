-- Reputation, certified levels, proofs and references: a player supplies facts
-- about themselves, the server decides what they are worth.

-- ---------------------------------------------------------------------------
-- Reputation events
-- ---------------------------------------------------------------------------
-- Installed apps record four events about their own player. Each must match
-- something that happened in one of their games, and is worth what we configured.
CREATE FUNCTION private.own_reputation_event_allowed(p_event_type public.reputation_event_type, p_match_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT COALESCE(CASE p_event_type
    WHEN 'feedback_submitted' THEN
      (SELECT count(*) FROM public.match_feedback f WHERE f.match_id = p_match_id AND f.reviewer_id = (SELECT auth.uid()))
      > (SELECT count(*) FROM public.reputation_event e
          WHERE e.match_id = p_match_id AND e.player_id = (SELECT auth.uid()) AND e.event_type = 'feedback_submitted')
    WHEN 'match_left_late' THEN EXISTS (
      SELECT 1 FROM public.match_participant p
       WHERE p.match_id = p_match_id AND p.player_id = (SELECT auth.uid()) AND p.status = 'left')
    WHEN 'match_cancelled_early' THEN
      EXISTS (SELECT 1 FROM public.match m
               WHERE m.id = p_match_id AND m.created_by = (SELECT auth.uid()) AND m.cancelled_at IS NOT NULL)
      AND NOT EXISTS (SELECT 1 FROM public.reputation_event e
               WHERE e.match_id = p_match_id AND e.player_id = (SELECT auth.uid()) AND e.event_type = 'match_cancelled_early')
    WHEN 'match_cancelled_late' THEN EXISTS (
      SELECT 1 FROM public.match m
       WHERE m.id = p_match_id AND m.created_by = (SELECT auth.uid()) AND m.cancelled_at IS NOT NULL)
  END, false);
$$;
REVOKE ALL ON FUNCTION private.own_reputation_event_allowed(public.reputation_event_type, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.own_reputation_event_allowed(public.reputation_event_type, uuid) TO authenticated, service_role;

ALTER POLICY reputation_event_insert ON public.reputation_event
  WITH CHECK (player_id = (SELECT auth.uid()) AND caused_by_player_id IS NULL
    AND private.own_reputation_event_allowed(event_type, match_id));

CREATE FUNCTION public.guard_reputation_event()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  NEW.caused_by_player_id := NULL;
  NEW.event_occurred_at := now();
  NEW.created_at := now();
  -- The app works out how late a cancellation was; it can only cost points.
  NEW.base_impact := CASE NEW.event_type
    WHEN 'feedback_submitted' THEN 1
    WHEN 'match_cancelled_late' THEN GREATEST(-50, LEAST(0, NEW.base_impact))
    WHEN 'match_left_late' THEN GREATEST(-50, LEAST(0, NEW.base_impact))
    ELSE 0
  END;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_reputation_event() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_reputation_event BEFORE INSERT ON public.reputation_event
  FOR EACH ROW EXECUTE FUNCTION public.guard_reputation_event();

-- The score is computed from the events, never written.
ALTER POLICY player_reputation_insert ON public.player_reputation WITH CHECK (false);
ALTER POLICY player_reputation_update_own ON public.player_reputation USING (false) WITH CHECK (false);
REVOKE ALL ON FUNCTION public.recalculate_player_reputation(uuid, boolean, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.recalculate_player_reputation(uuid, boolean, integer) TO service_role;

-- ---------------------------------------------------------------------------
-- Levels
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.guard_player_rating_score()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() OR (SELECT public.is_admin()) THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.is_certified := false;
    NEW.certified_via := NULL;
    NEW.certified_at := NULL;
    NEW.badge_status := 'self_declared';
    NEW.referrals_count := 0;
    NEW.approved_proofs_count := 0;
    NEW.evaluations_count := 0;
    NEW.last_evaluated_at := NULL;
    NEW.peer_evaluation_average := NULL;
    NEW.peer_evaluation_count := 0;
  ELSE
    -- trigger_check_certification runs next and works out the certification again.
    NEW.player_id := OLD.player_id;
    NEW.is_certified := OLD.is_certified;
    NEW.certified_via := OLD.certified_via;
    NEW.certified_at := OLD.certified_at;
    NEW.badge_status := OLD.badge_status;
    NEW.referrals_count := OLD.referrals_count;
    NEW.approved_proofs_count := OLD.approved_proofs_count;
    NEW.evaluations_count := OLD.evaluations_count;
    NEW.last_evaluated_at := OLD.last_evaluated_at;
    NEW.peer_evaluation_average := OLD.peer_evaluation_average;
    NEW.peer_evaluation_count := OLD.peer_evaluation_count;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_player_rating_score() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_player_rating_score BEFORE INSERT OR UPDATE ON public.player_rating_score
  FOR EACH ROW EXECUTE FUNCTION public.guard_player_rating_score();

-- ---------------------------------------------------------------------------
-- Proofs
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.guard_rating_proof()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() OR (SELECT public.is_admin()) THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    -- Filled in from the player's level by trigger_set_rating_score_id_on_proof.
    NEW.rating_score_id := NULL;
    NEW.auto_flag_status := 'pending';
    NEW.auto_flag_reason := NULL;
    NEW.auto_flag_confidence := NULL;
    NEW.auto_flag_media_kind := NULL;
    NEW.auto_flag_model := NULL;
    NEW.auto_flagged_at := NULL;
  ELSE
    NEW.player_rating_score_id := OLD.player_rating_score_id;
    NEW.rating_score_id := OLD.rating_score_id;
  END IF;

  -- New content waits for a review; otherwise the decision stands.
  IF TG_OP = 'INSERT' OR NEW.file_id IS DISTINCT FROM OLD.file_id OR NEW.external_url IS DISTINCT FROM OLD.external_url THEN
    NEW.status := 'pending';
    NEW.reviewed_by := NULL;
    NEW.reviewed_at := NULL;
    NEW.review_notes := NULL;
  ELSE
    NEW.status := OLD.status;
    NEW.reviewed_by := OLD.reviewed_by;
    NEW.reviewed_at := OLD.reviewed_at;
    NEW.review_notes := OLD.review_notes;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_rating_proof() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_rating_proof BEFORE INSERT OR UPDATE ON public.rating_proof
  FOR EACH ROW EXECUTE FUNCTION public.guard_rating_proof();

-- ---------------------------------------------------------------------------
-- References
-- ---------------------------------------------------------------------------
-- Same rule as the app: a certified player of the same sport, at the same level or higher.
CREATE FUNCTION private.may_vouch_for(p_referee_id uuid, p_player_rating_score_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.player_rating_score mine
      JOIN public.rating_score my_level ON my_level.id = mine.rating_score_id
      JOIN public.rating_system my_system ON my_system.id = my_level.rating_system_id
      JOIN public.player_rating_score theirs ON theirs.player_id = p_referee_id
      JOIN public.rating_score their_level ON their_level.id = theirs.rating_score_id
      JOIN public.rating_system their_system ON their_system.id = their_level.rating_system_id
     WHERE mine.id = p_player_rating_score_id
       AND mine.player_id <> p_referee_id
       AND their_system.sport_id = my_system.sport_id
       AND (theirs.is_certified OR theirs.badge_status = 'certified')
       AND COALESCE(their_level.value >= my_level.value, true));
$$;
REVOKE ALL ON FUNCTION private.may_vouch_for(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.may_vouch_for(uuid, uuid) TO authenticated, service_role;

CREATE FUNCTION public.guard_rating_reference_request()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (SELECT 1 FROM public.player_rating_score s
                    WHERE s.id = NEW.player_rating_score_id AND s.player_id = NEW.requester_id)
       OR NOT private.may_vouch_for(NEW.referee_id, NEW.player_rating_score_id) THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'REFERENCE_NOT_ALLOWED';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('reference:' || NEW.player_rating_score_id::text || NEW.referee_id::text, 0));
    IF EXISTS (SELECT 1 FROM public.rating_reference_request r
                WHERE r.player_rating_score_id = NEW.player_rating_score_id AND r.referee_id = NEW.referee_id
                  AND r.requester_id = NEW.requester_id AND r.status IN ('pending', 'completed')) THEN
      -- The apps show "already requested" for this code.
      RAISE EXCEPTION USING ERRCODE = '23505', MESSAGE = 'REFERENCE_ALREADY_REQUESTED';
    END IF;
    NEW.status := 'pending';
    NEW.rating_supported := false;
    NEW.response_message := NULL;
    NEW.responded_at := NULL;
    NEW.rating_score_id := NULL;
    RETURN NEW;
  END IF;

  -- The referee answers once, and changes nothing else.
  IF (to_jsonb(NEW) - '{status,rating_supported,response_message,responded_at,updated_at}'::text[])
       IS DISTINCT FROM (to_jsonb(OLD) - '{status,rating_supported,response_message,responded_at,updated_at}'::text[])
     OR OLD.status <> 'pending'
     OR NEW.status NOT IN ('pending', 'completed', 'declined', 'dismissed') THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'REFERENCE_NOT_ALLOWED';
  END IF;
  NEW.rating_supported := COALESCE(NEW.rating_supported, false) AND NEW.status = 'completed';
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_rating_reference_request() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_rating_reference_request BEFORE INSERT OR UPDATE ON public.rating_reference_request
  FOR EACH ROW EXECUTE FUNCTION public.guard_rating_reference_request();

-- Three references means three different people, none of them the player.
CREATE OR REPLACE FUNCTION public.check_and_update_certification()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_referrals_count INTEGER;
    v_valid_proofs_count INTEGER;
    v_should_certify BOOLEAN := false;
    v_rating_value NUMERIC;
    v_sport_name TEXT;
    v_min_for_referral NUMERIC;
    v_rating_system_id UUID;
BEGIN
    -- Get rating info
    SELECT rs.value, rs.rating_system_id, s.name, rsys.min_for_referral
    INTO v_rating_value, v_rating_system_id, v_sport_name, v_min_for_referral
    FROM rating_score rs
    JOIN rating_system rsys ON rs.rating_system_id = rsys.id
    JOIN sport s ON rsys.sport_id = s.id
    WHERE rs.id = NEW.rating_score_id;

    -- Count valid references at current level or higher (level-aware)
    SELECT COUNT(DISTINCT rrr.referee_id) INTO v_referrals_count
    FROM rating_reference_request rrr
    JOIN rating_score rs ON rs.id = rrr.rating_score_id
    WHERE rrr.player_rating_score_id = NEW.id
    AND rrr.status = 'completed'
    AND rrr.rating_supported = true
    AND rrr.referee_id <> rrr.requester_id
    AND rs.rating_system_id = v_rating_system_id
    AND rs.value >= v_rating_value;

    -- Update referrals_count to match the filtered count
    NEW.referrals_count := v_referrals_count;

    -- Count valid proofs (pending + approved, not rejected)
    SELECT COUNT(*) INTO v_valid_proofs_count
    FROM rating_proof rp
    JOIN rating_score rs ON rp.rating_score_id = rs.id
    WHERE rp.player_rating_score_id = NEW.id
    AND rs.rating_system_id = v_rating_system_id
    AND rs.value >= v_rating_value
    AND rp.is_active = true
    AND rp.status != 'rejected';

    -- Check certification conditions (1 proof OR 3 references)
    IF v_valid_proofs_count >= 1 THEN
        v_should_certify := true;
    ELSIF v_referrals_count >= 3 THEN
        v_should_certify := true;
    END IF;

    -- Update certification status based on whether criteria are met
    IF v_should_certify THEN
        IF NOT NEW.is_certified THEN
            NEW.certified_at := NOW();
        END IF;
        NEW.is_certified := true;
        NEW.badge_status := 'certified';

        IF v_valid_proofs_count >= 1 THEN
            NEW.certified_via := 'proof';
        ELSE
            NEW.certified_via := 'referrals';
        END IF;
    ELSE
        NEW.is_certified := false;
        NEW.certified_at := NULL;
        NEW.badge_status := 'self_declared';
        NEW.certified_via := NULL;
    END IF;

    -- Check for disputed status
    IF NEW.is_certified AND NEW.peer_evaluation_average IS NOT NULL THEN
        IF v_rating_value - NEW.peer_evaluation_average >= 0.5 THEN
            NEW.badge_status := 'disputed';
        ELSIF NEW.badge_status = 'disputed' THEN
            NEW.badge_status := 'certified';
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reevaluate_certification_for_player_rating(p_player_rating_score_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_referrals_count INTEGER;
    v_valid_proofs_count INTEGER;
    v_should_certify BOOLEAN := false;
    v_current_rating_score_id UUID;
    v_rating_value NUMERIC;
    v_rating_system_id UUID;
    v_is_certified BOOLEAN;
    v_certified_via TEXT;
    v_badge_status TEXT;
    v_peer_evaluation_average NUMERIC;
BEGIN
    -- Get current player rating score info
    SELECT
        prs.rating_score_id,
        prs.referrals_count,
        prs.is_certified,
        prs.certified_via,
        prs.badge_status,
        prs.peer_evaluation_average
    INTO
        v_current_rating_score_id,
        v_referrals_count,
        v_is_certified,
        v_certified_via,
        v_badge_status,
        v_peer_evaluation_average
    FROM player_rating_score prs
    WHERE prs.id = p_player_rating_score_id;

    -- If not found, exit
    IF v_current_rating_score_id IS NULL THEN
        RETURN;
    END IF;

    -- Get rating info
    SELECT rs.value, rs.rating_system_id
    INTO v_rating_value, v_rating_system_id
    FROM rating_score rs
    WHERE rs.id = v_current_rating_score_id;

    -- Count valid proofs at current level or higher (pending + approved, not rejected)
    SELECT COUNT(*) INTO v_valid_proofs_count
    FROM rating_proof rp
    JOIN rating_score rs ON rp.rating_score_id = rs.id
    WHERE rp.player_rating_score_id = p_player_rating_score_id
    AND rs.rating_system_id = v_rating_system_id
    AND rs.value >= v_rating_value
    AND rp.is_active = true
    AND rp.status != 'rejected';

    -- Count valid references at current level or higher (level-aware)
    SELECT COUNT(DISTINCT rrr.referee_id) INTO v_referrals_count
    FROM rating_reference_request rrr
    JOIN rating_score rs ON rs.id = rrr.rating_score_id
    WHERE rrr.player_rating_score_id = p_player_rating_score_id
    AND rrr.status = 'completed'
    AND rrr.rating_supported = true
    AND rrr.referee_id <> rrr.requester_id
    AND rs.rating_system_id = v_rating_system_id
    AND rs.value >= v_rating_value;

    -- Check certification conditions (1 proof OR 3 references)
    IF v_valid_proofs_count >= 1 THEN
        v_should_certify := true;
    ELSIF v_referrals_count >= 3 THEN
        v_should_certify := true;
    END IF;

    -- Update certification status
    IF v_should_certify THEN
        UPDATE player_rating_score
        SET
            is_certified = true,
            certified_at = CASE WHEN is_certified THEN certified_at ELSE NOW() END,
            referrals_count = v_referrals_count,
            badge_status = CASE
                WHEN peer_evaluation_average IS NOT NULL
                     AND v_rating_value - peer_evaluation_average >= 0.5
                THEN 'disputed'::badge_status_enum
                ELSE 'certified'::badge_status_enum
            END,
            certified_via = CASE
                WHEN v_valid_proofs_count >= 1 THEN 'proof'::rating_certification_method_enum
                ELSE 'referrals'::rating_certification_method_enum
            END,
            updated_at = NOW()
        WHERE id = p_player_rating_score_id;
    ELSE
        UPDATE player_rating_score
        SET
            is_certified = false,
            certified_at = NULL,
            referrals_count = v_referrals_count,
            badge_status = 'self_declared'::badge_status_enum,
            certified_via = NULL,
            updated_at = NOW()
        WHERE id = p_player_rating_score_id;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_referrals_count_on_reference()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_new_count INTEGER;
    v_rating_value NUMERIC;
    v_rating_system_id UUID;
BEGIN
    -- Only act when status or rating_supported changes
    IF OLD IS NOT NULL
       AND OLD.status IS NOT DISTINCT FROM NEW.status
       AND OLD.rating_supported IS NOT DISTINCT FROM NEW.rating_supported THEN
        RETURN NEW;
    END IF;

    -- Get the current rating level info for the player
    SELECT rs.value, rs.rating_system_id
    INTO v_rating_value, v_rating_system_id
    FROM player_rating_score prs
    JOIN rating_score rs ON rs.id = prs.rating_score_id
    WHERE prs.id = NEW.player_rating_score_id;

    -- Recount valid references: completed, rating_supported, at current level or higher
    SELECT COUNT(DISTINCT rrr.referee_id) INTO v_new_count
    FROM rating_reference_request rrr
    JOIN rating_score rs ON rs.id = rrr.rating_score_id
    WHERE rrr.player_rating_score_id = NEW.player_rating_score_id
    AND rrr.status = 'completed'
    AND rrr.rating_supported = true
    AND rrr.referee_id <> rrr.requester_id
    AND rs.rating_system_id = v_rating_system_id
    AND rs.value >= v_rating_value;

    UPDATE player_rating_score
    SET referrals_count = v_new_count
    WHERE id = NEW.player_rating_score_id;

    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trigger_referrals_count_on_reference_delete()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_new_count INTEGER;
    v_rating_value NUMERIC;
    v_rating_system_id UUID;
BEGIN
    -- Only recount if the deleted reference was completed and supporting
    IF OLD.status = 'completed' AND OLD.rating_supported = true THEN
        -- Get the current rating level info
        SELECT rs.value, rs.rating_system_id
        INTO v_rating_value, v_rating_system_id
        FROM player_rating_score prs
        JOIN rating_score rs ON rs.id = prs.rating_score_id
        WHERE prs.id = OLD.player_rating_score_id;

        -- Recount valid references at current level or higher
        SELECT COUNT(DISTINCT rrr.referee_id) INTO v_new_count
        FROM rating_reference_request rrr
        JOIN rating_score rs ON rs.id = rrr.rating_score_id
        WHERE rrr.player_rating_score_id = OLD.player_rating_score_id
        AND rrr.status = 'completed'
        AND rrr.rating_supported = true
        AND rrr.referee_id <> rrr.requester_id
        AND rs.rating_system_id = v_rating_system_id
        AND rs.value >= v_rating_value;

        UPDATE player_rating_score
        SET referrals_count = v_new_count
        WHERE id = OLD.player_rating_score_id;

        PERFORM reevaluate_certification_for_player_rating(OLD.player_rating_score_id);
    END IF;

    RETURN OLD;
END;
$function$;
