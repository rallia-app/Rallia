-- Games and scores: each person reads what the game screens show them, and
-- changes only their own place, their own game before it starts, and scores
-- through the app's functions.


CREATE FUNCTION private.has_seat(p_match_id uuid, p_player_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.match_participant
                  WHERE match_id = p_match_id AND player_id = p_player_id AND status = 'joined') $$;
REVOKE ALL ON FUNCTION private.has_seat(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.has_seat(uuid, uuid) TO authenticated, service_role;

-- The host sees everyone linked to the game, each player sees their own place.
-- The app needs the waiting list when a confirmed player leaves, to tell it.
ALTER POLICY "match_participant_select_coparticipant" ON public.match_participant
  USING ((status = 'joined' AND public.is_match_participant(match_id, (SELECT auth.uid())))
         OR (status = 'waitlisted' AND private.has_seat(match_id, (SELECT auth.uid()))));
ALTER POLICY "match_participant_select_network_shared" ON public.match_participant
  USING (status = 'joined' AND public.is_network_shared_match(match_id, (SELECT auth.uid())));
ALTER POLICY "match_participant_select_public_match" ON public.match_participant
  USING (status = 'joined' AND public.is_public_match(match_id));
ALTER POLICY "Anon users can view match participants" ON public.match_participant
  USING (status = 'joined' AND EXISTS (
    SELECT 1 FROM public.match m
     WHERE m.id = match_participant.match_id AND m.visibility = 'public' AND m.cancelled_at IS NULL));
DROP POLICY "match_participant_select_public_match_anon" ON public.match_participant;

-- No app erases a place: it changes the status, which keeps the trace.
DROP POLICY "match_participant_delete_self" ON public.match_participant;
DROP POLICY "match_participant_delete_creator" ON public.match_participant;

-- Absence, lateness and stars ---------------------------------------------------
-- Apps read their own row with every column, so the values move out of it.
CREATE TABLE public.match_player_review (
  participant_id uuid PRIMARY KEY REFERENCES public.match_participant(id) ON DELETE CASCADE,
  player_id uuid NOT NULL REFERENCES public.player(id) ON DELETE CASCADE,
  showed_up boolean,
  was_late boolean,
  star_rating smallint,
  aggregated_at timestamptz
);
COMMENT ON TABLE public.match_player_review IS
'What the others said about a player after a game. Written through match_participant, read by the server only.';
CREATE INDEX match_player_review_player_id_idx ON public.match_player_review (player_id);
ALTER TABLE public.match_player_review ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.match_player_review FROM anon, authenticated;
GRANT ALL ON public.match_player_review TO service_role;

INSERT INTO public.match_player_review (participant_id, player_id, showed_up, was_late, star_rating, aggregated_at)
SELECT id, player_id, showed_up, was_late, star_rating, aggregated_at
  FROM public.match_participant
 WHERE showed_up IS NOT NULL OR was_late IS NOT NULL OR star_rating IS NOT NULL OR aggregated_at IS NOT NULL;
UPDATE public.match_participant SET showed_up = NULL, was_late = NULL, star_rating = NULL, aggregated_at = NULL
 WHERE showed_up IS NOT NULL OR was_late IS NOT NULL OR star_rating IS NOT NULL OR aggregated_at IS NOT NULL;

CREATE FUNCTION public.match_participant_hide_review()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.match_player_review (participant_id, player_id, showed_up, was_late, star_rating, aggregated_at)
  VALUES (NEW.id, NEW.player_id, NEW.showed_up, NEW.was_late, NEW.star_rating, NEW.aggregated_at)
  ON CONFLICT (participant_id) DO UPDATE SET
    showed_up = EXCLUDED.showed_up, was_late = EXCLUDED.was_late,
    star_rating = EXCLUDED.star_rating, aggregated_at = EXCLUDED.aggregated_at;
  NEW.showed_up := NULL;
  NEW.was_late := NULL;
  NEW.star_rating := NULL;
  NEW.aggregated_at := NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.match_participant_hide_review() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER match_participant_hide_review
  BEFORE UPDATE OF showed_up, was_late, star_rating, aggregated_at ON public.match_participant
  FOR EACH ROW WHEN (NEW.showed_up IS NOT NULL OR NEW.was_late IS NOT NULL OR NEW.star_rating IS NOT NULL OR NEW.aggregated_at IS NOT NULL)
  EXECUTE FUNCTION public.match_participant_hide_review();

-- What a host changes in their game ----------------------------------------------
CREATE FUNCTION public.guard_match_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
DECLARE
  -- Everything the edit, cancel and repeat screens write.
  c_editable constant text[] := ARRAY[
    'match_date', 'start_time', 'end_time', 'timezone', 'format', 'player_expectation', 'duration',
    'custom_duration_minutes', 'location_type', 'facility_id', 'court_id', 'court_status', 'location_name',
    'location_address', 'custom_latitude', 'custom_longitude', 'is_court_free', 'cost_split_type', 'estimated_cost',
    'min_rating_score_id', 'preferred_opponent_gender', 'visibility', 'visible_in_groups', 'visible_in_communities',
    'join_mode', 'notes', 'host_edited_at', 'cancelled_at', 'recurrence_id'];
  c_ignored constant text[] := ARRAY['location', 'updated_at'];
  v_old jsonb := to_jsonb(OLD) - c_ignored;
  v_new jsonb := to_jsonb(NEW) - c_ignored;
BEGIN
  IF v_old = v_new THEN
    RETURN NEW;
  END IF;
  IF v_old - c_editable IS DISTINCT FROM v_new - c_editable THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  IF v_old - 'recurrence_id' IS DISTINCT FROM v_new - 'recurrence_id'
     AND (OLD.cancelled_at IS NOT NULL OR OLD.closed_at IS NOT NULL
          OR (OLD.match_date + OLD.start_time) AT TIME ZONE COALESCE(OLD.timezone, 'UTC') <= now()) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
  END IF;
  IF NEW.cancelled_at IS NOT NULL THEN
    NEW.cancelled_at := now();
  END IF;
  IF (NEW.match_date, NEW.start_time, NEW.timezone) IS DISTINCT FROM (OLD.match_date, OLD.start_time, OLD.timezone)
     AND (NEW.match_date + NEW.start_time) AT TIME ZONE COALESCE(NEW.timezone, 'UTC') <= now() THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
  END IF;
  IF NEW.format = 'singles' AND OLD.format IS DISTINCT FROM 'singles'
     AND (SELECT count(*) FROM public.match_participant WHERE match_id = NEW.id AND status = 'joined') > 2 THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'FORMAT_CHANGE_BLOCKED';
  END IF;
  -- As in the app, players already in the game must fit the new choice.
  IF NEW.preferred_opponent_gender IS NOT NULL
     AND NEW.preferred_opponent_gender IS DISTINCT FROM OLD.preferred_opponent_gender
     AND EXISTS (SELECT 1 FROM public.match_participant mp JOIN public.player p ON p.id = mp.player_id
                  WHERE mp.match_id = NEW.id AND mp.status = 'joined' AND NOT mp.is_host
                    AND p.gender IS NOT NULL AND p.gender <> NEW.preferred_opponent_gender) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'GENDER_CHANGE_BLOCKED';
  END IF;
  IF NEW.recurrence_id IS DISTINCT FROM OLD.recurrence_id AND NEW.recurrence_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.match_recurrence r WHERE r.id = NEW.recurrence_id AND r.created_by = OLD.created_by) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_match_write() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_match_write
  BEFORE UPDATE ON public.match
  FOR EACH ROW WHEN (private.is_client_write()) EXECUTE FUNCTION public.guard_match_write();

-- The app erases a game only to undo a logged one whose players could not be added.
CREATE FUNCTION private.may_undo_logged_game(p_match_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.match m
     WHERE m.id = p_match_id AND m.created_by = (SELECT auth.uid())
       AND m.closed_at IS NOT NULL AND m.created_at > now() - interval '1 hour'
       AND NOT EXISTS (SELECT 1 FROM public.match_participant mp WHERE mp.match_id = m.id AND mp.player_id <> m.created_by)
       AND NOT EXISTS (SELECT 1 FROM public.match_result mr WHERE mr.match_id = m.id)) $$;
REVOKE ALL ON FUNCTION private.may_undo_logged_game(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.may_undo_logged_game(uuid) TO authenticated, service_role;
ALTER POLICY "match_delete_creator" ON public.match
  USING (created_by = (SELECT auth.uid()) AND private.may_undo_logged_game(id));

-- Scores --------------------------------------------------------------------------
ALTER POLICY "Match participants can view results" ON public.match_result
  USING (public.is_match_participant(match_id, (SELECT auth.uid())) OR public.is_match_creator(match_id, (SELECT auth.uid())));

-- Logging a past game writes its score directly. Every other change goes through a function.
CREATE FUNCTION private.may_log_score(p_match_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.match m
     WHERE m.id = p_match_id AND m.created_by = (SELECT auth.uid()) AND m.cancelled_at IS NULL
       AND (m.closed_at IS NOT NULL
            OR (m.match_date + m.end_time + CASE WHEN m.end_time < m.start_time THEN interval '1 day' ELSE interval '0' END)
               AT TIME ZONE COALESCE(m.timezone, 'UTC') <= now())
       AND (SELECT count(*) FROM public.match_participant mp WHERE mp.match_id = m.id AND mp.status = 'joined')
           >= CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END) $$;
REVOKE ALL ON FUNCTION private.may_log_score(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.may_log_score(uuid) TO authenticated, service_role;
ALTER POLICY "Match creator can insert results" ON public.match_result
  WITH CHECK (submitted_by = (SELECT auth.uid()) AND private.may_log_score(match_id)
              AND is_verified IS NOT TRUE AND verified_at IS NULL AND confirmed_by IS NULL AND disputed IS NOT TRUE
              AND rebuttal_submitted_by IS NULL AND rebuttal_sets IS NULL AND rebuttal_winning_team IS NULL);
DROP POLICY "Match creator can update results" ON public.match_result;

ALTER POLICY "Anyone can view match sets" ON public.match_set TO authenticated
  USING (EXISTS (SELECT 1 FROM public.match_result mr WHERE mr.id = match_set.match_result_id));
ALTER POLICY "Anyone can view match sets" ON public.match_set RENAME TO "People who see a result see its sets";
ALTER POLICY "Match participants can insert match sets" ON public.match_set TO authenticated
  WITH CHECK (team1_score <= 99 AND team2_score <= 99
              AND EXISTS (SELECT 1 FROM public.match_result mr
                           WHERE mr.id = match_set.match_result_id AND mr.submitted_by = (SELECT auth.uid())
                             AND mr.is_verified IS NOT TRUE AND mr.disputed IS NOT TRUE AND mr.rebuttal_submitted_by IS NULL
                             AND private.may_log_score(mr.match_id)));
ALTER POLICY "Match participants can insert match sets" ON public.match_set RENAME TO "The author of a logged score adds its sets";
DROP POLICY "Match participants can update match sets" ON public.match_set;
DROP POLICY "Match participants can delete match sets" ON public.match_set;

-- Answers to a score are written by the score functions.
DROP POLICY "Players can insert their own confirmations" ON public.score_confirmation;

-- What the score sheet lets a player enter, and the winner it works out from the sets.
CREATE FUNCTION private.check_friendly_score(p_sets jsonb, p_winning_team integer)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $$
DECLARE
  v_diff integer;
  v_winner integer;
BEGIN
  IF jsonb_typeof(p_sets) IS DISTINCT FROM 'array' OR jsonb_array_length(p_sets) NOT BETWEEN 1 AND 5 THEN
    RAISE EXCEPTION 'sets must contain 1 to 5 elements';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_sets) AS e
              WHERE COALESCE((e ->> 'team1_score')::integer NOT BETWEEN 0 AND 99, true)
                 OR COALESCE((e ->> 'team2_score')::integer NOT BETWEEN 0 AND 99, true)) THEN
    RAISE EXCEPTION 'Set scores must be between 0 and 99';
  END IF;
  SELECT sum(sign((e ->> 'team1_score')::integer - (e ->> 'team2_score')::integer)) INTO v_diff
    FROM jsonb_array_elements(p_sets) AS e;
  v_winner := CASE WHEN v_diff > 0 THEN 1 WHEN v_diff < 0 THEN 2 END;
  IF p_winning_team IS DISTINCT FROM v_winner THEN
    RAISE EXCEPTION 'The winner does not fit the sets';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.check_friendly_score(jsonb, integer) FROM PUBLIC;

-- Feedback and reports: between people who were both in the game ---------------------
ALTER POLICY "match_feedback_insert" ON public.match_feedback
  WITH CHECK (reviewer_id = (SELECT auth.uid()) AND opponent_id <> reviewer_id
              AND private.has_seat(match_id, (SELECT auth.uid())) AND private.has_seat(match_id, opponent_id));
ALTER POLICY "match_report_insert" ON public.match_report
  WITH CHECK (reporter_id = (SELECT auth.uid()) AND reported_id <> reporter_id
              AND private.has_seat(match_id, (SELECT auth.uid())) AND private.has_seat(match_id, reported_id));

-- Functions: same bodies as before, with the checks above ------------------------------
CREATE OR REPLACE FUNCTION public.confirm_match_score(p_match_result_id uuid, p_player_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_mr match_result;
BEGIN
    -- The sweep-3 shape: enforced against a real JWT, but a definer-internal
    -- or server context (no auth.uid()) still passes, which
    -- rpc_caller_guards_sweep3_test asserts explicitly.
    IF auth.uid() IS NOT NULL AND p_player_id IS DISTINCT FROM auth.uid() THEN
        RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO v_mr FROM match_result WHERE id = p_match_result_id;
    IF v_mr.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'RESULT_NOT_FOUND';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM match_participant mp
         WHERE mp.match_id = v_mr.match_id AND mp.player_id = p_player_id
           AND mp.status = 'joined'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    IF v_mr.is_verified THEN
        RETURN true;   -- already stands; nothing to confirm
    END IF;

    -- Only the other side answers a score, and only while it is not contested.
    IF v_mr.submitted_by = p_player_id OR v_mr.disputed
       OR EXISTS (SELECT 1 FROM match_participant me
                    JOIN match_participant sub ON sub.match_id = me.match_id
                   WHERE me.match_id = v_mr.match_id AND me.player_id = p_player_id
                     AND sub.player_id = v_mr.submitted_by AND sub.team_number = me.team_number) THEN
        RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;

    UPDATE match_result
       SET is_verified = true, verified_at = now()
     WHERE id = p_match_result_id;
    RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.contest_match_result(p_match_id uuid)
 RETURNS match_result
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller uuid := auth.uid();
    v_mr     match_result;
    v_row    match_result;
    v_tm     uuid;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_mr FROM match_result WHERE match_id = p_match_id FOR UPDATE;
    IF v_mr.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'RESULT_NOT_FOUND';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM match_participant mp
         WHERE mp.match_id = p_match_id AND mp.player_id = v_caller
           AND mp.status = 'joined'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    -- The person who declared it cannot contest their own account of it.
    IF v_mr.submitted_by = v_caller THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'DECLARER_CANNOT_CONTEST';
    END IF;

    IF v_mr.confirmation_deadline IS NOT NULL AND now() > v_mr.confirmation_deadline THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CONTEST_WINDOW_CLOSED';
    END IF;

    SELECT tm.id INTO v_tm FROM tournament_matches tm WHERE tm.match_id = p_match_id;

    -- An unreadable window counts as closed: refusing a late contest costs one
    -- organizer message, reopening a played round costs the round.
    IF v_tm IS NOT NULL
       AND NOT COALESCE(public.lt_restore_window_open(v_tm), false) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PAIRING_ALREADY_ADVANCED';
    END IF;

    UPDATE match_result SET disputed = true WHERE id = v_mr.id RETURNING * INTO v_row;

    -- On a tournament pairing this is R0: the ladder stops and the organizer
    -- rules. Elsewhere the dispute flag alone is the record.
    IF v_tm IS NOT NULL THEN
        UPDATE tournament_matches
           SET status = 'disputed', version = version + 1, updated_at = now()
         WHERE id = v_tm;
        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        SELECT 'tournament_match', v_tm, 'result_contested', v_caller,
               jsonb_build_object('tournament_id', tm.tournament_id, 'match_id', p_match_id)
          FROM tournament_matches tm WHERE tm.id = v_tm;
    END IF;

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_pending_score_confirmations(p_player_id uuid)
 RETURNS TABLE(match_result_id uuid, match_id uuid, match_date date, sport_name text, sport_icon_url text, winning_team integer, team1_score integer, team2_score integer, submitted_by_id uuid, submitted_by_name text, submitted_by_avatar text, confirmation_deadline timestamp with time zone, opponent_name text, opponent_avatar text, player_team integer, network_id uuid, network_name text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT * FROM (
    SELECT DISTINCT ON (mr.id)
      mr.id as match_result_id,
      m.id as match_id,
      m.match_date as match_date,
      s.name::TEXT as sport_name,
      s.icon_url::TEXT as sport_icon_url,
      mr.winning_team,
      mr.team1_score,
      mr.team2_score,
      mr.submitted_by as submitted_by_id,
      COALESCE(sub_profile.display_name, sub_profile.first_name || ' ' || COALESCE(sub_profile.last_name, ''))::TEXT as submitted_by_name,
      sub_profile.profile_picture_url::TEXT as submitted_by_avatar,
      mr.confirmation_deadline,
      COALESCE(opp_profile.display_name, opp_profile.first_name || ' ' || COALESCE(opp_profile.last_name, ''))::TEXT as opponent_name,
      opp_profile.profile_picture_url::TEXT as opponent_avatar,
      my_part.team_number as player_team,
      mn.network_id,
      n.name::TEXT as network_name
    FROM match_result mr
    JOIN match m ON m.id = mr.match_id
    JOIN sport s ON s.id = m.sport_id
    JOIN match_participant my_part ON my_part.match_id = m.id AND my_part.player_id = p_player_id
      AND my_part.status = 'joined'
    -- Get submitter's team number to filter opponents only
    JOIN match_participant sub_part ON sub_part.match_id = m.id AND sub_part.player_id = mr.submitted_by
    LEFT JOIN player sub_player ON sub_player.id = mr.submitted_by
    LEFT JOIN profile sub_profile ON sub_profile.id = sub_player.id
    LEFT JOIN match_participant opp_part ON opp_part.match_id = m.id
      AND opp_part.player_id != p_player_id
      AND opp_part.player_id != mr.submitted_by
    LEFT JOIN player opp_player ON opp_player.id = opp_part.player_id
    LEFT JOIN profile opp_profile ON opp_profile.id = opp_player.id
    LEFT JOIN match_network mn ON mn.match_id = m.id
    LEFT JOIN network n ON n.id = mn.network_id
    WHERE
      mr.is_verified = FALSE
      AND mr.disputed = FALSE
      AND mr.submitted_by != p_player_id
      AND mr.rebuttal_submitted_by IS NULL
      AND mr.confirmation_deadline > NOW()
      -- Only show to opponents (different team than submitter)
      AND my_part.team_number != sub_part.team_number
      -- Exclude scores this player has already individually responded to
      AND NOT EXISTS (
        SELECT 1 FROM score_confirmation sc
        WHERE sc.match_result_id = mr.id AND sc.player_id = p_player_id
      )
    ORDER BY mr.id, mr.confirmation_deadline ASC
  ) sub
  ORDER BY confirmation_deadline ASC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.propose_rebuttal_score(p_match_result_id uuid, p_player_id uuid, p_winning_team integer, p_sets jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_match_id UUID;
  v_submitter_team INTEGER;
  v_player_team INTEGER;
  v_team1_wins INTEGER := 0;
  v_team2_wins INTEGER := 0;
  v_set JSONB;
  v_needs_swap BOOLEAN;
  v_mapped_sets JSONB;
  v_mapped_winning_team INTEGER;
BEGIN
  IF auth.uid() IS NOT NULL AND p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  -- Verify score exists and isn't already processed or rebutted
  SELECT mr.match_id INTO v_match_id
  FROM match_result mr
  WHERE mr.id = p_match_result_id
    AND mr.is_verified = FALSE
    AND mr.disputed = FALSE
    AND mr.rebuttal_submitted_by IS NULL;

  IF v_match_id IS NULL THEN
    RAISE EXCEPTION 'Score not found or already processed';
  END IF;

  -- Get submitter's team number
  SELECT mp.team_number INTO v_submitter_team
  FROM match_participant mp
  JOIN match_result mr ON mr.match_id = mp.match_id AND mr.id = p_match_result_id
  WHERE mp.match_id = v_match_id
    AND mp.player_id = mr.submitted_by
    AND mp.status = 'joined';

  -- Get rebutting player's team number
  SELECT mp.team_number INTO v_player_team
  FROM match_participant mp
  WHERE mp.match_id = v_match_id
    AND mp.player_id = p_player_id
    AND mp.status = 'joined';

  IF v_player_team IS NULL THEN
    RAISE EXCEPTION 'Player is not a participant of this match';
  END IF;

  -- Only opponents (different team) can propose a rebuttal
  IF v_player_team = v_submitter_team THEN
    RAISE EXCEPTION 'Only opponents can propose a rebuttal score';
  END IF;

  PERFORM private.check_friendly_score(p_sets, p_winning_team);

  -- The UI sends scores where team1 = "me" (rebuttal submitter).
  -- If the rebuttal submitter is on match team 2, we need to swap
  -- team1/team2 so that rebuttal_team1_score always means match team 1.
  v_needs_swap := (v_player_team = 2);

  -- Remap sets: swap team1_score/team2_score if submitter is team 2
  IF v_needs_swap THEN
    SELECT jsonb_agg(
      jsonb_build_object(
        'team1_score', (elem->>'team2_score')::INTEGER,
        'team2_score', (elem->>'team1_score')::INTEGER
      )
    ) INTO v_mapped_sets
    FROM jsonb_array_elements(p_sets) AS elem;
  ELSE
    v_mapped_sets := p_sets;
  END IF;

  -- Remap winning_team
  IF v_needs_swap AND p_winning_team IS NOT NULL THEN
    v_mapped_winning_team := CASE WHEN p_winning_team = 1 THEN 2 ELSE 1 END;
  ELSE
    v_mapped_winning_team := p_winning_team;
  END IF;

  -- Compute team scores from mapped sets
  FOR v_set IN SELECT * FROM jsonb_array_elements(v_mapped_sets)
  LOOP
    IF (v_set->>'team1_score')::INTEGER > (v_set->>'team2_score')::INTEGER THEN
      v_team1_wins := v_team1_wins + 1;
    ELSIF (v_set->>'team2_score')::INTEGER > (v_set->>'team1_score')::INTEGER THEN
      v_team2_wins := v_team2_wins + 1;
    END IF;
  END LOOP;

  -- Store rebuttal data (team1/team2 now refers to actual match teams)
  UPDATE match_result
  SET
    rebuttal_team1_score = v_team1_wins,
    rebuttal_team2_score = v_team2_wins,
    rebuttal_winning_team = v_mapped_winning_team,
    rebuttal_sets = v_mapped_sets,
    rebuttal_submitted_by = p_player_id,
    rebuttal_submitted_at = NOW(),
    rebuttal_deadline = NOW() + INTERVAL '24 hours'
  WHERE id = p_match_result_id;

  -- Record in score_confirmation table
  INSERT INTO score_confirmation (match_result_id, player_id, action)
  VALUES (p_match_result_id, p_player_id, 'rebuttal')
  ON CONFLICT (match_result_id, player_id) DO NOTHING;

  RETURN TRUE;
END;
$function$;

CREATE OR REPLACE FUNCTION public.submit_match_result_for_match(p_match_id uuid, p_submitted_by uuid, p_winning_team integer, p_sets jsonb, p_partner_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_player_id              UUID;
  v_is_participant         BOOLEAN;
  v_match_exists           BOOLEAN;
  v_has_result             BOOLEAN;
  v_match_cancelled        BOOLEAN;
  v_match_end_utc          TIMESTAMPTZ;
  v_match_ended            BOOLEAN;
  v_within_48h             BOOLEAN;
  v_set_count              INT;
  v_set_el                 JSONB;
  v_team1_total            INT := 0;
  v_team2_total            INT := 0;
  v_result_id              UUID;
  v_i                      INT;
  v_match_format           TEXT;
  v_joined_count           INT;
  v_partner_is_participant BOOLEAN;
BEGIN
  v_player_id := auth.uid();
  IF v_player_id IS NULL THEN
    RAISE EXCEPTION 'Not authenticated';
  END IF;

  IF v_player_id != p_submitted_by THEN
    RAISE EXCEPTION 'Cannot submit score on behalf of another player';
  END IF;

  SELECT EXISTS(
    SELECT 1 FROM match_participant mp
    WHERE mp.match_id = p_match_id
      AND mp.player_id = p_submitted_by
      AND mp.status = 'joined'
  ) INTO v_is_participant;
  IF NOT v_is_participant THEN
    RAISE EXCEPTION 'Player is not a joined participant of this match';
  END IF;

  SELECT EXISTS(SELECT 1 FROM match m WHERE m.id = p_match_id),
         COALESCE((SELECT m.cancelled_at IS NOT NULL FROM match m WHERE m.id = p_match_id), TRUE)
  INTO v_match_exists, v_match_cancelled;
  IF NOT v_match_exists OR v_match_cancelled THEN
    RAISE EXCEPTION 'Match not found or cancelled';
  END IF;

  SELECT EXISTS(SELECT 1 FROM match_result mr WHERE mr.match_id = p_match_id)
  INTO v_has_result;
  IF v_has_result THEN
    RAISE EXCEPTION 'Match already has a result';
  END IF;

  SELECT
    CASE
      WHEN m.timezone IS NOT NULL THEN
        CASE
          WHEN m.end_time < m.start_time THEN
            timezone(m.timezone, ((m.match_date + INTERVAL '1 day') + m.end_time)::timestamp)
          ELSE
            timezone(m.timezone, (m.match_date + m.end_time)::timestamp)
        END
      ELSE
        (m.match_date + m.end_time)::timestamptz
    END
  INTO v_match_end_utc
  FROM match m
  WHERE m.id = p_match_id;

  v_match_ended := v_match_end_utc < NOW();
  IF NOT v_match_ended THEN
    RAISE EXCEPTION 'Match has not ended yet';
  END IF;

  v_within_48h := v_match_end_utc > (NOW() - INTERVAL '48 hours');
  IF NOT v_within_48h THEN
    RAISE EXCEPTION 'Score can only be registered within 48 hours after match end';
  END IF;

  IF p_winning_team IS NOT NULL AND p_winning_team NOT IN (1, 2) THEN
    RAISE EXCEPTION 'winning_team must be 1, 2, or null';
  END IF;

  IF jsonb_typeof(p_sets) != 'array' THEN
    RAISE EXCEPTION 'sets must be a JSON array';
  END IF;
  v_set_count := jsonb_array_length(p_sets);
  IF v_set_count < 1 OR v_set_count > 5 THEN
    RAISE EXCEPTION 'sets must contain 1 to 5 elements';
  END IF;

  FOR v_i IN 0..(v_set_count - 1) LOOP
    v_set_el := p_sets->v_i;
    IF jsonb_typeof(v_set_el) != 'object' THEN
      RAISE EXCEPTION 'Each set must be an object';
    END IF;
    IF NOT (v_set_el ? 'team1_score' AND v_set_el ? 'team2_score') THEN
      RAISE EXCEPTION 'Each set must have team1_score and team2_score';
    END IF;
    IF (v_set_el->>'team1_score')::INT IS NULL OR (v_set_el->>'team1_score')::INT < 0 OR
       (v_set_el->>'team2_score')::INT IS NULL OR (v_set_el->>'team2_score')::INT < 0 THEN
      RAISE EXCEPTION 'Set scores must be non-negative integers';
    END IF;
    IF (v_set_el->>'team1_score')::INT > (v_set_el->>'team2_score')::INT THEN
      v_team1_total := v_team1_total + 1;
    ELSIF (v_set_el->>'team2_score')::INT > (v_set_el->>'team1_score')::INT THEN
      v_team2_total := v_team2_total + 1;
    END IF;
  END LOOP;

  PERFORM private.check_friendly_score(p_sets, p_winning_team);

  SELECT m.format INTO v_match_format FROM match m WHERE m.id = p_match_id;

  SELECT COUNT(*) INTO v_joined_count
  FROM match_participant mp
  WHERE mp.match_id = p_match_id AND mp.status = 'joined';

  IF v_joined_count < (CASE WHEN v_match_format = 'doubles' THEN 4 ELSE 2 END) THEN
    RAISE EXCEPTION 'A score needs a full game';
  END IF;

  IF v_match_format = 'singles' THEN
    UPDATE match_participant
       SET team_number = 1
     WHERE match_id = p_match_id AND player_id = p_submitted_by AND status = 'joined';

    UPDATE match_participant
       SET team_number = 2
     WHERE match_id = p_match_id AND player_id != p_submitted_by AND status = 'joined';

  ELSIF v_match_format = 'doubles' THEN
    IF p_partner_id IS NULL THEN
      RAISE EXCEPTION 'p_partner_id is required for doubles matches';
    END IF;

    SELECT EXISTS(
      SELECT 1 FROM match_participant mp
      WHERE mp.match_id = p_match_id
        AND mp.player_id = p_partner_id
        AND mp.player_id != p_submitted_by
        AND mp.status = 'joined'
    ) INTO v_partner_is_participant;

    IF NOT v_partner_is_participant THEN
      RAISE EXCEPTION 'Partner is not a valid joined participant of this match';
    END IF;

    UPDATE match_participant
       SET team_number = 1
     WHERE match_id = p_match_id
       AND player_id IN (p_submitted_by, p_partner_id)
       AND status = 'joined';

    UPDATE match_participant
       SET team_number = 2
     WHERE match_id = p_match_id
       AND player_id NOT IN (p_submitted_by, p_partner_id)
       AND status = 'joined';
  END IF;

  INSERT INTO match_result (
    match_id, winning_team, team1_score, team2_score,
    is_verified, submitted_by, confirmation_deadline
  )
  VALUES (
    -- One-way registration: the declared score is authoritative the moment it
    -- is entered, and the deadline below is the CONTEST window, sized by
    -- whether anything downstream waits on this game.
    p_match_id, p_winning_team, v_team1_total, v_team2_total,
    TRUE, p_submitted_by, NOW() + public.lt_contest_window(p_match_id)
  )
  RETURNING id INTO v_result_id;

  FOR v_i IN 0..(v_set_count - 1) LOOP
    v_set_el := p_sets->v_i;
    INSERT INTO match_set (match_result_id, set_number, team1_score, team2_score)
    VALUES (
      v_result_id, v_i + 1,
      (v_set_el->>'team1_score')::INT,
      (v_set_el->>'team2_score')::INT
    );
  END LOOP;

  -- The other side has to KNOW a result exists, or the contest window closes
  -- on someone who was never told.
  PERFORM public.notify_match_result_declared(v_result_id);

  RETURN v_result_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.review_prompt_eligibility()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_player      uuid := auth.uid();
    v_prompts     integer;
    v_last_shown  timestamptz;
    v_feedbacks   integer;
    v_open_ticket boolean;
    v_bad_recent  boolean;
BEGIN
    IF v_player IS NULL THEN
        RETURN jsonb_build_object('eligible', false, 'reason', 'not_authenticated');
    END IF;

    SELECT count(*), max(shown_at)
      INTO v_prompts, v_last_shown
      FROM player_review_prompt
     WHERE player_id = v_player
       AND shown_at >= now() - interval '365 days';

    IF v_prompts >= 2 THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'throttled_year',
            'prompts_in_window', v_prompts
        );
    END IF;

    IF v_last_shown IS NOT NULL AND v_last_shown >= now() - interval '90 days' THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'throttled_recent',
            'prompts_in_window', v_prompts
        );
    END IF;

    SELECT count(DISTINCT mf.match_id)
      INTO v_feedbacks
      FROM match_feedback mf
     WHERE mf.reviewer_id = v_player;

    IF v_feedbacks < 3 THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'not_enough_feedback',
            'feedbacks_submitted', v_feedbacks
        );
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM feedback f
         WHERE f.player_id = v_player
           AND f.status IN ('new', 'reviewed', 'in_progress')
    ) INTO v_open_ticket;

    IF v_open_ticket THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'open_feedback',
            'feedbacks_submitted', v_feedbacks
        );
    END IF;

    SELECT EXISTS (
        SELECT 1
          FROM match_participant mp
          JOIN match m ON m.id = mp.match_id
         WHERE mp.player_id = v_player
           AND m.match_date >= (current_date - 14)
           AND (
                EXISTS (
                    SELECT 1 FROM match_outcome_answer moa
                     WHERE moa.participant_id = mp.id
                       AND moa.outcome IN ('mutual_cancel', 'opponent_no_show')
                )
             OR EXISTS (
                    SELECT 1 FROM match_player_review r
                     WHERE r.participant_id = mp.id AND r.showed_up IS FALSE
                )
             OR m.cancelled_at IS NOT NULL
           )
        UNION ALL
        SELECT 1
          FROM match_result mr
          JOIN match_participant mp ON mp.match_id = mr.match_id
         WHERE mp.player_id = v_player
           AND mr.disputed IS TRUE
           AND mr.updated_at >= now() - interval '14 days'
    ) INTO v_bad_recent;

    IF v_bad_recent THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'recent_bad_experience',
            'feedbacks_submitted', v_feedbacks
        );
    END IF;

    RETURN jsonb_build_object(
        'eligible', true,
        'reason', 'ok',
        'feedbacks_submitted', v_feedbacks,
        'prompts_in_window', v_prompts
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_quality_analytics(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, sport_id uuid, sport_name text, is_auto_generated boolean, matches_created bigint, matches_filled bigint, matches_all_checked_in bigint, matches_all_feedback bigint, matches_played bigint, matches_quality bigint, matches_cancelled bigint, matches_mutual_cancel bigint, matches_fell_through bigint, matches_pending bigint, played_no_show bigint, played_late bigint, played_low_rating bigint, played_reported bigint, played_incomplete bigint, rating_sum bigint, rating_count bigint, feedback_expected bigint, feedback_present bigint, feedback_checked_in bigint, feedback_rated bigint, feedback_done bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin_right('analytics.read');
  RETURN QUERY
  WITH joined AS (
    SELECT
      mp.match_id,
      COUNT(*)                                                       AS joined_count,
      COUNT(*) FILTER (WHERE rv.showed_up IS TRUE)                   AS present_count,
      COUNT(*) FILTER (WHERE rv.showed_up IS FALSE)                  AS noshow_count,
      COUNT(*) FILTER (WHERE rv.showed_up IS NULL)                   AS unknown_count,
      COUNT(*) FILTER (WHERE rv.was_late IS TRUE)                    AS late_count,
      COUNT(*) FILTER (WHERE rv.showed_up IS NOT NULL)               AS feedback_count,
      COUNT(*) FILTER (WHERE mp.checked_in_at IS NOT NULL)           AS checked_in_count,
      COUNT(*) FILTER (WHERE mp.feedback_completed IS TRUE)          AS feedback_done_count,
      COUNT(*) FILTER (WHERE rv.star_rating IS NOT NULL)             AS rating_count,
      COALESCE(SUM(rv.star_rating) FILTER (WHERE rv.star_rating IS NOT NULL), 0) AS rating_sum,
      AVG(rv.star_rating) FILTER (WHERE rv.star_rating IS NOT NULL)  AS avg_rating
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    LEFT JOIN match_player_review rv ON rv.participant_id = mp.id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
      AND mp.status = 'joined'
    GROUP BY mp.match_id
  ),
  reports AS (
    SELECT mr.match_id, COUNT(*) AS report_count
    FROM match_report mr
    INNER JOIN match m ON m.id = mr.match_id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
    GROUP BY mr.match_id
  ),
  per_match AS (
    SELECT
      m.match_date                                  AS date,
      m.sport_id,
      s.display_name::text                          AS sport_name,
      COALESCE(m.is_auto_generated, false)          AS is_auto_generated,
      COALESCE(j.joined_count, 0)                   AS jc,
      COALESCE(j.present_count, 0)                  AS pc,
      COALESCE(j.noshow_count, 0)                   AS nsc,
      COALESCE(j.unknown_count, 0)                  AS unk,
      COALESCE(j.late_count, 0)                     AS lc,
      COALESCE(j.feedback_count, 0)                 AS fbc,
      COALESCE(j.checked_in_count, 0)               AS cic,
      COALESCE(j.feedback_done_count, 0)            AS fdc,
      COALESCE(j.rating_count, 0)                   AS rc,
      COALESCE(j.rating_sum, 0)                     AS rs,
      j.avg_rating,
      COALESCE(r.report_count, 0)                   AS rep,
      (m.cancelled_at IS NOT NULL)                  AS is_cancelled,
      (m.closed_at IS NOT NULL)                     AS is_closed,
      (m.mutually_cancelled IS TRUE)                AS is_mutual,
      COALESCE(j.joined_count, 0) >= CASE m.format WHEN 'doubles' THEN 4 ELSE 2 END AS is_filled
    FROM match m
    INNER JOIN sport s ON s.id = m.sport_id
    LEFT JOIN joined j  ON j.match_id = m.id
    LEFT JOIN reports r ON r.match_id = m.id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
  ),
  flagged AS (
    SELECT
      pm.*,
      -- Single, mutually-exclusive lifecycle outcome (precedence top-to-bottom),
      -- so the buckets partition `created` exactly. Played requires is_filled so it
      -- stays a subset of Filled; any other closed match falls to fell_through.
      CASE
        WHEN pm.is_mutual                                     THEN 'mutual'
        WHEN pm.is_cancelled                                  THEN 'cancelled'
        WHEN pm.is_closed AND pm.is_filled AND pm.pc >= 2     THEN 'played'
        WHEN pm.is_closed                                     THEN 'fell_through'
        ELSE 'pending'  -- not cancelled, not yet closed (closure window not elapsed)
      END                                                                       AS outcome,
      -- Strict quality gates (only meaningful when outcome = 'played').
      (pm.nsc = 0 AND pm.unk = 0)                                                AS gate_attendance,
      (pm.lc = 0)                                                                AS gate_punctual,
      (pm.rc > 0 AND pm.avg_rating >= 4)                                         AS gate_rated,
      (pm.rep = 0)                                                               AS gate_clean
    FROM per_match pm
  )
  SELECT
    f.date,
    f.sport_id,
    f.sport_name,
    f.is_auto_generated,
    COUNT(*)                                                              AS matches_created,
    COUNT(*) FILTER (WHERE f.is_filled)                                   AS matches_filled,
    -- Confirmation milestones over filled matches (is_filled implies jc >= 2).
    COUNT(*) FILTER (WHERE f.is_filled AND f.cic = f.jc)                  AS matches_all_checked_in,
    COUNT(*) FILTER (WHERE f.is_filled AND f.fdc = f.jc)                  AS matches_all_feedback,
    COUNT(*) FILTER (WHERE f.outcome = 'played')                          AS matches_played,
    COUNT(*) FILTER (
      WHERE f.outcome = 'played' AND f.gate_attendance AND f.gate_punctual
        AND f.gate_rated AND f.gate_clean
    )                                                                     AS matches_quality,
    COUNT(*) FILTER (WHERE f.outcome = 'cancelled')                       AS matches_cancelled,
    COUNT(*) FILTER (WHERE f.outcome = 'mutual')                          AS matches_mutual_cancel,
    COUNT(*) FILTER (WHERE f.outcome = 'fell_through')                    AS matches_fell_through,
    COUNT(*) FILTER (WHERE f.outcome = 'pending')                         AS matches_pending,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.nsc > 0)                     AS played_no_show,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.lc > 0)                      AS played_late,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.rc > 0 AND f.avg_rating < 4) AS played_low_rating,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.rep > 0)                     AS played_reported,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND (f.unk > 0 OR f.rc = 0))       AS played_incomplete,
    COALESCE(SUM(f.rs) FILTER (WHERE f.outcome = 'played'), 0)::bigint    AS rating_sum,
    COALESCE(SUM(f.rc) FILTER (WHERE f.outcome = 'played'), 0)::bigint    AS rating_count,
    COALESCE(SUM(f.jc)  FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_expected,
    COALESCE(SUM(f.fbc) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_present,
    COALESCE(SUM(f.cic) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_checked_in,
    COALESCE(SUM(f.rc)  FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_rated,
    COALESCE(SUM(f.fdc) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_done
  FROM flagged f
  GROUP BY f.date, f.sport_id, f.sport_name, f.is_auto_generated
  ORDER BY f.date, f.sport_name;
END;
$function$;

CREATE OR REPLACE FUNCTION private.client_may_notify(p_recipient uuid, p_type text, p_target uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT auth.uid() IS NOT NULL AND p_recipient IS NOT NULL AND (
    p_recipient = auth.uid()
    OR (
      p_type IN (
        'match_invitation', 'reminder', 'match_join_request', 'match_join_accepted',
        'match_join_rejected', 'match_player_joined', 'match_cancelled', 'match_updated',
        'match_starting_soon', 'player_kicked', 'player_left', 'feedback_request',
        'feedback_reminder', 'score_confirmation', 'match_spot_opened', 'match_time_suggested',
        'match_time_suggestion_accepted', 'match_time_suggestion_declined'
      )
      AND EXISTS (
        SELECT 1 FROM public.match m
        WHERE m.id = p_target
          AND (m.created_by = auth.uid() OR EXISTS (
                SELECT 1 FROM public.match_participant mp
                WHERE mp.match_id = m.id AND mp.player_id = auth.uid()
                  AND (mp.status IN ('joined', 'pending', 'requested', 'waitlisted')
                       -- The app tells the others right after leaving.
                       OR (mp.status = 'left' AND p_type IN ('player_left', 'match_spot_opened')
                           AND mp.updated_at > now() - interval '10 minutes'))))
          AND (m.created_by = p_recipient OR EXISTS (
                SELECT 1 FROM public.match_participant mp
                WHERE mp.match_id = m.id AND mp.player_id = p_recipient))
      )
    )
    OR (
      p_type IN ('reference_request_received', 'reference_request_accepted',
                 'reference_request_declined', 'reference_request_dismissed')
      AND (
        EXISTS (SELECT 1 FROM public.rating_reference_request r
                WHERE r.id = p_target
                  AND auth.uid() IN (r.requester_id, r.referee_id)
                  AND p_recipient IN (r.requester_id, r.referee_id))
        OR EXISTS (SELECT 1 FROM public.reference_request r
                   WHERE r.id = p_target
                     AND auth.uid() IN (r.requester_id, r.referee_id)
                     AND p_recipient IN (r.requester_id, r.referee_id))
      )
    )
    OR (
      p_type IN ('booking_created', 'booking_modified', 'booking_confirmed', 'booking_reminder',
                 'booking_cancelled_by_player', 'booking_cancelled_by_org')
      AND EXISTS (
        SELECT 1 FROM public.booking b
        WHERE b.id = p_target
          AND (b.player_id = auth.uid() OR EXISTS (
                SELECT 1 FROM public.organization_member om
                WHERE om.organization_id = b.organization_id
                  AND om.user_id = auth.uid() AND om.left_at IS NULL))
          AND (b.player_id = p_recipient OR EXISTS (
                SELECT 1 FROM public.organization_member om
                WHERE om.organization_id = b.organization_id
                  AND om.user_id = p_recipient AND om.left_at IS NULL))
      )
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.guard_match_participant_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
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
      IF OLD.status NOT IN ('joined', 'pending', 'requested', 'waitlisted') THEN
        NEW.updated_at := OLD.updated_at;
      END IF;
      RETURN NEW;
    END IF;
    NEW.updated_at := now();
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
      -- A place in a game that is over stays, with what it counts for.
      IF v_old = 'joined' AND v_game.ends_at < now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
      END IF;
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
    IF NEW.status IN ('refused', 'kicked', 'cancelled') AND NOT v_self AND TG_OP = 'UPDATE'
       AND NOT (v_old = 'joined' AND v_game.ends_at < now()) THEN
      RETURN NEW;
    END IF;
  END IF;

  RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
END;
$function$;

CREATE OR REPLACE FUNCTION public.create_casual_match(p_sport_id uuid, p_slot_start timestamp with time zone, p_player_ids uuid[], p_format match_format_enum DEFAULT 'singles'::match_format_enum, p_facility_id uuid DEFAULT NULL::uuid, p_duration_minutes integer DEFAULT 60, p_source_message_id uuid DEFAULT NULL::uuid, p_option_index integer DEFAULT NULL::integer, p_location_name text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_caller       uuid := auth.uid();
  v_match_id     uuid;
  v_existing     uuid;
  v_pid          uuid;
  v_tz           text;
  v_local_start  timestamp;
  v_conv_id      uuid;
  v_conv_tm_id   uuid;
  v_conv_sm_id   uuid;
  v_conv_match   uuid;
  v_place        text := nullif(btrim(coalesce(p_location_name, '')), '');
begin
  if v_caller is null then
    raise exception using errcode = 'P0001', message = 'NOT_AUTHENTICATED';
  end if;

  -- Idempotency: if this organizer card already produced a match, return it.
  if p_source_message_id is not null then
    perform 1 from public.message where id = p_source_message_id for update;
    select (metadata ->> 'created_match_id')::uuid into v_existing
    from public.message where id = p_source_message_id;
    if v_existing is not null then
      return v_existing;
    end if;
  end if;

  -- Seating someone needs their vote for this exact time, on a card of a chat
  -- everyone is in. lt_funnel_book_mutual_option checks its own agreement.
  if exists (select 1 from unnest(p_player_ids) as u(pid) where u.pid <> v_caller)
     and coalesce(current_setting('rallia.agreed_option', true), '') <> 'on'
     and not exists (
       select 1
         from public.message m
         join public.conversation_participant me on me.conversation_id = m.conversation_id and me.player_id = v_caller
        where m.id = p_source_message_id
          and m.message_type = 'match_organizer'
          and (m.metadata -> 'options' -> p_option_index ->> 'slot_start')::timestamptz = p_slot_start
          and not exists (
            select 1 from unnest(p_player_ids) as u(pid)
             where not exists (select 1 from public.match_time_vote v
                                where v.message_id = m.id and v.player_id = u.pid and v.option_index = p_option_index)
                or not exists (select 1 from public.conversation_participant cp
                                where cp.conversation_id = m.conversation_id and cp.player_id = u.pid))
     ) then
    raise exception using errcode = 'P0001', message = 'OPTION_NOT_AGREED';
  end if;

  -- Resolve the facility's local wall-clock from the absolute instant.
  if p_facility_id is not null then
    select f.timezone into v_tz from public.facility f where f.id = p_facility_id;
  end if;
  v_tz := coalesce(v_tz, public.player_timezone(v_caller));
  v_local_start := p_slot_start at time zone v_tz;

  insert into public.match (
    sport_id, created_by, match_date, start_time, end_time, timezone,
    format, facility_id, location_type, location_name,
    join_mode, visibility, visible_in_groups, visible_in_communities
  ) values (
    p_sport_id, v_caller,
    v_local_start::date, v_local_start::time,
    (v_local_start + make_interval(mins => coalesce(p_duration_minutes, 60)))::time,
    v_tz, p_format, p_facility_id,
    case when p_facility_id is not null then 'facility'::location_type_enum
         when v_place is not null       then 'custom'::location_type_enum
         else 'tbd'::location_type_enum end,
    case when p_facility_id is null then v_place else null end,
    'direct', 'private', false, false
  )
  returning id into v_match_id;

  -- If posted from a tournament ROUND chat or a league session PAIRING chat,
  -- make that chat THE match chat (set match_id BEFORE the opponent join below,
  -- so sync_match_chat_participant reuses it rather than creating a second
  -- conversation) and attach the new match to the bracket round / pairing.
  if p_source_message_id is not null then
    select m.conversation_id, c.tournament_match_id, c.session_match_id, c.match_id
      into v_conv_id, v_conv_tm_id, v_conv_sm_id, v_conv_match
    from public.message m
    join public.conversation c on c.id = m.conversation_id
    where m.id = p_source_message_id;

    if v_conv_match is null and (v_conv_tm_id is not null or v_conv_sm_id is not null) then
      update public.conversation set match_id = v_match_id, updated_at = now()
      where id = v_conv_id;

      if v_conv_tm_id is not null then
        perform public.tournament_attach_match_pre_play(v_conv_tm_id, v_match_id);
      else
        perform public.session_attach_match_pre_play(v_conv_sm_id, v_match_id);
      end if;
    end if;
  end if;

  -- Host (caller) is added by the create_host_participant trigger; add the rest.
  foreach v_pid in array coalesce(p_player_ids, array[]::uuid[]) loop
    if v_pid <> v_caller then
      -- Rebooking a cancelled official game links it only after this insert,
      -- so tell the block guard here. Both players must be in that chat.
      perform set_config('rallia.official_game',
        case when (v_conv_tm_id is not null or v_conv_sm_id is not null)
              and (select count(*) from public.conversation_participant cp
                    where cp.conversation_id = v_conv_id
                      and cp.player_id in (v_caller, v_pid)) = 2
             then 'on' else '' end, true);
      insert into public.match_participant (match_id, player_id, status)
      values (v_match_id, v_pid, 'joined')
      on conflict (match_id, player_id) do nothing;
    end if;
  end loop;
  perform set_config('rallia.official_game', '', true);

  -- Flip the organizer card to its "game created" state.
  if p_source_message_id is not null then
    update public.message
    set metadata = coalesce(metadata, '{}'::jsonb)
      || jsonb_build_object('created_match_id', v_match_id, 'confirmed_option_index', p_option_index)
    where id = p_source_message_id;
  end if;

  return v_match_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.lt_funnel_book_mutual_option(p_message_id uuid, p_option_index integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    c_window constant interval := interval '24 hours';

    v_caller    uuid := auth.uid();
    v_meta      jsonb;
    v_tm        tournament_matches;
    v_t         tournaments;
    v_option    jsonb;
    v_players   uuid[];
    v_n         int;
    v_match_id  uuid;
    v_slot      timestamptz;
    v_rows      jsonb;
    v_caller_reg uuid;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT m.metadata INTO v_meta
      FROM message m
     WHERE m.id = p_message_id AND m.message_type = 'match_organizer';
    IF v_meta IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_NOT_FOUND';
    END IF;

    SELECT * INTO v_tm FROM tournament_matches
     WHERE id = (v_meta ->> 'tournament_match_id')::uuid
     FOR UPDATE;
    IF v_tm.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PAIRING_CARD';
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;
    -- One tap is a funnel rule: it rests on both sides having declared
    -- themselves free inside the phase. Off the funnel the card keeps thumbs.
    IF NOT COALESCE(v_t.scheduling_funnel_enabled, false) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'FUNNEL_NOT_ENABLED';
    END IF;

    SELECT array_agg(DISTINCT u.uid) INTO v_players
      FROM tournament_registrations r
      CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) AS u(uid)
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id);
    v_n := COALESCE(array_length(v_players, 1), 0);

    IF NOT (v_caller = ANY (v_players)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    SELECT r.id INTO v_caller_reg
      FROM tournament_registrations r
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
       AND (r.user_id = v_caller OR r.partner_user_id = v_caller)
     LIMIT 1;

    IF v_tm.match_id IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_BOOKED';
    END IF;

    v_option := v_meta -> 'options' -> p_option_index;
    IF v_option IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTION_NOT_FOUND';
    END IF;

    -- The whole justification for skipping the vote: EVERY side is free here.
    -- A one-sided or custom option has to keep its two thumbs.
    IF COALESCE((v_option ->> 'free_count')::int, 0) < v_n THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTION_NOT_MUTUAL';
    END IF;

    v_slot := (v_option ->> 'slot_start')::timestamptz;

    -- Principle 7: nothing is bookable past the deadline that will judge it.
    IF v_slot >= COALESCE(public.lt_effective_match_deadline(v_tm), 'infinity'::timestamptz) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SLOT_PAST_DEADLINE';
    END IF;

    -- create_casual_match keys idempotency on the card's created_match_id and
    -- stamps it, so a double tap returns the same game rather than a second one.
    PERFORM set_config('rallia.agreed_option', 'on', true);
    v_match_id := public.create_casual_match(
        p_sport_id        => v_t.sport_id,
        p_slot_start      => v_slot,
        p_player_ids      => v_players,
        p_format          => CASE WHEN v_t.entry_format = 'singles'
                                  THEN 'singles' ELSE 'doubles' END::match_format_enum,
        p_facility_id     => NULLIF(v_option ->> 'facility_id', '')::uuid,
        p_duration_minutes=> 60,
        p_source_message_id => p_message_id,
        p_option_index    => p_option_index,
        p_location_name   => v_option ->> 'facility_name'
    );
    PERFORM set_config('rallia.agreed_option', '', true);

    -- create_casual_match already attaches when the card lives in a round chat
    -- (it reads the conversation's tournament_match_id), so attaching again
    -- would raise ALREADY_LINKED on exactly the real path. Re-read and only
    -- attach when nothing did it for us.
    SELECT * INTO v_tm FROM tournament_matches WHERE id = v_tm.id;
    IF v_tm.match_id IS NULL THEN
        PERFORM public.tournament_attach_match_pre_play(v_tm.id, v_match_id);
    ELSIF v_tm.match_id <> v_match_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_BOOKED';
    END IF;

    -- The window may never outlive the clock that will judge the pairing: a
    -- booking made three hours before the deadline would otherwise still read
    -- as "not firm" at the moment R3' asks (principle 7 again).
    INSERT INTO lt_pairing_booking
        (tournament_match_id, match_id, booked_by, booked_at, tentative_until)
    VALUES (v_tm.id, v_match_id, v_caller, now(),
            LEAST(now() + c_window,
                  COALESCE(public.lt_effective_match_deadline(v_tm), now() + c_window)))
    ON CONFLICT (tournament_match_id) DO UPDATE
        SET match_id        = EXCLUDED.match_id,
            booked_by       = EXCLUDED.booked_by,
            booked_at       = EXCLUDED.booked_at,
            tentative_until = EXCLUDED.tentative_until,
            accepted_at     = NULL,
            accepted_by     = NULL;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('tournament_match', v_tm.id, 'funnel_booked', v_caller,
            jsonb_build_object('tournament_id', v_tm.tournament_id,
                               'match_id', v_match_id,
                               'slot_start', v_slot,
                               'option_index', p_option_index));

    -- The other side has to be told: the 24 h window is their say, and it is
    -- already running.
    SELECT jsonb_agg(jsonb_build_object(
        'user_id',   u.uid,
        'type',      'tournament_match_ready',
        'target_id', v_tm.tournament_id,
        'title',     CASE WHEN public.lt_user_is_fr(u.uid)
                       THEN 'Partie proposee' ELSE 'Game proposed' END,
        'body',      CASE WHEN public.lt_user_is_fr(u.uid)
                       THEN v_t.name || ' : ' || COALESCE(public.lt_registration_display_name(v_caller_reg), 'Un joueur')
                            || ' a cree votre partie. Confirme, ou propose un autre moment.'
                       ELSE v_t.name || ': ' || COALESCE(public.lt_registration_display_name(v_caller_reg), 'A player')
                            || ' created your game. Confirm it, or propose another time.'
                     END,
        'payload',   jsonb_build_object('tournamentId', v_tm.tournament_id,
                                        'tournamentMatchId', v_tm.id,
                                        'matchId', v_match_id),
        'priority',  'high'
    )) INTO v_rows
    FROM (SELECT unnest(v_players) AS uid) u
    WHERE u.uid <> v_caller;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;

    RETURN v_match_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.guard_message_identity()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF private.is_client_write()
     AND (NEW.conversation_id IS DISTINCT FROM OLD.conversation_id
       OR NEW.sender_id IS DISTINCT FROM OLD.sender_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.message_type IS DISTINCT FROM OLD.message_type
       OR NEW.metadata IS DISTINCT FROM OLD.metadata) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$function$;
