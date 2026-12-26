-- ============================================================================
-- The game feedback form promises anonymity. Only the author may read an answer.
--   1. match_feedback: rows were readable by the rated player and by anyone with
--      a participant row on the game, reviewer_id and comments included.
--   2. match_participant: match_outcome ("opponent didn't show up") and the
--      cancellation note sit on the author's row, readable by every player and,
--      on public games, by guests. They move to an owner-only table once final.
-- Installed apps keep writing the same columns; a trigger moves the values.
-- Admin tools read with the service role and are unaffected by the policies.
-- ============================================================================

ALTER POLICY match_feedback_select ON public.match_feedback
  USING (reviewer_id = (SELECT auth.uid()));

CREATE TABLE public.match_outcome_answer (
  participant_id      uuid PRIMARY KEY REFERENCES public.match_participant(id) ON DELETE CASCADE,
  player_id           uuid NOT NULL,
  outcome             public.match_outcome_enum,
  cancellation_reason public.cancellation_reason_enum,
  cancellation_notes  text,
  updated_at          timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE public.match_outcome_answer IS
  'Private copy of what a player answered about how a game went. Readable by that player and the service role only.';

ALTER TABLE public.match_outcome_answer ENABLE ROW LEVEL SECURITY;

CREATE POLICY match_outcome_answer_select_own ON public.match_outcome_answer
  FOR SELECT TO authenticated
  USING (player_id = (SELECT auth.uid()));

REVOKE ALL ON public.match_outcome_answer FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.match_outcome_answer TO authenticated;
GRANT ALL ON public.match_outcome_answer TO service_role;

CREATE FUNCTION public.match_participant_hide_outcome()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  INSERT INTO public.match_outcome_answer AS a
    (participant_id, player_id, outcome, cancellation_reason, cancellation_notes)
  VALUES (NEW.id, NEW.player_id, NEW.match_outcome, NEW.cancellation_reason, NEW.cancellation_notes)
  ON CONFLICT (participant_id) DO UPDATE SET
    outcome             = COALESCE(EXCLUDED.outcome, a.outcome),
    cancellation_reason = COALESCE(EXCLUDED.cancellation_reason, a.cancellation_reason),
    cancellation_notes  = COALESCE(EXCLUDED.cancellation_notes, a.cancellation_notes),
    updated_at          = now();

  NEW.match_outcome := NULL;
  NEW.cancellation_reason := NULL;
  NEW.cancellation_notes := NULL;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.match_participant_hide_outcome() FROM PUBLIC, anon, authenticated;

-- 'played' stays visible until the form is finished: the app resumes from it.
CREATE TRIGGER match_participant_hide_outcome
  BEFORE UPDATE OF match_outcome, feedback_completed, cancellation_reason, cancellation_notes
  ON public.match_participant
  FOR EACH ROW
  WHEN (
    NEW.match_outcome IN ('mutual_cancel', 'opponent_no_show')
    OR (
      NEW.feedback_completed
      AND (NEW.match_outcome IS NOT NULL
           OR NEW.cancellation_reason IS NOT NULL
           OR NEW.cancellation_notes IS NOT NULL)
    )
  )
  EXECUTE FUNCTION public.match_participant_hide_outcome();

-- Existing answers go through the same trigger.
UPDATE public.match_participant
   SET match_outcome = match_outcome
 WHERE match_outcome IN ('mutual_cancel', 'opponent_no_show')
    OR (feedback_completed
        AND (match_outcome IS NOT NULL
             OR cancellation_reason IS NOT NULL
             OR cancellation_notes IS NOT NULL));

-- Same body as 20260817140000_review_prompt_feedback_trigger.sql; the outcome now comes from the private table.
CREATE OR REPLACE FUNCTION public.review_prompt_eligibility()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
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
             OR mp.showed_up IS FALSE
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
$$;
