-- Cancel total without players already removed, standings that drop them at once,
-- and the score notice in tu. Signatures unchanged, so grants stay.

CREATE OR REPLACE FUNCTION public.season_close_preview(p_season_id uuid)
 RETURNS TABLE(will_refund boolean, paid_count integer, card_cents bigint, credit_cents bigint, currency character varying)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (public.is_admin() OR EXISTS (SELECT 1 FROM seasons s WHERE s.id = p_season_id AND public.is_league_organizer(s.league_id))) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    RETURN QUERY
    SELECT count(*) > 0 AND NOT private.season_was_played(p_season_id),
           count(*)::integer,
           COALESCE(sum(public.lt_card_back_cents(p)), 0)::bigint,
           COALESCE(sum(public.lt_credit_back_cents(p)), 0)::bigint,
           max(p.currency)::varchar(3)
      FROM lt_registration_payment p
     WHERE p.season_id = p_season_id
       AND public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0
       -- Removed players get theirs back whatever happens to the season.
       AND NOT EXISTS (SELECT 1 FROM season_members sm
                        WHERE sm.id = p.season_user_id AND sm.status = 'disqualified'
                          AND private.lt_owed_on_removal(p));
END;
$function$;

CREATE OR REPLACE FUNCTION public.lt_cancel_refund_preview(p_tournament_id uuid)
RETURNS TABLE(paid_count integer, card_cents bigint, credit_cents bigint, currency character varying)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (public.is_tournament_organizer(p_tournament_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    -- The tournament leg of lt_cancel_refund_candidates, without the removed-player leg,
    -- which is refunded whatever happens to the tournament.
    RETURN QUERY
    SELECT COUNT(*)::integer,
           COALESCE(SUM(public.lt_card_back_cents(p)), 0)::bigint,
           COALESCE(SUM(public.lt_credit_back_cents(p)), 0)::bigint,
           MAX(p.currency)::varchar(3)
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
     WHERE r.tournament_id = p_tournament_id
       AND public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0
       AND NOT (r.status = 'disqualified' AND r.forfeited_at IS NULL AND private.lt_owed_on_removal(p));
END;
$function$;

CREATE OR REPLACE FUNCTION public.tg_season_member_left()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' OR OLD.status IN ('enrolled', 'pending') THEN
        PERFORM private.lt_drop_coming_weeks(ARRAY[NEW.season_id], NEW.user_id);
        IF EXISTS (SELECT 1 FROM seasons WHERE id = NEW.season_id AND status = 'open') THEN
            PERFORM public.recalc_season_ranking(NEW.season_id);
        END IF;
    END IF;
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.tg_league_member_left()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM private.lt_drop_coming_weeks(
        ARRAY(SELECT id FROM seasons WHERE league_id = NEW.league_id AND status = 'open'),
        NEW.user_id);
    PERFORM public.recalc_season_ranking(id)
       FROM seasons WHERE league_id = NEW.league_id AND status = 'open';
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.notify_match_result_declared(p_result_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_mr    match_result;
    v_by    text;
    v_when  timestamptz;
    v_hours int;
    v_rows  jsonb;
BEGIN
    SELECT * INTO v_mr FROM match_result WHERE id = p_result_id;
    IF v_mr.id IS NULL THEN RETURN; END IF;

    SELECT COALESCE(p.display_name, p.first_name, 'Un joueur') INTO v_by
      FROM profile p WHERE p.id = v_mr.submitted_by;
    v_when  := v_mr.confirmation_deadline;
    -- The copy names the window it was actually given, not a constant.
    v_hours := GREATEST(1, round(extract(epoch FROM (COALESCE(v_when, now() + interval '48 hours') - now())) / 3600))::int;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', mp.player_id,
        'type', 'score_confirmation',
        'target_id', v_mr.match_id,
        'title', CASE WHEN public.lt_user_is_fr(mp.player_id)
                   THEN 'Le score a été inscrit' ELSE 'The score was recorded' END,
        'body', CASE WHEN public.lt_user_is_fr(mp.player_id)
                  THEN v_by || ' a inscrit le score de la partie. Il fait foi. Si ce n''est pas ça, tu as ' || v_hours || ' h pour le contester.'
                  ELSE v_by || ' recorded the score of your game. It stands. If that is not right, you have ' || v_hours || 'h to contest it.' END,
        'payload', jsonb_build_object(
            'matchId', v_mr.match_id,
            'matchResultId', v_mr.id,
            'contestDeadline', v_when
        ),
        'priority', 'high'
    ))
    INTO v_rows
    FROM match_participant mp
   WHERE mp.match_id = v_mr.match_id
     AND mp.player_id <> v_mr.submitted_by
     AND mp.status = 'joined';

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;
END;
$$;
