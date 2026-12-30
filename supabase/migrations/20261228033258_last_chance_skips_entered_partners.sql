-- A player entered by their doubles partner is entered too.
CREATE OR REPLACE FUNCTION public.process_tournament_closing_soon_fanout(p_batch_size int DEFAULT 250)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  c_max_attempts constant int := 5;
  v_job record;
  v_t record;
  v_spots integer;
  v_batch_count integer := 0;
  v_last uuid;
  v_tz text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('tournament_closing_soon_fanout')) THEN
    RETURN 0;
  END IF;

  SELECT * INTO v_job
  FROM public.tournament_closing_fanout_job
  WHERE status = 'pending'
  ORDER BY id
  LIMIT 1;

  IF v_job IS NULL THEN
    RETURN 0;
  END IF;

  IF v_job.attempts >= c_max_attempts THEN
    UPDATE public.tournament_closing_fanout_job
       SET status = 'error', last_error = 'max attempts reached', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  SELECT t.*, sp.name AS sport_name INTO v_t
  FROM public.tournaments t
  JOIN public.sport sp ON sp.id = t.sport_id
  WHERE t.id = v_job.tournament_id;

  -- Gone, no longer open, or past the deadline: close the job quietly.
  IF v_t IS NULL
     OR v_t.status <> 'registration_open'
     OR v_t.registration_closes_at IS NULL
     OR v_t.registration_closes_at <= now()
  THEN
    UPDATE public.tournament_closing_fanout_job
       SET status = 'done', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  v_tz := public.resolve_timezone(
    (SELECT f.timezone FROM public.facility f WHERE f.id = v_t.facility_id), v_t.market_id);

  SELECT GREATEST(0, v_t.max_participants - count(*)) INTO v_spots
  FROM public.tournament_registrations tr
  WHERE tr.tournament_id = v_t.id
    AND tr.status IN ('registered', 'pending', 'payment_pending');

  -- Full draw: nothing to sell.
  IF v_spots <= 0 THEN
    UPDATE public.tournament_closing_fanout_job
       SET status = 'done', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  BEGIN
    WITH batch AS (
      SELECT n.user_id
      FROM public.notification n
      WHERE n.type = 'tournament_registration_open'
        AND n.target_id = v_t.id
        AND (v_job.last_player_id IS NULL OR n.user_id > v_job.last_player_id)
        AND n.user_id != v_t.organizer_id
        AND NOT EXISTS (
          SELECT 1 FROM public.tournament_registrations tr
          WHERE tr.tournament_id = v_t.id
            AND (tr.user_id = n.user_id
                 OR (tr.partner_user_id = n.user_id AND tr.status <> 'withdrawn'))
        )
        AND NOT EXISTS (
          SELECT 1 FROM public.notification n2
          WHERE n2.user_id = n.user_id
            AND n2.type = 'tournament_registration_closing_soon'
            AND n2.target_id = v_t.id
        )
      ORDER BY n.user_id
      LIMIT p_batch_size
    ),
    ins AS (
      INSERT INTO public.notification (user_id, type, title, body, payload, target_id, priority)
      SELECT
        b.user_id,
        'tournament_registration_closing_soon',
        CASE WHEN public.lt_user_is_fr(b.user_id)
          THEN 'Dernière chance · ' || v_t.name
          ELSE 'Last chance · ' || v_t.name
        END,
        CASE WHEN public.lt_user_is_fr(b.user_id)
          THEN 'Les inscriptions ferment le '
            || public.lt_format_date_fr(v_t.registration_closes_at, v_tz)
            || '. Il reste ' || v_spots
            || CASE WHEN v_spots = 1 THEN ' place' ELSE ' places' END
            || '. Inscris-toi vite!'
          ELSE 'Registration closes '
            || to_char(v_t.registration_closes_at AT TIME ZONE v_tz, 'FMMon DD')
            || '. ' || v_spots
            || CASE WHEN v_spots = 1 THEN ' spot' ELSE ' spots' END
            || ' left. Tap to register.'
        END,
        jsonb_build_object(
          'tournamentId', v_t.id,
          'tournamentName', v_t.name,
          'sportName', COALESCE(v_t.sport_name, ''),
          'spotsLeft', v_spots,
          'closesAt', v_t.registration_closes_at
        ),
        v_t.id,
        'high'
      FROM batch b
      RETURNING user_id
    )
    SELECT count(*),
           (SELECT i2.user_id FROM ins i2 ORDER BY i2.user_id DESC LIMIT 1)
      INTO v_batch_count, v_last
      FROM ins;

    IF v_batch_count < p_batch_size THEN
      UPDATE public.tournament_closing_fanout_job
         SET status = 'done',
             notified_count = notified_count + COALESCE(v_batch_count, 0),
             last_player_id = COALESCE(v_last, last_player_id),
             updated_at = now()
       WHERE id = v_job.id;
    ELSE
      UPDATE public.tournament_closing_fanout_job
         SET notified_count = notified_count + v_batch_count,
             last_player_id = v_last,
             updated_at = now()
       WHERE id = v_job.id;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    UPDATE public.tournament_closing_fanout_job
       SET attempts = attempts + 1, last_error = SQLERRM, updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END;

  RETURN COALESCE(v_batch_count, 0);
END;
$$;
REVOKE ALL ON FUNCTION public.process_tournament_closing_soon_fanout(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_tournament_closing_soon_fanout(int) TO service_role;
