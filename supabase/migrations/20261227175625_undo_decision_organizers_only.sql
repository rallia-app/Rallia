-- Undoing an automatic decision is for the organizers; the server keeps its own way in.
CREATE OR REPLACE FUNCTION private.restore_tournament_match(p_tournament_match_id uuid, p_automatic boolean)
 RETURNS tournament_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller   uuid := auth.uid();
    v_tm       tournament_matches;
    v_row      tournament_matches;
    v_rule     text;
    v_eff      timestamptz;
    v_regrant  timestamptz;
BEGIN
    SELECT * INTO v_tm FROM tournament_matches
     WHERE id = p_tournament_match_id FOR UPDATE;
    IF v_tm.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_MATCH_NOT_FOUND';
    END IF;

    SELECT a.payload_after ->> 'rule' INTO v_rule
      FROM leagues_tournaments_audit a
     WHERE a.scope = 'tournament_match' AND a.entity_id = p_tournament_match_id
       AND a.action IN ('auto_walkover', 'auto_double_forfeit', 'auto_double_walkover', 'auto_cancel')
     ORDER BY a.occurred_at DESC LIMIT 1;
    IF v_rule IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOTHING_TO_RESTORE';
    END IF;

    IF NOT public.lt_restore_window_open(p_tournament_match_id) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'RESTORE_WINDOW_CLOSED';
    END IF;

    -- Undo the advance before the pairing itself, so a fed slot never keeps a
    -- side the decision put there.
    IF v_tm.next_match_id IS NOT NULL THEN
        UPDATE tournament_matches
           SET player1_registration_id =
                 CASE WHEN player1_registration_id = v_tm.winner_registration_id
                      THEN NULL ELSE player1_registration_id END,
               player2_registration_id =
                 CASE WHEN player2_registration_id = v_tm.winner_registration_id
                      THEN NULL ELSE player2_registration_id END,
               player1_is_bye = CASE WHEN player1_is_bye THEN false ELSE player1_is_bye END,
               player2_is_bye = CASE WHEN player2_is_bye THEN false ELSE player2_is_bye END,
               version = version + 1, updated_at = now()
         WHERE id = v_tm.next_match_id;
    END IF;

    -- A manual restore of a pairing whose deadline has passed would be
    -- re-decided by the next resolver run. The automatic path is a late real
    -- score arriving, which resolves the pairing on its own and needs no time.
    v_eff := public.lt_effective_match_deadline(v_tm);
    IF NOT p_automatic AND v_eff IS NOT NULL AND v_eff <= now() THEN
        v_regrant := now() + interval '72 hours';
    END IF;

    UPDATE tournament_matches
       SET status = 'pending', winner_registration_id = NULL, score = NULL,
           played_at = NULL,
           deadline_override_at = COALESCE(v_regrant, deadline_override_at),
           version = version + 1, updated_at = now()
     WHERE id = p_tournament_match_id
    RETURNING * INTO v_row;

    -- The events recorded a judgement that turned out to be wrong, so they are
    -- removed rather than offset.
    DELETE FROM reputation_event
     WHERE (metadata ->> 'tournamentMatchId')::uuid = p_tournament_match_id
       AND event_type IN ('tournament_unresponsive', 'match_no_show');

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('tournament_match', p_tournament_match_id, 'restore',
            COALESCE(v_caller, (SELECT organizer_id FROM tournaments WHERE id = v_tm.tournament_id)),
            jsonb_build_object('tournament_id', v_tm.tournament_id,
                               'undone_rule', v_rule,
                               'automatic', p_automatic,
                               'misfire', true,
                               'deadline_at', v_regrant));

    IF v_regrant IS NOT NULL THEN
        PERFORM public.lt_notify_pairing_deadline_regranted(v_row.id, v_regrant);
    END IF;

    RETURN v_row;
END;
$function$;

REVOKE ALL ON FUNCTION private.restore_tournament_match(uuid, boolean) FROM PUBLIC, anon, authenticated;

-- p_automatic stays for the installed app versions and changes nothing.
CREATE OR REPLACE FUNCTION public.lt_restore_tournament_match(p_tournament_match_id uuid, p_automatic boolean DEFAULT false)
 RETURNS tournament_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tournament uuid;
BEGIN
    SELECT tournament_id INTO v_tournament FROM tournament_matches WHERE id = p_tournament_match_id;
    IF v_tournament IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_MATCH_NOT_FOUND';
    END IF;
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;
    IF NOT (public.is_tournament_organizer(v_tournament) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;
    RETURN private.restore_tournament_match(p_tournament_match_id, false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.lt_propagate_match_result_to_bracket(p_match_result_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_mr           match_result;
    v_tm           tournament_matches;
    v_winner_user  uuid;
    v_winner_reg   uuid;
    v_p1_team      smallint;
    v_score_text   text;
BEGIN
    SELECT * INTO v_mr FROM match_result WHERE id = p_match_result_id;
    IF v_mr.id IS NULL OR v_mr.is_verified IS NOT TRUE THEN
        RETURN;
    END IF;

    SELECT * INTO v_tm FROM tournament_matches WHERE match_id = v_mr.match_id;
    IF v_tm.id IS NULL THEN
        RETURN;
    END IF;
    -- A double forfeit is the only outcome that convicts both sides at once,
    -- so both want it corrected and neither needs the organizer to ask: a real
    -- score declared inside the restore window undoes it by itself
    -- (unplayed-match-resolution.md § 5, § 9). The contest window is what
    -- guards the declaration. Every other outcome keeps the organizer tap.
    IF v_tm.status = 'walkover'
       AND v_tm.winner_registration_id IS NULL
       AND public.lt_restore_window_open(v_tm.id)
       AND EXISTS (
           SELECT 1 FROM leagues_tournaments_audit a
            WHERE a.scope = 'tournament_match' AND a.entity_id = v_tm.id
              AND a.action IN ('auto_double_forfeit', 'auto_double_walkover')
       ) THEN
        PERFORM private.restore_tournament_match(v_tm.id, true);
        SELECT * INTO v_tm FROM tournament_matches WHERE id = v_tm.id;
    END IF;

    IF v_tm.status IN ('completed', 'walkover', 'retired', 'cancelled') THEN
        RETURN;
    END IF;

    SELECT mp.player_id INTO v_winner_user
      FROM match_participant mp
     WHERE mp.match_id    = v_mr.match_id
       AND mp.team_number = v_mr.winning_team
     LIMIT 1;
    IF v_winner_user IS NULL THEN
        RETURN;
    END IF;

    SELECT r.id INTO v_winner_reg
      FROM tournament_registrations r
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
       AND (r.user_id = v_winner_user OR r.partner_user_id = v_winner_user);
    IF v_winner_reg IS NULL THEN
        RETURN;
    END IF;

    -- Which side of the MATCH the bracket's player1 played on. The two
    -- orderings are independent, so copying team1-team2 verbatim rendered a win
    -- as a loss whenever player1 happened to sit on team 2.
    SELECT min(mp.team_number) INTO v_p1_team
      FROM match_participant mp
      JOIN tournament_registrations r ON r.id = v_tm.player1_registration_id
     WHERE mp.match_id = v_mr.match_id
       AND mp.player_id IN (r.user_id, r.partner_user_id);

    SELECT string_agg(
               CASE WHEN v_p1_team = 2
                    THEN s.team2_score || '-' || s.team1_score
                    ELSE s.team1_score || '-' || s.team2_score END,
               ' ' ORDER BY s.set_number)
      INTO v_score_text
      FROM match_set s
     WHERE s.match_result_id = v_mr.id;

    UPDATE tournament_matches
       SET winner_registration_id = v_winner_reg,
           score                  = v_score_text,
           status                 = 'completed',
           played_at              = now(),
           version                = version + 1,
           updated_at             = now()
     WHERE id = v_tm.id;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'tournament_match', v_tm.id, 'submit_score',
        coalesce(v_mr.confirmed_by, v_mr.submitted_by),
        jsonb_build_object(
            'tournament_id', v_tm.tournament_id,
            'round', v_tm.round_number,
            'position', v_tm.match_position,
            'winner_registration_id', v_winner_reg,
            'score', v_score_text,
            'match_result_id', v_mr.id
        )
    );

    PERFORM public.lt_advance_tournament_winner(v_tm.id, v_winner_reg);
END;
$function$;
