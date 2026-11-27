-- ============================================================================
-- Tournaments — a final settled by walkover or retirement completes the event
-- ============================================================================
-- lt_advance_tournament_winner flips the tournament to 'completed' once the
-- final row carries a winner, but it only accepted status = 'completed'. The
-- organizer override (20260825120000) and the deadline ladder (20260831130000)
-- both write 'walkover' / 'retired' on the row and then call this function, so
-- a final settled that way left the tournament 'in_progress' forever: no
-- completed_at, no ranking points (the award trigger fires on the transition),
-- no champion in the series view, and lt_release_candidates never released the
-- organizer's payout. Série 2 Montréal Intermédiaire hit it on 2026-09-18.
--
-- Body is 20260810170100's definition with the status check widened to the
-- three terminal outcomes that name a winner. 'cancelled' stays out: a bracket
-- row cannot be cancelled (CANCEL_NEEDS_BRACKET_OUTCOME) and a double walkover
-- completes the tournament on its own path (lt_advance_double_walkover).
--
-- The backfill at the end flips any tournament already stranded this way. The
-- same UPDATE the function performs, so the completed_at stamp, the ranking
-- award and the champion notification fire exactly as they would have.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.lt_advance_tournament_winner(
    p_tournament_match_id  uuid,
    p_winner_registration_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_curr        tournament_matches;
    v_next        tournament_matches;
    v_curr_winner uuid := p_winner_registration_id;
    v_other_bye   boolean;
    v_other_reg   uuid;
    v_tournament  tournaments;
BEGIN
    SELECT * INTO v_curr FROM tournament_matches WHERE id = p_tournament_match_id;
    IF v_curr.id IS NULL THEN
        RETURN;
    END IF;

    -- Pool matches advance nobody and never lock the bracket; standings are
    -- derived from the rows themselves (F2).
    IF v_curr.bracket_side = 'pool' THEN
        RETURN;
    END IF;

    SELECT * INTO v_tournament FROM tournaments WHERE id = v_curr.tournament_id;

    IF v_tournament.bracket_locked_at IS NULL THEN
        UPDATE tournaments
           SET bracket_locked_at = now(),
               updated_at        = now()
         WHERE id = v_tournament.id;
    END IF;

    WHILE v_curr.next_match_id IS NOT NULL LOOP
        SELECT * INTO v_next FROM tournament_matches
         WHERE id = v_curr.next_match_id FOR UPDATE;

        IF v_curr.next_match_slot = 1 THEN
            UPDATE tournament_matches
               SET player1_registration_id = v_curr_winner,
                   player1_is_bye          = false,
                   version                 = version + 1,
                   updated_at              = now()
             WHERE id = v_next.id;
        ELSE
            UPDATE tournament_matches
               SET player2_registration_id = v_curr_winner,
                   player2_is_bye          = false,
                   version                 = version + 1,
                   updated_at              = now()
             WHERE id = v_next.id;
        END IF;

        SELECT * INTO v_next FROM tournament_matches WHERE id = v_next.id;

        IF v_curr.next_match_slot = 1 THEN
            v_other_bye := v_next.player2_is_bye;
            v_other_reg := v_next.player2_registration_id;
        ELSE
            v_other_bye := v_next.player1_is_bye;
            v_other_reg := v_next.player1_registration_id;
        END IF;

        IF v_other_bye AND v_other_reg IS NULL THEN
            UPDATE tournament_matches
               SET winner_registration_id = v_curr_winner,
                   status                 = 'completed',
                   version                = version + 1,
                   updated_at             = now()
             WHERE id = v_next.id
            RETURNING * INTO v_next;
            v_curr := v_next;
        ELSE
            PERFORM public.lt_notify_tournament_match_ready(v_next.id);
            EXIT;
        END IF;
    END LOOP;

    IF EXISTS (
        SELECT 1 FROM tournament_matches m
         WHERE m.tournament_id = v_tournament.id
           AND m.next_match_id IS NULL
           AND m.bracket_side = 'main'
           AND m.status IN ('completed', 'walkover', 'retired')
           AND m.winner_registration_id IS NOT NULL
    ) THEN
        UPDATE tournaments
           SET status     = 'completed',
               version    = version + 1,
               updated_at = now()
         WHERE id = v_tournament.id
           AND status = 'in_progress';
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.lt_advance_tournament_winner(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lt_advance_tournament_winner(uuid, uuid) TO service_role;

-- Backfill: tournaments whose final already ended by walkover or retirement.
UPDATE tournaments t
   SET status     = 'completed',
       version    = version + 1,
       updated_at = now()
 WHERE t.status = 'in_progress'
   AND EXISTS (
        SELECT 1 FROM tournament_matches m
         WHERE m.tournament_id = t.id
           AND m.next_match_id IS NULL
           AND m.bracket_side = 'main'
           AND m.status IN ('walkover', 'retired')
           AND m.winner_registration_id IS NOT NULL
   );
