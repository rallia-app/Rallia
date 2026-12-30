-- A weekly series repeats a game of its owner. Its owner may only stop it.
REVOKE UPDATE ON public.match_recurrence FROM anon, authenticated;
GRANT UPDATE (stopped_at, stopped_by) ON public.match_recurrence TO authenticated;

ALTER POLICY match_insert ON public.match
  WITH CHECK (created_by = (SELECT auth.uid())
    AND (recurrence_id IS NULL OR EXISTS (
      SELECT 1 FROM public.match_recurrence r WHERE r.id = match.recurrence_id AND r.created_by = (SELECT auth.uid()))));

-- A proposed time stays with its game and its author.
REVOKE UPDATE ON public.match_time_suggestion FROM anon, authenticated;
GRANT UPDATE (status, resolved_at, resolved_by) ON public.match_time_suggestion TO authenticated;

ALTER POLICY match_time_suggestion_insert ON public.match_time_suggestion
  WITH CHECK (suggester_id = (SELECT auth.uid())
    AND status = 'pending' AND resolved_at IS NULL AND resolved_by IS NULL
    AND public.is_match_participant(match_id, (SELECT auth.uid()))
    AND NOT public.is_match_creator(match_id, (SELECT auth.uid())));

ALTER POLICY match_time_suggestion_update_suggester ON public.match_time_suggestion
  WITH CHECK (suggester_id = (SELECT auth.uid()) AND status IN ('pending', 'withdrawn'));

CREATE OR REPLACE FUNCTION public.generate_recurring_matches()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_count  int := 0;
  v_new_id uuid;
  v_next   date;
  r        record;
BEGIN
  FOR r IN
    SELECT
      rec.id              AS recurrence_id,
      rec.interval_weeks,
      rec.template_match_id,
      last_occ.match_date AS last_date
    FROM public.match_recurrence rec
    JOIN LATERAL (
      SELECT m.match_date, m.end_time, m.timezone
      FROM public.match m
      WHERE m.recurrence_id = rec.id
      ORDER BY m.match_date DESC
      LIMIT 1
    ) last_occ ON TRUE
    WHERE rec.stopped_at IS NULL
      AND EXISTS (SELECT 1 FROM public.match own
                   WHERE own.id = rec.template_match_id AND own.created_by = rec.created_by)
      -- A cancelled occurrence still ends on the clock, so cancelling one week
      -- does not kill the series.
      AND (last_occ.match_date + last_occ.end_time)
            AT TIME ZONE coalesce(last_occ.timezone, 'UTC') <= now()
    LIMIT 200
  LOOP
    v_next   := r.last_date + (r.interval_weeks * 7);
    v_new_id := NULL;

    WHILE v_next < CURRENT_DATE LOOP
      v_next := v_next + (r.interval_weeks * 7);
    END LOOP;

    INSERT INTO public.match (
      recurrence_id, generated_at,
      sport_id, created_by, match_date, start_time, end_time, timezone,
      format, player_expectation, duration, custom_duration_minutes,
      location_type, facility_id, location_name, location_address,
      custom_latitude, custom_longitude,
      court_status, is_court_free, cost_split_type, estimated_cost,
      min_rating_score_id, preferred_opponent_gender,
      visibility, visible_in_groups, visible_in_communities, join_mode, notes
    )
    SELECT
      r.recurrence_id, now(),
      t.sport_id, t.created_by, v_next, t.start_time, t.end_time, t.timezone,
      t.format, t.player_expectation, t.duration, t.custom_duration_minutes,
      t.location_type, t.facility_id, t.location_name, t.location_address,
      t.custom_latitude, t.custom_longitude,
      -- Never inherit a booking: court_id, booking_id and 'reserved' are all
      -- dropped. That unbooked state is what the court-opened alert watches.
      CASE WHEN t.location_type = 'facility'
           THEN 'to_reserve'::public.court_status_enum END,
      t.is_court_free, t.cost_split_type, t.estimated_cost,
      t.min_rating_score_id, t.preferred_opponent_gender,
      t.visibility, t.visible_in_groups, t.visible_in_communities, t.join_mode, t.notes
    FROM public.match t
    WHERE t.id = r.template_match_id
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_new_id;

    IF v_new_id IS NOT NULL THEN
      UPDATE public.match_recurrence
         SET last_generated_at = now()
       WHERE id = r.recurrence_id;
      v_count := v_count + 1;
    END IF;
  END LOOP;

  RETURN v_count;
END;
$function$;
