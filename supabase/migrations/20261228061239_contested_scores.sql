-- Contested scores reach every organizer, and a score entered without a planned
-- game can be contested too. A contested result waits for an organizer's decision.

-- ------------------------------------------------------------ who decides
CREATE FUNCTION private.lt_event_organizers(p_tournament_id uuid, p_league_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT t.organizer_id FROM public.tournaments t WHERE t.id = p_tournament_id AND t.organizer_id IS NOT NULL
    UNION
    SELECT c.user_id FROM public.tournament_co_organizers c WHERE c.tournament_id = p_tournament_id
    UNION
    SELECT l.organizer_id FROM public.leagues l WHERE l.id = p_league_id AND l.organizer_id IS NOT NULL
    UNION
    SELECT m.user_id FROM public.league_members m
     WHERE m.league_id = p_league_id AND m.role = 'co_organizer' AND m.status = 'active';
$function$;

-- An organizer can still change a result: same rule as tournament_override_score.
CREATE FUNCTION private.tournament_match_decidable(p_tournament_match_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT COALESCE((
        SELECT t.status = 'in_progress'
               OR (t.status = 'completed' AND now() < t.completed_at + interval '24 hours')
          FROM public.tournament_matches tm
          JOIN public.tournaments t ON t.id = tm.tournament_id
         WHERE tm.id = p_tournament_match_id), false);
$function$;

CREATE FUNCTION private.lt_notify_score_contested(p_tournament_match_id uuid, p_session_match_id uuid, p_by uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_type    text;
    v_target  uuid;
    v_event   text;
    v_side_a  text;
    v_side_b  text;
    v_score   text;
    v_payload jsonb;
    v_rows    jsonb;
    v_by      text;
    v_tour    uuid;
    v_league  uuid;
BEGIN
    IF p_tournament_match_id IS NOT NULL THEN
        SELECT 'tournament_dispute_escalated', t.id, t.id, t.name,
               public.lt_registration_display_name(tm.player1_registration_id),
               public.lt_registration_display_name(tm.player2_registration_id), tm.score,
               jsonb_build_object('tournamentId', t.id, 'tournamentName', t.name,
                                  'tournamentMatchId', tm.id, 'contestedBy', p_by)
          INTO v_type, v_target, v_tour, v_event, v_side_a, v_side_b, v_score, v_payload
          FROM public.tournament_matches tm
          JOIN public.tournaments t ON t.id = tm.tournament_id
         WHERE tm.id = p_tournament_match_id;
    ELSE
        SELECT 'session_score_contested', s.id, l.id, l.name || ', ' || s.name,
               (SELECT string_agg(trim(p.first_name || ' ' || coalesce(p.last_name, '')), ' & ')
                  FROM public.profile p WHERE p.id = ANY (sm.team_a_user_ids)),
               (SELECT string_agg(trim(p.first_name || ' ' || coalesce(p.last_name, '')), ' & ')
                  FROM public.profile p WHERE p.id = ANY (sm.team_b_user_ids)), sm.score,
               jsonb_build_object('entityKind', 'session', 'leagueId', l.id, 'seasonId', se.id,
                                  'sessionId', s.id, 'sessionName', s.name,
                                  'sessionMatchId', sm.id, 'contestedBy', p_by)
          INTO v_type, v_target, v_league, v_event, v_side_a, v_side_b, v_score, v_payload
          FROM public.session_matches sm
          JOIN public.sessions s ON s.id = sm.session_id
          JOIN public.seasons se ON se.id = s.season_id
          JOIN public.leagues l ON l.id = se.league_id
         WHERE sm.id = p_session_match_id;
    END IF;

    SELECT nullif(trim(first_name), '') INTO v_by FROM public.profile WHERE id = p_by;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', o.uid,
        'type', v_type,
        'target_id', v_target,
        'title', CASE WHEN o.fr THEN 'Score contesté' ELSE 'Score contested' END,
        'body', CASE WHEN o.fr
            THEN v_event || ' : ' || coalesce(v_by, 'un joueur') || ' conteste le score de la partie '
                 || coalesce(v_side_a, '?') || ' contre ' || coalesce(v_side_b, '?')
                 || coalesce(' (' || nullif(v_score, '') || ')', '') || '. C''est à toi de trancher.'
            ELSE v_event || ': ' || coalesce(v_by, 'a player') || ' contests the score of '
                 || coalesce(v_side_a, '?') || ' vs ' || coalesce(v_side_b, '?')
                 || coalesce(' (' || nullif(v_score, '') || ')', '') || '. The decision is yours.' END,
        'payload', v_payload,
        'priority', 'high'
    ))
    INTO v_rows
    FROM (SELECT uid, public.lt_user_is_fr(uid) AS fr
            FROM private.lt_event_organizers(v_tour, v_league) AS uid
           WHERE uid IS DISTINCT FROM p_by) o;

    IF v_rows IS NOT NULL THEN
        PERFORM public.insert_notifications(v_rows);
    END IF;
END;
$function$;

-- Same state as a contested tournament game. Standings leave the game out until it is decided.
CREATE FUNCTION private.session_match_dispute(p_session_match_id uuid, p_by uuid)
 RETURNS public.session_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_row    public.session_matches;
    v_season uuid;
BEGIN
    UPDATE public.session_matches
       SET status = 'disputed', version = version + 1, updated_at = now()
     WHERE id = p_session_match_id
    RETURNING * INTO v_row;

    INSERT INTO public.leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('session_match', v_row.id, 'result_contested', p_by,
            jsonb_build_object('session_id', v_row.session_id, 'score', v_row.score));

    SELECT season_id INTO v_season FROM public.sessions WHERE id = v_row.session_id;
    PERFORM public.recalc_season_ranking(v_season);
    PERFORM private.lt_notify_score_contested(NULL, v_row.id, p_by);
    RETURN v_row;
END;
$function$;

-- ------------------------------------------------------------ scores entered without a planned game
-- Why this player cannot contest this score, or NULL when they can. The windows are
-- those of lt_contest_window: 12 hours in a tournament, 48 in a league.
CREATE FUNCTION private.lt_score_contest_refusal(p_scope public.audit_scope, p_id uuid, p_user uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_players  uuid[];
    v_status   text;
    v_game     uuid;
    v_closes   timestamptz;
    v_open     boolean;
    v_advanced boolean := false;
    v_actor    uuid;
BEGIN
    IF p_scope = 'tournament_match' THEN
        SELECT (SELECT array_agg(u) FROM public.tournament_registrations r
                  CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) u
                 WHERE r.id IN (tm.player1_registration_id, tm.player2_registration_id)),
               tm.status::text, tm.match_id, tm.played_at + interval '12 hours',
               private.tournament_match_decidable(tm.id),
               NOT COALESCE(public.lt_restore_window_open(tm.id), false)
          INTO v_players, v_status, v_game, v_closes, v_open, v_advanced
          FROM public.tournament_matches tm WHERE tm.id = p_id;
    ELSE
        SELECT sm.team_a_user_ids || sm.team_b_user_ids,
               sm.status::text, sm.match_id, sm.played_at + interval '48 hours',
               s.status IN ('published', 'in_progress', 'completed') AND se.status = 'open'
          INTO v_players, v_status, v_game, v_closes, v_open
          FROM public.session_matches sm
          JOIN public.sessions s ON s.id = sm.session_id
          JOIN public.seasons se ON se.id = s.season_id
         WHERE sm.id = p_id;
    END IF;

    IF p_user IS NULL OR v_players IS NULL OR NOT (p_user = ANY (v_players)) THEN
        RETURN 'NOT_A_PARTICIPANT';
    END IF;
    -- A planned game is contested from the game itself.
    IF v_game IS NOT NULL OR v_status <> 'completed' THEN
        RETURN 'NOT_CONTESTABLE';
    END IF;

    SELECT a.actor_id INTO v_actor
      FROM public.leagues_tournaments_audit a
     WHERE a.scope = p_scope AND a.entity_id = p_id
       AND a.action IN ('player_record_score', 'override_score')
     ORDER BY a.occurred_at DESC LIMIT 1;
    IF v_actor = p_user THEN
        RETURN 'DECLARER_CANNOT_CONTEST';
    END IF;
    -- An organizer's result, or one already contested and decided, is final.
    IF v_actor IS NULL OR NOT (v_actor = ANY (v_players)) OR EXISTS (
        SELECT 1 FROM public.leagues_tournaments_audit a
         WHERE a.scope = p_scope AND a.entity_id = p_id AND a.action = 'result_contested') THEN
        RETURN 'ORGANIZER_DECISION';
    END IF;
    IF v_advanced THEN
        RETURN 'PAIRING_ALREADY_ADVANCED';
    END IF;
    IF v_closes IS NULL OR now() > v_closes OR NOT v_open THEN
        RETURN 'CONTEST_WINDOW_CLOSED';
    END IF;
    RETURN NULL;
END;
$function$;

CREATE FUNCTION public.tournament_contest_score(p_tournament_match_id uuid)
 RETURNS public.tournament_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller  uuid := auth.uid();
    v_refusal text;
    v_row     tournament_matches;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;
    PERFORM 1 FROM tournament_matches WHERE id = p_tournament_match_id FOR UPDATE;
    v_refusal := private.lt_score_contest_refusal('tournament_match', p_tournament_match_id, v_caller);
    IF v_refusal IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = v_refusal;
    END IF;

    UPDATE tournament_matches
       SET status = 'disputed', version = version + 1, updated_at = now()
     WHERE id = p_tournament_match_id
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('tournament_match', v_row.id, 'result_contested', v_caller,
            jsonb_build_object('tournament_id', v_row.tournament_id, 'score', v_row.score));

    PERFORM private.lt_notify_score_contested(v_row.id, NULL, v_caller);
    RETURN v_row;
END;
$function$;

CREATE FUNCTION public.session_contest_score(p_session_match_id uuid)
 RETURNS public.session_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller  uuid := auth.uid();
    v_refusal text;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;
    PERFORM 1 FROM session_matches WHERE id = p_session_match_id FOR UPDATE;
    v_refusal := private.lt_score_contest_refusal('session_match', p_session_match_id, v_caller);
    IF v_refusal IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = v_refusal;
    END IF;
    RETURN private.session_match_dispute(p_session_match_id, v_caller);
END;
$function$;

-- The caller's games whose score they can contest now, read from their side.
CREATE FUNCTION public.tournament_contestable_scores(p_tournament_id uuid)
 RETURNS TABLE(id uuid, score text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT tm.id, public.lt_score_for_side(tm.score, EXISTS (
               SELECT 1 FROM tournament_registrations r
                WHERE r.id = tm.player1_registration_id AND auth.uid() IN (r.user_id, r.partner_user_id)))
      FROM tournament_matches tm
     WHERE tm.tournament_id = p_tournament_id
       AND tm.status = 'completed' AND tm.match_id IS NULL
       AND tm.played_at > now() - interval '12 hours'
       AND private.lt_score_contest_refusal('tournament_match', tm.id, auth.uid()) IS NULL
     ORDER BY tm.played_at DESC;
$function$;

CREATE FUNCTION public.session_contestable_scores(p_session_id uuid)
 RETURNS TABLE(id uuid, score text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT sm.id, public.lt_score_for_side(sm.score, auth.uid() = ANY (sm.team_a_user_ids))
      FROM session_matches sm
     WHERE sm.session_id = p_session_id
       AND sm.status = 'completed' AND sm.match_id IS NULL
       AND sm.played_at > now() - interval '48 hours'
       AND private.lt_score_contest_refusal('session_match', sm.id, auth.uid()) IS NULL
     ORDER BY sm.played_at DESC;
$function$;

REVOKE ALL ON FUNCTION private.lt_event_organizers(uuid, uuid), private.tournament_match_decidable(uuid),
    private.lt_notify_score_contested(uuid, uuid, uuid), private.session_match_dispute(uuid, uuid),
    private.lt_score_contest_refusal(public.audit_scope, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.tournament_contest_score(uuid), public.session_contest_score(uuid),
    public.tournament_contestable_scores(uuid), public.session_contestable_scores(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.tournament_contest_score(uuid), public.session_contest_score(uuid),
    public.tournament_contestable_scores(uuid), public.session_contestable_scores(uuid) TO authenticated, service_role;

-- ------------------------------------------------------------ existing functions
-- Every organizer, not only the first one.
CREATE OR REPLACE FUNCTION public.lt_notify_tournament_escalated(p_tm_id uuid, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tm   tournament_matches;
    v_t    tournaments;
    v_rows jsonb;
BEGIN
    SELECT * INTO v_tm FROM tournament_matches WHERE id = p_tm_id;
    SELECT * INTO v_t  FROM tournaments WHERE id = v_tm.tournament_id;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', o.uid,
        'type', 'tournament_action_required',
        'target_id', v_t.id,
        'title', CASE WHEN o.fr THEN 'Une partie attend ta décision'
                      ELSE 'A game needs your decision' END,
        'body', v_t.name || CASE
            WHEN o.fr THEN ' : les deux joueurs ont donné leurs dispos mais personne n''a proposé de moment, alors l''app ne tranche pas à leur place. Choisis qui passe au tour suivant.'
            ELSE ': both players gave their availability but neither proposed a time, so the app is not deciding this one for them. Pick who advances.' END,
        'payload', jsonb_build_object(
            'tournamentId', v_t.id,
            'tournamentMatchId', v_tm.id,
            'reason', p_reason
        ),
        'priority', 'high'
    ))
    INTO v_rows
    FROM (SELECT uid, public.lt_user_is_fr(uid) AS fr
            FROM private.lt_event_organizers(v_t.id, NULL) AS uid) o;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;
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
    v_sm     uuid;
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

    IF v_tm IS NOT NULL AND NOT private.tournament_match_decidable(v_tm) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CONTEST_WINDOW_CLOSED';
    END IF;

    UPDATE match_result SET disputed = true WHERE id = v_mr.id RETURNING * INTO v_row;

    -- Already contested: the organizers were told the first time.
    IF v_mr.disputed THEN
        RETURN v_row;
    END IF;

    -- On a tournament pairing this is R0: the ladder stops and the organizer
    -- rules. A league pairing works the same while its season is open.
    -- Elsewhere the dispute flag alone is the record.
    IF v_tm IS NOT NULL THEN
        UPDATE tournament_matches
           SET status = 'disputed', version = version + 1, updated_at = now()
         WHERE id = v_tm;
        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        SELECT 'tournament_match', v_tm, 'result_contested', v_caller,
               jsonb_build_object('tournament_id', tm.tournament_id, 'match_id', p_match_id)
          FROM tournament_matches tm WHERE tm.id = v_tm;
        PERFORM private.lt_notify_score_contested(v_tm, NULL, v_caller);
    END IF;

    SELECT sm.id INTO v_sm
      FROM session_matches sm
      JOIN sessions s ON s.id = sm.session_id
      JOIN seasons se ON se.id = s.season_id
     WHERE sm.match_id = p_match_id AND sm.status = 'completed'
       AND se.status = 'open' AND s.status <> 'cancelled';
    IF v_sm IS NOT NULL THEN
        PERFORM private.session_match_dispute(v_sm, v_caller);
    END IF;

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.match_contest_state(p_match_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller   uuid := auth.uid();
    v_mr       match_result;
    v_tm       uuid;
    v_advanced boolean;
BEGIN
    IF v_caller IS NULL THEN
        RETURN jsonb_build_object('contestable', false);
    END IF;

    SELECT * INTO v_mr FROM match_result WHERE match_id = p_match_id
     ORDER BY created_at DESC LIMIT 1;
    IF v_mr.id IS NULL THEN
        RETURN jsonb_build_object('contestable', false);
    END IF;

    SELECT tm.id INTO v_tm FROM tournament_matches tm WHERE tm.match_id = p_match_id;
    v_advanced := v_tm IS NOT NULL
                  AND NOT COALESCE(public.lt_restore_window_open(v_tm), false);

    RETURN jsonb_build_object(
        'hasResult',   true,
        'disputed',    COALESCE(v_mr.disputed, false),
        'deadline',    v_mr.confirmation_deadline,
        'isDeclarer',  v_mr.submitted_by = v_caller,
        'advanced',    v_advanced,
        'contestable',
            COALESCE(v_mr.disputed, false) = false
            AND v_mr.submitted_by IS DISTINCT FROM v_caller
            AND (v_mr.confirmation_deadline IS NULL OR now() <= v_mr.confirmation_deadline)
            AND NOT v_advanced
            AND (v_tm IS NULL OR private.tournament_match_decidable(v_tm))
            AND EXISTS (SELECT 1 FROM match_participant mp
                         WHERE mp.match_id = p_match_id AND mp.player_id = v_caller
                           AND mp.status = 'joined')
    );
END;
$function$;

-- Only change in both: a contested result can be decided after the 24 hours.
CREATE OR REPLACE FUNCTION public.tournament_override_score(p_tournament_match_id uuid, p_winner_registration_id uuid DEFAULT NULL::uuid, p_score text DEFAULT NULL::text, p_outcome tournament_match_status DEFAULT 'completed'::tournament_match_status)
 RETURNS tournament_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    -- How long after completion an organizer can still fix the final. Same
    -- constant as 20260729120000; the window is not what this migration changes.
    c_window constant interval := interval '24 hours';

    v_caller_id       uuid := auth.uid();
    v_tm              tournament_matches;
    v_t               tournaments;
    v_next            tournament_matches;
    v_row             tournament_matches;
    v_post_completion boolean := false;
    v_score           text    := p_score;
    v_winner          uuid    := p_winner_registration_id;
    v_is_org          boolean;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    IF p_outcome NOT IN ('completed', 'walkover', 'retired', 'cancelled') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_OUTCOME';
    END IF;

    SELECT * INTO v_tm FROM tournament_matches
     WHERE id = p_tournament_match_id FOR UPDATE;
    IF v_tm.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_MATCH_NOT_FOUND';
    END IF;

    v_is_org := public.is_tournament_organizer(v_tm.tournament_id) OR public.is_admin();

    IF NOT v_is_org THEN
        -- Participant self-report: the caller must be on one of the two
        -- registrations of THIS match (doubles partners included).
        IF NOT EXISTS (
            SELECT 1 FROM tournament_registrations tr
             WHERE tr.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
               AND v_caller_id IN (tr.user_id, tr.partner_user_id)
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
        END IF;
        -- Record, never correct: a fresh completed result with a real score,
        -- on a pairing that has no game bound to it. Everything else (walkover,
        -- retirement, cancellation, corrections, dispute resolution) stays an
        -- organizer call.
        IF p_outcome <> 'completed' THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_OUTCOME';
        END IF;
        IF v_tm.status NOT IN ('pending', 'in_progress')
           OR v_tm.winner_registration_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_OVERRIDABLE';
        END IF;
        IF v_tm.match_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_ALREADY_LINKED';
        END IF;
        IF p_score IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_REQUIRED';
        END IF;
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;

    IF v_t.status = 'in_progress' THEN
        v_post_completion := false;
    ELSIF v_t.status = 'completed' AND v_is_org THEN
        -- Grace window on the finished tournament, organizer-only: a
        -- participant on a completed tournament falls through to the refusal.
        -- A NULL completed_at means a pre-20260714120000 row that was never
        -- stamped; treat it as closed rather than guessing an anchor.
        -- A contested result can always be decided: nobody else can settle it.
        IF v_tm.status <> 'disputed'
           AND (v_t.completed_at IS NULL OR now() >= v_t.completed_at + c_window) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CORRECTION_WINDOW_CLOSED';
        END IF;
        v_post_completion := true;
    ELSE
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_IN_PROGRESS';
    END IF;

    -- Every settled shape is overridable, walkover and cancelled included: the
    -- automated ladder's calls have to be reversible from the app.
    IF v_tm.status NOT IN ('pending', 'in_progress', 'disputed',
                           'completed', 'walkover', 'retired', 'cancelled') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_OVERRIDABLE';
    END IF;

    IF v_tm.player1_is_bye OR v_tm.player2_is_bye
       OR v_tm.player1_registration_id IS NULL
       OR v_tm.player2_registration_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_SLOTS_INCOMPLETE';
    END IF;

    -- Shape the write per outcome.
    IF p_outcome = 'cancelled' THEN
        -- A pool row nobody played counts for neither player. A bracket slot
        -- cannot simply vanish: somebody has to advance.
        IF v_tm.pool_number IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
                MESSAGE = 'CANCEL_NEEDS_BRACKET_OUTCOME';
        END IF;
        v_winner := NULL;
        v_score  := NULL;
    ELSE
        IF v_winner IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINNER_REQUIRED';
        END IF;
        IF v_winner NOT IN (v_tm.player1_registration_id, v_tm.player2_registration_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINNER_NOT_IN_MATCH';
        END IF;
        -- A walkover carries the format's forfeit score (Jean, 2026-08-23:
        -- 8-0 or 6-0 6-0), fixed by the format and not by the caller: an
        -- organizer holding a real score records completed or retired.
        IF p_outcome = 'walkover' THEN
            v_score := public.lt_forfeit_score(
                v_t.match_format, v_t.games_per_set, v_t.points_per_game,
                v_winner = v_tm.player1_registration_id);
        END IF;
    END IF;

    -- Correcting a row whose winner already advanced AND played on would
    -- invalidate that result.
    IF v_tm.next_match_id IS NOT NULL THEN
        SELECT * INTO v_next FROM tournament_matches
         WHERE id = v_tm.next_match_id FOR UPDATE;
        IF v_next.id IS NOT NULL
           AND (v_next.status = 'completed'
                OR v_next.winner_registration_id IS NOT NULL
                OR v_next.score IS NOT NULL) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NEXT_MATCH_ALREADY_PLAYED';
        END IF;
    END IF;

    UPDATE tournament_matches
       SET winner_registration_id = v_winner,
           score                  = v_score,
           status                 = p_outcome,
           -- A cancelled row was never played, so it keeps no played_at.
           played_at              = CASE WHEN p_outcome = 'cancelled' THEN NULL ELSE now() END,
           version                = version + 1,
           updated_at             = now()
     WHERE id = p_tournament_match_id
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'tournament_match', v_row.id,
        CASE WHEN v_is_org THEN 'override_score' ELSE 'player_record_score' END,
        v_caller_id,
        jsonb_build_object(
            'tournament_id', v_row.tournament_id,
            'round', v_row.round_number,
            'position', v_row.match_position,
            'pool_number', v_row.pool_number,
            'outcome', p_outcome::text,
            'winner_registration_id', v_winner,
            'score', v_score,
            'previous_status', v_tm.status,
            'post_completion', v_post_completion
        )
    );

    IF v_winner IS NOT NULL THEN
        PERFORM public.lt_advance_tournament_winner(v_row.id, v_winner);
    END IF;

    -- Being walked over is news the loser cannot infer from the bracket.
    IF p_outcome = 'walkover' THEN
        PERFORM public.lt_notify_tournament_walkover(v_row.id, v_winner, false);
    END IF;

    IF v_post_completion THEN
        BEGIN
            PERFORM public.award_tournament_ranking_points(v_row.tournament_id);
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'award_tournament_ranking_points failed after correcting tournament %: %',
                v_row.tournament_id, SQLERRM;
        END;
    END IF;

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.session_record_score(p_session_match_id uuid, p_winner_team pairing_team, p_score text DEFAULT NULL::text, p_status session_match_status DEFAULT 'completed'::session_match_status, p_version_was integer DEFAULT NULL::integer)
 RETURNS session_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    -- How long after a session completes an organizer can still fix a score.
    c_window   constant interval := interval '24 hours';

    v_caller   uuid := auth.uid();
    v_match    session_matches;
    v_session  sessions;
    v_season   seasons;
    v_row      session_matches;
    v_is_org   boolean;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_match FROM session_matches WHERE id = p_session_match_id;
    IF v_match.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_FOUND';
    END IF;

    SELECT * INTO v_session FROM sessions WHERE id = v_match.session_id;
    SELECT * INTO v_season FROM seasons WHERE id = v_session.season_id;

    v_is_org := public.is_league_organizer(v_season.league_id) OR public.is_admin();

    IF NOT v_is_org THEN
        -- Participant self-report on their own standard pairing only.
        IF NOT (v_caller = ANY (v_match.team_a_user_ids || v_match.team_b_user_ids)) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
        END IF;
        IF v_match.is_drill OR v_match.is_three_player THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_SELF_SCOREABLE';
        END IF;
        -- Record, never correct: unscored pairing, no bound game, real score,
        -- and only a plain completed result (walkover/retired are organizer
        -- calls under the arbitration flow).
        IF v_match.status NOT IN ('pending', 'in_progress') OR v_match.winner_team IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_SCORED';
        END IF;
        IF v_match.match_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_ALREADY_LINKED';
        END IF;
        IF p_status <> 'completed' THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_STATUS';
        END IF;
        IF p_score IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_REQUIRED';
        END IF;
        -- No post-completion correction window for participants.
        IF v_session.status NOT IN ('published', 'in_progress') THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_NOT_ACTIVE';
        END IF;
    END IF;

    -- Active session, or a finished one still inside its correction window.
    IF v_session.status IN ('published', 'in_progress') THEN
        NULL;
    ELSIF v_session.status = 'completed' THEN
        -- A NULL completed_at means a row finished before the column was
        -- stamped; treat it as closed rather than guessing an anchor.
        -- A contested result can always be decided: nobody else can settle it.
        IF v_match.status <> 'disputed'
           AND (v_session.completed_at IS NULL OR now() >= v_session.completed_at + c_window) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CORRECTION_WINDOW_CLOSED';
        END IF;
    ELSE
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_NOT_ACTIVE';
    END IF;

    IF p_status NOT IN ('completed', 'retired', 'walkover') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_STATUS';
    END IF;
    IF p_winner_team IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINNER_REQUIRED';
    END IF;

    UPDATE session_matches
       SET score = p_score, winner_team = p_winner_team, status = p_status,
           played_at = now(), version = version + 1, updated_at = now()
     WHERE id = p_session_match_id AND version = p_version_was
    RETURNING * INTO v_row;

    IF v_row.id IS NULL THEN
        IF EXISTS (SELECT 1 FROM session_matches WHERE id = p_session_match_id AND version <> p_version_was) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_FOUND';
    END IF;

    INSERT INTO session_match_scores (
        session_match_id, submitted_by, score, outcome_team, status, validated_by, validated_at
    )
    VALUES (
        p_session_match_id, v_caller, COALESCE(p_score, ''), p_winner_team, 'validated', v_caller, now()
    );

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'session_match', v_row.id,
        CASE WHEN v_is_org THEN 'override_score' ELSE 'player_record_score' END,
        v_caller,
        jsonb_build_object(
            'winner_team', p_winner_team,
            'status', p_status,
            'score', p_score,
            'post_completion', (v_session.status = 'completed')
        )
    );

    -- Session completes once no playable matches remain. The `status <>
    -- 'completed'` guard is what keeps completed_at stable across corrections.
    IF NOT EXISTS (
        SELECT 1 FROM session_matches
         WHERE session_id = v_session.id AND status IN ('pending', 'in_progress')
    ) AND EXISTS (
        SELECT 1 FROM session_matches
         WHERE session_id = v_session.id AND status <> 'cancelled'
    ) THEN
        UPDATE sessions
           SET status = 'completed', completed_at = now(), version = version + 1, updated_at = now()
         WHERE id = v_session.id AND status <> 'completed';
    END IF;

    PERFORM public.recalc_season_ranking(v_session.season_id);

    RETURN v_row;
END;
$function$;
