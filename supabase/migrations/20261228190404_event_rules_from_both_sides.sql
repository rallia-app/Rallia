-- These four functions were rewritten by two pieces of work that are applied in a
-- different order on a fresh database and on one that is already live. This puts
-- both sets of rules in one body, whatever ran last.

-- Only people in the game; the organizers of an event game are told.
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

-- The score must be possible; a contested one can be decided after 24 hours.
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
    IF p_status = 'completed' THEN
        PERFORM private.check_event_score(p_score, p_winner_team = 'a', v_session.match_format, v_session.points_per_game);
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

-- Same two rules, for a tournament.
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
        IF p_outcome = 'completed' THEN
            PERFORM private.check_event_score(p_score, v_winner = v_tm.player1_registration_id,
                                              v_t.match_format, v_t.points_per_game, v_t.games_per_set);
        ELSIF length(p_score) > 60 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_FORMAT_INVALID';
        END IF;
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

-- Current terms and a way in are required; an entry that is still paid opens the way back in.
CREATE OR REPLACE FUNCTION public.tournament_begin_paid_registration(p_tournament_id uuid, p_partner_user_id uuid DEFAULT NULL::uuid, p_terms_version integer DEFAULT NULL::integer)
 RETURNS TABLE(payment_id uuid, registration_id uuid, entry_cents integer, entry_tax_cents integer, service_fee_cents integer, fee_tax_cents integer, amount_charged_cents integer, credit_applied_cents integer, organizer_amount_cents integer, fee_payer fee_payer_enum, payout_timing payout_timing_enum, currency character varying, organizer_id uuid, organizer_stripe_account_id text, organizer_onboarded boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller   uuid := auth.uid();
    v_t        tournaments;
    v_pol      record;
    v_fee      integer;
    v_fee_tax  integer;
    v_entry_tax integer;
    v_entry_chg integer;
    v_total    integer;
    v_org      integer;
    v_active   integer;
    v_existing tournament_registrations;
    v_reg      tournament_registrations;
    v_psa      player_stripe_account;
    v_pay_id   uuid;
    v_credit   integer := 0;
    v_is_invite_accept boolean := false;
    v_is_doubles     boolean;
    v_is_admin       boolean;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    -- The player must have accepted the current participation terms.
    IF p_terms_version IS DISTINCT FROM (SELECT max(version) FROM lt_participation_terms) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TERMS_ACCEPTANCE_REQUIRED';
    END IF;

    -- Row-lock so the capacity count below and the reservation can't race.
    SELECT * INTO v_t FROM tournaments WHERE id = p_tournament_id FOR UPDATE;
    IF v_t.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
    END IF;

    PERFORM public.assert_caller_plays_sport(v_t.sport_id);

    IF v_t.status <> 'registration_open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_REG_CLOSED';
    END IF;
    IF NOT private.may_enter_tournament(v_t)
       AND NOT EXISTS (SELECT 1 FROM tournament_registrations r
                        WHERE r.tournament_id = v_t.id AND r.user_id = v_caller AND r.status = 'withdrawn'
                          AND private.lt_kept_payment(r.id, NULL) IS NOT NULL) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PAID_REG_MODE_UNSUPPORTED';
    END IF;
    IF v_t.entry_fee_cents <= 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_PAID';
    END IF;

    -- ---------------------------------------------- partner / entry format
    v_is_doubles := v_t.entry_format <> 'singles';

    IF NOT v_is_doubles AND p_partner_user_id IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_NOT_ALLOWED';
    END IF;

    IF v_is_doubles THEN
        IF p_partner_user_id IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_REQUIRED';
        END IF;
        IF p_partner_user_id = v_caller
           OR NOT EXISTS (SELECT 1 FROM player WHERE id = p_partner_user_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_INVALID';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM player_sport ps
             WHERE ps.player_id = p_partner_user_id
               AND ps.sport_id  = v_t.sport_id
               AND ps.is_active = true
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_SPORT_MISMATCH';
        END IF;
        -- Already in a live entry, as captain or partner. 'Live' includes a
        -- payment still in its window, matching the capacity rule below: an
        -- expired reservation frees the player once the reaper clears it.
        IF EXISTS (
            SELECT 1 FROM tournament_registrations r
             LEFT JOIN lt_registration_payment p
               ON p.tournament_registration_id = r.id AND p.status = 'pending'
             WHERE r.tournament_id = p_tournament_id
               AND (r.user_id = p_partner_user_id OR r.partner_user_id = p_partner_user_id)
               AND (
                    r.status IN ('registered', 'pending', 'waitlisted')
                    OR (r.status = 'payment_pending' AND p.id IS NOT NULL AND p.expires_at > now())
               )
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_ALREADY_REGISTERED';
        END IF;
        -- UNIQUE(tournament_id, user_id) only covers captains, so check the
        -- caller isn't already somebody else's partner.
        IF EXISTS (
            SELECT 1 FROM tournament_registrations r
             LEFT JOIN lt_registration_payment p
               ON p.tournament_registration_id = r.id AND p.status = 'pending'
             WHERE r.tournament_id   = p_tournament_id
               AND r.partner_user_id = v_caller
               AND (
                    r.status IN ('registered', 'pending', 'waitlisted')
                    OR (r.status = 'payment_pending' AND p.id IS NOT NULL AND p.expires_at > now())
               )
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
        END IF;
    END IF;

    -- ------------------------------------------------- hard rating-band gate
    -- Same rule as tournament_register: organizers live by the band they set,
    -- admins bypass as a support override, and both members of a doubles entry
    -- are checked. Runs before any row is written so nobody pays to be refused.
    v_is_admin := public.is_admin();

    IF NOT v_is_admin THEN
        PERFORM public.lt_assert_rating_band(
            v_caller, v_t.sport_id, v_t.min_rating, v_t.max_rating, false);
        IF v_is_doubles THEN
            PERFORM public.lt_assert_rating_band(
                p_partner_user_id, v_t.sport_id, v_t.min_rating, v_t.max_rating, true);
        END IF;
    END IF;

    -- The caller's existing row. An outstanding organizer invite (pending +
    -- invited_by) lets them pay to claim the reserved slot even when the
    -- tournament isn't in 'open' registration mode.
    SELECT * INTO v_existing
      FROM tournament_registrations
     WHERE tournament_id = p_tournament_id AND user_id = v_caller;
    v_is_invite_accept := v_existing.id IS NOT NULL
                          AND v_existing.status = 'pending'
                          AND v_existing.invited_by IS NOT NULL;

    -- Organizer-removed players are blocked permanently, as in the free path.
    -- Checked before capacity so they get REGISTRATION_REMOVED, not
    -- TOURNAMENT_FULL.
    IF v_existing.id IS NOT NULL AND v_existing.status = 'disqualified' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REGISTRATION_REMOVED';
    END IF;

    -- Paid approval flows (pay vs. approval ordering) are a later slice; the one
    -- non-open path supported here is claiming an organizer invite.
    IF v_t.registration_mode <> 'open' AND NOT v_is_invite_accept THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PAID_REG_MODE_UNSUPPORTED';
    END IF;

    -- Capacity: count everyone else's live slots (active or a non-expired
    -- pending payment). The caller's own row never blocks them.
    SELECT count(*) INTO v_active
      FROM tournament_registrations tr
      LEFT JOIN lt_registration_payment p
        ON p.tournament_registration_id = tr.id AND p.status = 'pending'
     WHERE tr.tournament_id = p_tournament_id
       AND tr.user_id <> v_caller
       AND (
            tr.status IN ('registered', 'pending')
            OR (tr.status = 'payment_pending' AND p.id IS NOT NULL AND p.expires_at > now())
       );
    IF v_active >= v_t.max_participants THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_FULL';
    END IF;

    -- Reuse the caller's existing row if present; block if already confirmed or a
    -- non-invite pending (e.g. approval-mode self-register awaiting the organizer).
    IF v_existing.id IS NOT NULL THEN
        IF v_existing.status = 'registered'
           OR (v_existing.status = 'pending' AND NOT v_is_invite_accept) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
        END IF;

        -- Left without a refund: the entry is still paid.
        IF v_existing.status IN ('withdrawn', 'payment_pending') THEN
            v_pay_id := private.lt_kept_payment(v_existing.id, NULL);
        END IF;
        IF v_pay_id IS NOT NULL THEN
            UPDATE tournament_registrations
               SET status          = 'registered',
                   partner_user_id = p_partner_user_id,
                   terms_version   = p_terms_version,
                   terms_accepted_at = CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END,
                   withdrawn_at    = NULL,
                   version         = version + 1,
                   updated_at      = now()
             WHERE id = v_existing.id;
            UPDATE lt_registration_payment
               SET status = 'cancelled', updated_at = now()
             WHERE tournament_registration_id = v_existing.id AND status = 'pending';
            INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
            VALUES ('registration', v_existing.id, 'return_already_paid', v_caller,
                    jsonb_build_object('payment_id', v_pay_id, 'terms_version', p_terms_version));

            SELECT * INTO v_psa FROM player_stripe_account WHERE player_id = v_t.organizer_id;
            payment_id                  := v_pay_id;
            registration_id             := v_existing.id;
            entry_cents                 := v_t.entry_fee_cents;
            entry_tax_cents             := 0;
            service_fee_cents           := 0;
            fee_tax_cents               := 0;
            amount_charged_cents        := 0;
            credit_applied_cents        := 0;
            organizer_amount_cents      := 0;
            fee_payer                   := v_t.fee_payer;
            payout_timing               := v_t.payout_timing;
            currency                    := v_t.currency;
            organizer_id                := v_t.organizer_id;
            organizer_stripe_account_id := v_psa.stripe_account_id;
            organizer_onboarded         := COALESCE(v_psa.onboarding_completed, false);
            RETURN NEXT;
            RETURN;
        END IF;

        UPDATE tournament_registrations
           SET status          = 'payment_pending',
               partner_user_id = p_partner_user_id,
               terms_version   = p_terms_version,
               terms_accepted_at = CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END,
               withdrawn_at    = NULL,
               version         = version + 1,
               updated_at      = now()
         WHERE id = v_existing.id
        RETURNING * INTO v_reg;

        -- Supersede any still-open pending payment for this registration.
        UPDATE lt_registration_payment
           SET status = 'cancelled', updated_at = now()
         WHERE tournament_registration_id = v_reg.id AND status = 'pending';
    ELSE
        INSERT INTO tournament_registrations (
            tournament_id, user_id, partner_user_id, status,
            terms_version, terms_accepted_at
        )
        VALUES (
            p_tournament_id, v_caller, p_partner_user_id, 'payment_pending',
            p_terms_version, CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END
        )
        RETURNING * INTO v_reg;
    END IF;

    -- Resolve the effective fee (+ tax on it) and snapshot the breakdown.
    SELECT * INTO v_pol FROM public.resolve_service_fee_policy(
        v_t.organizer_id, v_t.fee_pct_bps_override, v_t.fee_flat_cents_override, v_t.fee_cap_cents_override);
    v_fee     := public.compute_service_fee_cents(v_t.entry_fee_cents, v_pol.pct_bps, v_pol.flat_cents, v_pol.cap_cents);
    v_fee_tax := public.compute_fee_tax_cents(v_fee);

    -- Entry tax, on the LISTED entry, before credit. 'none' and 'included'
    -- both leave v_entry_chg at the listed price, so the charge is unchanged.
    v_entry_tax := public.compute_entry_tax_cents(v_t.entry_fee_cents, v_t.entry_tax_mode);
    v_entry_chg := public.lt_entry_charged_cents(v_t.entry_fee_cents, v_entry_tax, v_t.entry_tax_mode);

    IF v_t.fee_payer = 'player_pays' THEN
        v_total := v_entry_chg + v_fee + v_fee_tax;
        v_org   := v_entry_chg;
    ELSE
        v_total := v_entry_chg;
        v_org   := GREATEST(v_entry_chg - v_fee - v_fee_tax, 0);
    END IF;

    -- Referral credit — Rallia-run (house) events only. Reserved BEFORE the
    -- ledger insert against a pre-generated payment id (the redemption FK is
    -- deferred), so the ledger row is written exactly once, with final
    -- amounts. reserve_player_credit locks the credit rows, so two
    -- concurrent registrations can't double-spend; the floor keeps a partial
    -- draw clear of Stripe's application-fee minimum.
    v_pay_id := gen_random_uuid();
    IF EXISTS (SELECT 1 FROM profile pr WHERE pr.id = v_t.organizer_id AND pr.is_house_organizer) THEN
        v_credit := public.reserve_player_credit(v_caller, v_pay_id, v_total, v_fee + v_fee_tax);
        IF v_credit > 0 THEN
            v_total := v_total - v_credit;
            v_org   := GREATEST(v_org - v_credit, 0);
        END IF;
    END IF;

    -- A credit Rallia grants and nobody reimburses is a price reduction, so
    -- the entry tax rides on what the player actually pays for the entry, not
    -- on the listed price. The floor keeps fee + fee tax out of the credit, so
    -- everything drawn came off the entry side. Carved out of the paid amount
    -- in both modes: a fully covered registration carries no tax at all.
    IF v_credit > 0 AND v_t.entry_tax_mode <> 'none' THEN
        v_entry_tax := public.compute_entry_tax_cents(
            GREATEST(v_entry_chg - v_credit, 0), 'included');
    END IF;

    INSERT INTO lt_registration_payment (
        id, tournament_registration_id, payer_user_id, organizer_id,
        entry_cents, entry_tax_cents, entry_tax_mode,
        service_fee_cents, fee_tax_cents, fee_payer,
        amount_charged_cents, credit_applied_cents, organizer_amount_cents, currency,
        payout_timing, status, expires_at
    ) VALUES (
        v_pay_id, v_reg.id, v_caller, v_t.organizer_id,
        v_t.entry_fee_cents, v_entry_tax, v_t.entry_tax_mode,
        v_fee, v_fee_tax, v_t.fee_payer,
        v_total, v_credit, v_org, v_t.currency,
        v_t.payout_timing, 'pending', now() + interval '15 minutes'
    );

    SELECT * INTO v_psa FROM player_stripe_account WHERE player_id = v_t.organizer_id;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('registration', v_reg.id, 'begin_paid_registration', v_caller,
            jsonb_build_object('payment_id', v_pay_id, 'amount_charged_cents', v_total, 'invite_accept', v_is_invite_accept,
                               'terms_version', p_terms_version));

    payment_id                  := v_pay_id;
    registration_id             := v_reg.id;
    entry_cents                 := v_t.entry_fee_cents;
    entry_tax_cents             := v_entry_tax;
    service_fee_cents           := v_fee;
    fee_tax_cents               := v_fee_tax;
    amount_charged_cents        := v_total;
    credit_applied_cents        := v_credit;
    organizer_amount_cents      := v_org;
    fee_payer                   := v_t.fee_payer;
    payout_timing               := v_t.payout_timing;
    currency                    := v_t.currency;
    organizer_id                := v_t.organizer_id;
    organizer_stripe_account_id := v_psa.stripe_account_id;
    organizer_onboarded         := COALESCE(v_psa.onboarding_completed, false);
    RETURN NEXT;
END;
$function$;
