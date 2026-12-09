-- Log a resolver decision only when it changes, and purge the repeats already logged.
-- Body copied from 20260901110000_lt_check_in_must_be_verified.sql.

CREATE OR REPLACE FUNCTION public.lt_resolve_due_tournament_matches(p_dry_run boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rec      record;
    v_eff      timestamptz;
    v_sig1     jsonb;
    v_sig2     jsonb;
    v_st1      text;
    v_st2      text;
    v_s1       int;
    v_s2       int;
    v_gap      int;
    v_winner   uuid;
    v_loser    uuid;
    v_acted    integer := 0;
    v_apply    boolean;
    v_prefix   text;
    v_rows     jsonb;
    v_uid      uuid;
    v_proto    boolean;
    v_rule     text;
    v_origin   text;
    v_attempt  boolean;
    v_ci1      int;
    v_ci2      int;
    v_cancel   record;
    v_action   text;
    v_payload  jsonb;
    v_repeat   boolean;
BEGIN
    FOR v_rec IN
        SELECT tm.*, t.name AS t_name, t.organizer_id AS t_org,
               t.match_format AS t_format, t.games_per_set AS t_gps,
               t.points_per_game AS t_ppg,
               COALESCE(t.scheduling_funnel_enabled, false) AS t_funnel
          FROM tournament_matches tm
          JOIN tournaments t ON t.id = tm.tournament_id
         WHERE t.status = 'in_progress'
           AND tm.status IN ('pending', 'in_progress', 'disputed')
           AND tm.player1_registration_id IS NOT NULL
           AND tm.player2_registration_id IS NOT NULL
           AND NOT tm.player1_is_bye AND NOT tm.player2_is_bye
         FOR UPDATE OF tm SKIP LOCKED
    LOOP
        v_eff := public.lt_effective_match_deadline(
            (SELECT m FROM tournament_matches m WHERE m.id = v_rec.id));
        CONTINUE WHEN v_eff IS NULL OR v_eff > now();

        -- Act only where the funnel produced the evidence this reads.
        v_apply  := (NOT p_dry_run) AND v_rec.t_funnel;
        v_prefix := CASE WHEN v_apply THEN '' ELSE 'dryrun_' END;

        -- R0: a contested result is never decided by the machine.
        IF v_rec.status = 'disputed' THEN
            IF NOT EXISTS (
                SELECT 1 FROM leagues_tournaments_audit a
                 WHERE a.scope = 'tournament_match' AND a.entity_id = v_rec.id
                   AND a.action IN ('dispute_escalated', 'dryrun_dispute_escalated')
            ) THEN
                INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
                VALUES ('tournament_match', v_rec.id, v_prefix || 'dispute_escalated', v_rec.t_org,
                        jsonb_build_object('tournament_id', v_rec.tournament_id, 'deadline_at', v_eff));
                v_acted := v_acted + 1;
            END IF;
            CONTINUE;
        END IF;

        v_proto := v_rec.deadline_nudge48_at IS NOT NULL
               AND v_rec.deadline_nudge12_at IS NOT NULL;

        v_sig1 := public.lt_side_signals(v_rec.id, v_rec.player1_registration_id);
        v_sig2 := public.lt_side_signals(v_rec.id, v_rec.player2_registration_id);
        v_s1   := COALESCE((v_sig1->>'s')::int, 0);
        v_s2   := COALESCE((v_sig2->>'s')::int, 0);
        v_st1  := COALESCE(v_sig1->>'state', 'U');
        v_st2  := COALESCE(v_sig2->>'state', 'U');

        -- R3: a game was agreed and no result was declared.
        IF v_rec.match_id IS NOT NULL THEN
            -- Only a check-in verified against coordinates is evidence of presence.
            SELECT count(*) FILTER (WHERE mp.player_id = ANY (public.lt_registration_users(v_rec.player1_registration_id))
                                      AND mp.checked_in_at IS NOT NULL AND mp.check_in_verified),
                   count(*) FILTER (WHERE mp.player_id = ANY (public.lt_registration_users(v_rec.player2_registration_id))
                                      AND mp.checked_in_at IS NOT NULL AND mp.check_in_verified)
              INTO v_ci1, v_ci2
              FROM match_participant mp WHERE mp.match_id = v_rec.match_id;

            IF v_ci1 > 0 AND v_ci2 = 0 THEN
                v_winner := v_rec.player1_registration_id;
                v_loser  := v_rec.player2_registration_id;
                v_rule   := 'no_show';
            ELSIF v_ci2 > 0 AND v_ci1 = 0 THEN
                v_winner := v_rec.player2_registration_id;
                v_loser  := v_rec.player1_registration_id;
                v_rule   := 'no_show';
            ELSE
                -- Nobody, or both: an agreement is the strongest scheduling act
                -- there is, so both sides are deemed E and fall to the gap rule.
                v_st1 := 'E'; v_st2 := 'E';
                v_s1  := GREATEST(v_s1, 2); v_s2 := GREATEST(v_s2, 2);
                v_rule := 'unrecorded'; v_origin := 'unrecorded';
            END IF;
        ELSE
            -- R3': the linked game was cancelled and the trigger detached it.
            SELECT m.mutually_cancelled, a.actor_id INTO v_cancel
              FROM leagues_tournaments_audit a
              JOIN match m ON m.id = (a.payload_after->>'match_id')::uuid
             WHERE a.scope = 'tournament_match' AND a.entity_id = v_rec.id
               AND a.action = 'detach_cancelled_match'
             ORDER BY a.occurred_at DESC LIMIT 1;

            IF v_cancel IS NOT NULL AND v_cancel.mutually_cancelled IS NOT TRUE THEN
                -- Cancelling after agreeing is a forfeit on the canceller.
                IF v_cancel.actor_id = ANY (public.lt_registration_users(v_rec.player1_registration_id)) THEN
                    v_winner := v_rec.player2_registration_id;
                    v_loser  := v_rec.player1_registration_id;
                ELSE
                    v_winner := v_rec.player1_registration_id;
                    v_loser  := v_rec.player2_registration_id;
                END IF;
                v_rule := 'cancel_forfeit';
            ELSIF v_cancel IS NOT NULL THEN
                v_st1 := 'E'; v_st2 := 'E';
                v_s1  := GREATEST(v_s1, 2); v_s2 := GREATEST(v_s2, 2);
                v_rule := 'mutual_cancel'; v_origin := 'mutual_cancel';
            END IF;
        END IF;

        -- R4 / R5 / R6 on the states, when no conclusive event decided it.
        IF v_rule IS NULL OR v_rule IN ('unrecorded', 'mutual_cancel') THEN
            v_gap := CASE WHEN v_rec.bracket_side = 'pool' THEN 2 ELSE 1 END;

            -- Both answered well, but did either of them actually try to
            -- PLAY? Timeliness and volume are earned by filling in a form;
            -- only reactivity reflects dealing with the opponent, and it is 0
            -- on both sides when neither ever proposed anything. Separating
            -- them on form alone would eliminate someone for filling a grid
            -- less generously, which is not what the player was told the
            -- deadline decides.
            v_attempt := COALESCE((v_sig1->>'reactivity')::int, 0) > 0
                      OR COALESCE((v_sig2->>'reactivity')::int, 0) > 0
                      OR EXISTS (SELECT 1 FROM lt_pairing_booking b
                                  WHERE b.tournament_match_id = v_rec.id);

            IF v_st1 = 'E' AND v_st2 = 'E' THEN
                IF NOT v_attempt THEN
                    v_winner := NULL; v_loser := NULL; v_rule := 'no_attempt';
                ELSIF abs(v_s1 - v_s2) >= v_gap THEN
                    v_winner := CASE WHEN v_s1 > v_s2 THEN v_rec.player1_registration_id
                                     ELSE v_rec.player2_registration_id END;
                    v_loser  := CASE WHEN v_s1 > v_s2 THEN v_rec.player2_registration_id
                                     ELSE v_rec.player1_registration_id END;
                    v_rule   := 'gap_rule';
                ELSE
                    v_winner := NULL; v_loser := NULL; v_rule := 'stalemate';
                END IF;
            ELSIF v_st1 = 'E' THEN
                v_winner := v_rec.player1_registration_id;
                v_loser  := v_rec.player2_registration_id;
                v_rule   := 'one_sided';
            ELSIF v_st2 = 'E' THEN
                v_winner := v_rec.player2_registration_id;
                v_loser  := v_rec.player1_registration_id;
                v_rule   := 'one_sided';
            ELSE
                v_winner := NULL; v_loser := NULL; v_rule := 'no_effort';
            END IF;
        END IF;

        v_action := v_prefix || CASE WHEN v_rule IN ('stalemate', 'no_attempt') THEN 'auto_cancel'
                                     WHEN v_winner IS NULL THEN 'auto_double_forfeit'
                                     ELSE 'auto_walkover' END;
        v_payload := jsonb_build_object('tournament_id', v_rec.tournament_id,
                                        'rule', v_rule,
                                        'winner_registration_id', v_winner,
                                        'signals_p1', v_sig1, 'signals_p2', v_sig2,
                                        'protocol_complete', v_proto,
                                        'funnel', v_rec.t_funnel);

        -- A pass that leaves the pairing open logs only a decision that changed.
        v_repeat := (NOT v_apply OR (v_rule = 'no_attempt' AND v_rec.bracket_side <> 'pool'))
            AND EXISTS (
                SELECT 1 FROM (
                    SELECT a.action, a.payload_after
                      FROM leagues_tournaments_audit a
                     WHERE a.scope = 'tournament_match' AND a.entity_id = v_rec.id
                       AND a.action IN ('auto_cancel', 'auto_double_forfeit', 'auto_walkover',
                                        'auto_double_walkover', 'dryrun_auto_cancel',
                                        'dryrun_auto_double_forfeit', 'dryrun_auto_walkover',
                                        'dryrun_auto_double_walkover', 'restore')
                     ORDER BY a.occurred_at DESC LIMIT 1
                ) last
                 WHERE last.action = v_action AND last.payload_after = v_payload);

        IF NOT v_repeat THEN
            INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
            VALUES ('tournament_match', v_rec.id, v_action, v_rec.t_org, v_payload);
        ELSIF NOT v_apply THEN
            v_rule := NULL; v_origin := NULL; v_winner := NULL;
            v_loser := NULL; v_cancel := NULL; v_attempt := NULL;
            CONTINUE;
        END IF;

        IF v_apply THEN
            -- Nobody tried to play. In a pool the game simply leaves the
            -- denominator. A knockout slot has to send someone forward, and
            -- the machine has no honest basis to pick, so it hands the call to
            -- the organizer instead of inventing one. Audited once, or every
            -- pass would re-escalate the same pairing.
            IF v_rule = 'no_attempt' AND v_rec.bracket_side <> 'pool' THEN
                IF NOT EXISTS (
                    SELECT 1 FROM leagues_tournaments_audit a
                     WHERE a.scope = 'tournament_match' AND a.entity_id = v_rec.id
                       AND a.action IN ('auto_escalated', 'dryrun_auto_escalated')
                ) THEN
                    INSERT INTO leagues_tournaments_audit
                        (scope, entity_id, action, actor_id, payload_after)
                    VALUES ('tournament_match', v_rec.id, 'auto_escalated', v_rec.t_org,
                            jsonb_build_object('tournament_id', v_rec.tournament_id,
                                               'rule', 'no_attempt',
                                               'signals_p1', v_sig1, 'signals_p2', v_sig2));
                    PERFORM public.lt_notify_tournament_escalated(v_rec.id, 'no_attempt');
                    v_acted := v_acted + 1;
                END IF;
                v_rule := NULL; v_origin := NULL; v_winner := NULL;
                v_loser := NULL; v_cancel := NULL; v_attempt := NULL;
                CONTINUE;
            END IF;

            IF v_rule IN ('stalemate', 'no_attempt') THEN
                -- Neither side is at fault: the game leaves the denominator.
                UPDATE tournament_matches
                   SET status = 'cancelled', winner_registration_id = NULL, score = NULL,
                       version = version + 1, updated_at = now()
                 WHERE id = v_rec.id;
                PERFORM public.lt_notify_tournament_cancelled(
                            v_rec.id, COALESCE(v_origin, v_rule));
            ELSIF v_winner IS NULL THEN
                PERFORM public.lt_advance_double_walkover(v_rec.id);
                PERFORM public.lt_notify_tournament_walkover(v_rec.id, NULL, true, v_rule);
            ELSE
                UPDATE tournament_matches
                   SET status = 'walkover', winner_registration_id = v_winner,
                       score = public.lt_forfeit_score(
                                   v_rec.t_format, v_rec.t_gps, v_rec.t_ppg,
                                   v_winner = v_rec.player1_registration_id),
                       played_at = now(), version = version + 1, updated_at = now()
                 WHERE id = v_rec.id;
                PERFORM public.lt_advance_tournament_winner(v_rec.id, v_winner);
                PERFORM public.lt_notify_tournament_walkover(v_rec.id, v_winner, false, v_rule);
            END IF;

            -- Personal consequences need proof they knew, and the prompts.
            IF v_proto THEN
                IF v_rule = 'no_show' AND v_loser IS NOT NULL THEN
                    FOREACH v_uid IN ARRAY public.lt_reputation_targets(v_rec.id, v_loser) LOOP
                        INSERT INTO reputation_event
                            (player_id, event_type, base_impact, metadata, event_occurred_at)
                        VALUES (v_uid, 'match_no_show',
                                COALESCE((SELECT default_impact FROM reputation_config
                                           WHERE event_type = 'match_no_show' AND is_active), -50),
                                jsonb_build_object('tournamentId', v_rec.tournament_id,
                                                   'tournamentMatchId', v_rec.id), now());
                    END LOOP;
                ELSIF v_rule IN ('one_sided', 'no_effort') THEN
                    -- Only a side that was aware and did nothing: never a U.
                    IF v_rule = 'one_sided' AND (
                         CASE WHEN v_loser = v_rec.player1_registration_id THEN v_st1 ELSE v_st2 END) = 'P' THEN
                        FOREACH v_uid IN ARRAY public.lt_reputation_targets(v_rec.id, v_loser) LOOP
                            INSERT INTO reputation_event
                                (player_id, event_type, base_impact, metadata, event_occurred_at)
                            VALUES (v_uid, 'tournament_unresponsive', -15,
                                    jsonb_build_object('tournamentId', v_rec.tournament_id,
                                                       'tournamentMatchId', v_rec.id), now());
                        END LOOP;
                    ELSIF v_rule = 'no_effort' THEN
                        IF v_st1 = 'P' THEN
                            FOREACH v_uid IN ARRAY public.lt_reputation_targets(v_rec.id, v_rec.player1_registration_id) LOOP
                                INSERT INTO reputation_event
                                    (player_id, event_type, base_impact, metadata, event_occurred_at)
                                VALUES (v_uid, 'tournament_unresponsive', -15,
                                        jsonb_build_object('tournamentId', v_rec.tournament_id,
                                                           'tournamentMatchId', v_rec.id), now());
                            END LOOP;
                        END IF;
                        IF v_st2 = 'P' THEN
                            FOREACH v_uid IN ARRAY public.lt_reputation_targets(v_rec.id, v_rec.player2_registration_id) LOOP
                                INSERT INTO reputation_event
                                    (player_id, event_type, base_impact, metadata, event_occurred_at)
                                VALUES (v_uid, 'tournament_unresponsive', -15,
                                        jsonb_build_object('tournamentId', v_rec.tournament_id,
                                                           'tournamentMatchId', v_rec.id), now());
                            END LOOP;
                        END IF;
                    END IF;
                END IF;
            END IF;
        END IF;

        v_rule := NULL; v_origin := NULL; v_winner := NULL;
        v_loser := NULL; v_cancel := NULL; v_attempt := NULL;
        v_acted := v_acted + 1;
    END LOOP;

    RETURN v_acted;
END;
$function$;

-- Drop the repeats already logged: keep the first row of each identical run.
SET LOCAL work_mem = '64MB';
WITH seq AS (
    SELECT id, action, payload_after,
           lag(action)        OVER w AS prev_action,
           lag(payload_after) OVER w AS prev_payload
      FROM leagues_tournaments_audit
     WHERE scope = 'tournament_match'
       AND action IN ('auto_cancel', 'auto_double_forfeit', 'auto_walkover',
                      'auto_double_walkover', 'dryrun_auto_cancel',
                      'dryrun_auto_double_forfeit', 'dryrun_auto_walkover',
                      'dryrun_auto_double_walkover', 'restore')
    WINDOW w AS (PARTITION BY entity_id ORDER BY occurred_at, id)
)
DELETE FROM leagues_tournaments_audit a
 USING seq
 WHERE a.id = seq.id
   AND seq.action <> 'restore'
   AND seq.action = seq.prev_action
   AND seq.payload_after = seq.prev_payload;
