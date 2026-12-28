-- The organizer is told when a tournament without a draw will be cancelled, and
-- cancellation notices start with the refund, which long names used to push out of view.

-- When the no-draw rule will cancel this tournament, or NULL if it does not apply.
CREATE FUNCTION private.lt_undrawn_cancel_at(t public.tournaments)
 RETURNS timestamptz
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT GREATEST(t.start_date, s.updated_at) + interval '7 days'
      FROM public.feature_switch s
     WHERE s.key = 'cancel_undrawn_tournaments' AND s.enabled
       AND t.status = 'registration_closed'
       AND t.entry_fee_cents > 0
       AND NOT EXISTS (SELECT 1 FROM public.tournament_matches m WHERE m.tournament_id = t.id);
$function$;

CREATE FUNCTION private.lt_when_text(p_at timestamptz, p_tz text, p_fr boolean)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    SELECT CASE WHEN p_fr
                THEN public.lt_format_date_fr(p_at, p_tz) || to_char(p_at AT TIME ZONE p_tz, '" à "FMHH24" h"')
                     || CASE WHEN extract(minute FROM p_at AT TIME ZONE p_tz) = 0 THEN ''
                             ELSE to_char(p_at AT TIME ZONE p_tz, '" "MI') END
                ELSE to_char(p_at AT TIME ZONE p_tz, 'FMMonth FMDD" at "FMHH12:MI AM') END;
$function$;

-- What a payer keeps paying once the entry is given back: the service fee, if there was one.
CREATE FUNCTION private.lt_keeps_service_fee(p public.lt_registration_payment)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    SELECT p.amount_charged_cents + p.credit_applied_cents
           > p.refund_amount_cents + p.credit_refund_cents + public.lt_card_back_cents(p) + public.lt_credit_back_cents(p);
$function$;

-- "Remboursement : 15,00 $ (sans les frais de service). " for a player of a cancelled event, or ''.
CREATE OR REPLACE FUNCTION private.lt_cancel_refund_text(p_user_id uuid, p_tournament_id uuid, p_season_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    WITH due AS (
        SELECT COALESCE(sum(public.lt_card_back_cents(p)), 0) AS card,
               COALESCE(sum(public.lt_credit_back_cents(p)), 0) AS credit,
               max(p.currency)::text AS cur, public.lt_user_is_fr(p_user_id) AS fr,
               bool_or(private.lt_keeps_service_fee(p)) FILTER (WHERE public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0) AS fee
          FROM public.lt_registration_payment p
          LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
         WHERE p.payer_user_id = p_user_id
           AND (r.tournament_id = p_tournament_id OR p.season_id = p_season_id)
           -- Nothing is promised while the bank decides.
           AND p.dispute_status IS DISTINCT FROM 'open'
    )
    SELECT CASE WHEN card + credit = 0 THEN '' ELSE
               CASE WHEN card = 0 THEN CASE WHEN fr THEN 'Crédit rendu : ' ELSE 'Credit returned: ' END || private.lt_money_text(credit, cur, fr)
                    ELSE CASE WHEN fr THEN 'Remboursement : ' ELSE 'Refund: ' END || private.lt_money_text(card, cur, fr)
                         || CASE WHEN credit = 0 THEN ''
                                 WHEN fr THEN ', plus ' || private.lt_money_text(credit, cur, fr) || ' en crédit'
                                 ELSE ', plus ' || private.lt_money_text(credit, cur, fr) || ' in credit' END END
               || CASE WHEN NOT fee THEN '' WHEN fr THEN ' (sans les frais de service)' ELSE ' (service fee not included)' END
               || '. ' END
      FROM due;
$function$;

-- Same as 20261227235708, with the refund first in the cancellation.
CREATE OR REPLACE FUNCTION public.notify_tournament_lifecycle()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_rows jsonb;
  v_champion_name text;
BEGIN
  -- A) Bracket published: every member of every registered entry gets their
  --    round-1 matchup (or bye notice).
  IF OLD.status = 'registration_closed' AND NEW.status = 'in_progress' THEN
    -- A pool tournament publishes POOLS at this transition, not a knockout
    -- tree. Its round_number = 1 rows are pool games, so the single-elimination
    -- copy below would announce "round 1 vs X", and the join would silently
    -- skip whoever sits out round 1 in an odd pool. Hand off instead.
    IF NEW.bracket_type = 'pool_knockout' THEN
      PERFORM public.lt_notify_pools_published(NEW.id);
      RETURN NEW;
    END IF;

    SELECT jsonb_agg(jsonb_build_object(
      'user_id', r1.player_id,
      'type', 'tournament_bracket_published',
      'target_id', NEW.id,
      'title', CASE WHEN public.lt_user_is_fr(r1.player_id)
                 THEN 'Tableau dévoilé' ELSE 'Bracket published' END,
      'body', CASE WHEN public.lt_user_is_fr(r1.player_id)
                THEN CASE WHEN r1.opp_reg IS NULL
                       THEN NEW.name || ' : tu sautes le tour 1 et passes directement au suivant.'
                       ELSE NEW.name || ' : tour 1 contre '
                            || coalesce(public.lt_registration_display_name(r1.opp_reg), 'ton adversaire') || '.'
                     END
                ELSE CASE WHEN r1.opp_reg IS NULL
                       THEN NEW.name || ': you have a bye in round 1 and advance automatically.'
                       ELSE NEW.name || ': round 1 vs '
                            || coalesce(public.lt_registration_display_name(r1.opp_reg), 'your opponent') || '.'
                     END
              END,
      'payload', jsonb_build_object(
        'tournamentId', NEW.id,
        'tournamentName', NEW.name,
        'round', 1,
        'opponentRegistrationId', r1.opp_reg,
        'opponentName', public.lt_registration_display_name(r1.opp_reg)
      ),
      'priority', 'high'
    ))
    INTO v_rows
    FROM (
      SELECT mem.player_id,
             CASE WHEN tm.player1_registration_id = mem.reg_id
                  THEN tm.player2_registration_id
                  ELSE tm.player1_registration_id
             END AS opp_reg
      FROM (
        SELECT r.id AS reg_id, m AS player_id
        FROM tournament_registrations r
        CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) m
        WHERE r.tournament_id = NEW.id AND r.status = 'registered'
      ) mem
      JOIN tournament_matches tm
        ON tm.tournament_id = NEW.id
       AND tm.round_number = 1
       AND mem.reg_id IN (tm.player1_registration_id, tm.player2_registration_id)
    ) r1;

    IF v_rows IS NOT NULL THEN
      PERFORM insert_notifications(v_rows);
    END IF;

  -- B) Cancelled: everyone with an invested entry, urgent.
  ELSIF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    SELECT jsonb_agg(jsonb_build_object(
      'user_id', mem.player_id,
      'type', 'tournament_cancelled',
      'target_id', NEW.id,
      'title', CASE WHEN public.lt_user_is_fr(mem.player_id)
                 THEN 'Tournoi annulé' ELSE 'Tournament cancelled' END,
      'body', private.lt_cancel_refund_text(mem.player_id, NEW.id, NULL)
              || CASE WHEN public.lt_user_is_fr(mem.player_id)
                THEN NEW.name || ' a été annulé'
                     || coalesce(' : ' || private.lt_cancel_reason_text(NEW.cancelled_reason, true), '')
                     || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, true) ~ '[.!?]$' THEN '' ELSE '.' END
                ELSE NEW.name || ' has been cancelled'
                     || coalesce(': ' || private.lt_cancel_reason_text(NEW.cancelled_reason, false), '')
                     || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, false) ~ '[.!?]$' THEN '' ELSE '.' END
              END,
      'payload', jsonb_build_object(
        'tournamentId', NEW.id,
        'tournamentName', NEW.name,
        'reason', NEW.cancelled_reason
      ),
      'priority', 'urgent'
    ))
    INTO v_rows
    FROM (
      SELECT DISTINCT m AS player_id
      FROM tournament_registrations r
      CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) m
      WHERE r.tournament_id = NEW.id
        AND r.status IN ('registered', 'pending', 'waitlisted')
      UNION
      SELECT private.lt_cancel_payers(NEW.id, NULL)
    ) mem
    WHERE mem.player_id IS DISTINCT FROM v_actor;

    IF v_rows IS NOT NULL THEN
      PERFORM insert_notifications(v_rows);
    END IF;

  -- C) Completed: champion announcement to all registered entries.
  ELSIF OLD.status = 'in_progress' AND NEW.status = 'completed' THEN
    SELECT public.lt_registration_display_name(fm.winner_registration_id)
      INTO v_champion_name
      FROM tournament_matches fm
     WHERE fm.tournament_id = NEW.id
       AND fm.next_match_id IS NULL
       AND fm.bracket_side = 'main'
       AND fm.winner_registration_id IS NOT NULL
     LIMIT 1;

    SELECT jsonb_agg(jsonb_build_object(
      'user_id', mem.player_id,
      'type', 'tournament_completed',
      'target_id', NEW.id,
      'title', CASE WHEN public.lt_user_is_fr(mem.player_id)
                 THEN 'Tournoi terminé' ELSE 'Tournament complete' END,
      'body', CASE WHEN public.lt_user_is_fr(mem.player_id)
                THEN NEW.name || ' est terminé. Vainqueur : '
                     || coalesce(v_champion_name, 'à confirmer') || '. Merci d''avoir joué!'
                ELSE NEW.name || ' has wrapped up. Champion: '
                     || coalesce(v_champion_name, 'to be announced') || '. Thanks for playing!'
              END,
      'payload', jsonb_build_object(
        'tournamentId', NEW.id,
        'tournamentName', NEW.name,
        'championName', v_champion_name
      ),
      'priority', 'normal'
    ))
    INTO v_rows
    FROM (
      SELECT DISTINCT m AS player_id
      FROM tournament_registrations r
      CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) m
      WHERE r.tournament_id = NEW.id AND r.status = 'registered'
    ) mem;

    IF v_rows IS NOT NULL THEN
      PERFORM insert_notifications(v_rows);
    END IF;

  -- D) Impactful edits while the tournament is live: dates / venue.
  ELSIF NEW.status = OLD.status
        AND NEW.status IN ('registration_open', 'registration_closed', 'in_progress')
        AND (OLD.start_date IS DISTINCT FROM NEW.start_date
             OR OLD.end_date IS DISTINCT FROM NEW.end_date
             OR OLD.venue_name IS DISTINCT FROM NEW.venue_name
             OR OLD.venue_address IS DISTINCT FROM NEW.venue_address
             OR OLD.facility_id IS DISTINCT FROM NEW.facility_id) THEN
    SELECT jsonb_agg(jsonb_build_object(
      'user_id', mem.player_id,
      'type', 'tournament_updated',
      'target_id', NEW.id,
      'title', CASE WHEN public.lt_user_is_fr(mem.player_id)
                 THEN 'Tournoi modifié' ELSE 'Tournament updated' END,
      'body', CASE WHEN public.lt_user_is_fr(mem.player_id)
                THEN NEW.name || ' : les dates ou le lieu ont changé. Va voir les détails à jour.'
                ELSE NEW.name || ': the dates or venue changed. Check the latest details.'
              END,
      'payload', jsonb_build_object(
        'tournamentId', NEW.id,
        'tournamentName', NEW.name,
        'changedFields', (
          SELECT jsonb_agg(f) FROM unnest(ARRAY[
            CASE WHEN OLD.start_date IS DISTINCT FROM NEW.start_date THEN 'start_date' END,
            CASE WHEN OLD.end_date IS DISTINCT FROM NEW.end_date THEN 'end_date' END,
            CASE WHEN OLD.venue_name IS DISTINCT FROM NEW.venue_name THEN 'venue_name' END,
            CASE WHEN OLD.venue_address IS DISTINCT FROM NEW.venue_address THEN 'venue_address' END,
            CASE WHEN OLD.facility_id IS DISTINCT FROM NEW.facility_id THEN 'facility_id' END
          ]) f WHERE f IS NOT NULL
        )
      ),
      'priority', 'normal'
    ))
    INTO v_rows
    FROM (
      SELECT DISTINCT m AS player_id
      FROM tournament_registrations r
      CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) m
      WHERE r.tournament_id = NEW.id AND r.status = 'registered'
    ) mem
    WHERE mem.player_id IS DISTINCT FROM v_actor;

    IF v_rows IS NOT NULL THEN
      PERFORM insert_notifications(v_rows);
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

-- Same as 20261227235708, with the refund first.
CREATE OR REPLACE FUNCTION public.tg_notify_season_cancelled()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_league_name text;
    v_rows        jsonb;
BEGIN
    SELECT l.name INTO v_league_name FROM leagues l WHERE l.id = NEW.league_id;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', sr.player_id,
        'type', 'season_cancelled',
        'target_id', NEW.id,
        'title', CASE WHEN public.lt_user_is_fr(sr.player_id)
                   THEN 'Saison annulée' ELSE 'Season cancelled' END,
        'body', private.lt_cancel_refund_text(sr.player_id, NULL, NEW.id)
                || CASE WHEN public.lt_user_is_fr(sr.player_id)
                  THEN coalesce(v_league_name, 'Ta ligue') || ' : ' || NEW.name
                       || ' a été annulée'
                       || coalesce(' : ' || private.lt_cancel_reason_text(NEW.cancelled_reason, true), '')
                       || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, true) ~ '[.!?]$' THEN '' ELSE '.' END
                  ELSE coalesce(v_league_name, 'Your league') || ': ' || NEW.name
                       || ' has been cancelled'
                       || coalesce(': ' || private.lt_cancel_reason_text(NEW.cancelled_reason, false), '')
                       || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, false) ~ '[.!?]$' THEN '' ELSE '.' END
                END,
        'payload', jsonb_build_object(
            'entityKind', 'season',
            'leagueId', NEW.league_id,
            'seasonId', NEW.id,
            'seasonName', NEW.name,
            'reason', NEW.cancelled_reason
        ),
        'priority', 'urgent'
    ))
    INTO v_rows
    FROM (
        SELECT user_id AS player_id FROM season_rankings WHERE season_id = NEW.id
        UNION
        SELECT private.lt_cancel_payers(NULL, NEW.id)
    ) sr
    WHERE sr.player_id IS DISTINCT FROM auth.uid();

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;

    RETURN NULL;
END;
$$;

-- Same as 20261227235708, shorter and with the amount first.
CREATE OR REPLACE FUNCTION private.lt_notify_organizers_refunding(p_tournament_id uuid, p_season_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_name   text;
    v_league uuid;
    v_n      integer;
    v_card   bigint;
    v_credit bigint;
    v_cur    text;
    v_fee    boolean;
    v_people uuid[];
    v_rows   jsonb;
BEGIN
    SELECT count(*), COALESCE(sum(lt_card_back_cents(p)), 0), COALESCE(sum(lt_credit_back_cents(p)), 0), max(p.currency),
           bool_or(private.lt_keeps_service_fee(p))
      INTO v_n, v_card, v_credit, v_cur, v_fee
      FROM lt_registration_payment p
      LEFT JOIN tournament_registrations r ON r.id = p.tournament_registration_id
     WHERE (r.tournament_id = p_tournament_id OR p.season_id = p_season_id)
       AND lt_card_back_cents(p) + lt_credit_back_cents(p) > 0;

    IF p_tournament_id IS NOT NULL THEN
        SELECT t.name, ARRAY(SELECT t.organizer_id UNION
                             SELECT c.user_id FROM tournament_co_organizers c WHERE c.tournament_id = t.id)
          INTO v_name, v_people FROM tournaments t WHERE t.id = p_tournament_id;
    ELSE
        SELECT l.name || ' · ' || s.name, l.id,
               ARRAY(SELECT l.organizer_id UNION
                     SELECT m.user_id FROM league_members m
                      WHERE m.league_id = l.id AND m.role = 'co_organizer' AND m.status = 'active')
          INTO v_name, v_league, v_people
          FROM seasons s JOIN leagues l ON l.id = s.league_id WHERE s.id = p_season_id;
    END IF;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', o.uid,
        'type', CASE WHEN p_season_id IS NULL THEN 'tournament_cancelled' ELSE 'season_cancelled' END,
        'target_id', COALESCE(p_tournament_id, p_season_id),
        'title', CASE WHEN o.fr THEN CASE WHEN p_season_id IS NULL THEN 'Tournoi annulé' ELSE 'Saison annulée' END
                      ELSE CASE WHEN p_season_id IS NULL THEN 'Tournament cancelled' ELSE 'Season cancelled' END END,
        'body', CASE WHEN v_n = 0 THEN ''
                     ELSE CASE WHEN o.fr THEN 'Remboursement de ' || v_n || CASE WHEN v_n = 1 THEN ' inscription : ' ELSE ' inscriptions : ' END
                               ELSE 'Refund for ' || v_n || CASE WHEN v_n = 1 THEN ' entry: ' ELSE ' entries: ' END END
                          || private.lt_money_text(v_card, v_cur, o.fr)
                          || CASE WHEN v_credit = 0 THEN ''
                                  WHEN o.fr THEN ', plus ' || private.lt_money_text(v_credit, v_cur, true) || ' en crédit'
                                  ELSE ', plus ' || private.lt_money_text(v_credit, v_cur, false) || ' in credit' END
                          || CASE WHEN NOT v_fee THEN '' WHEN o.fr THEN ' (sans les frais de service)' ELSE ' (service fees not included)' END
                          || '. ' END
                || CASE WHEN p_season_id IS NULL
                        THEN v_name || CASE WHEN o.fr THEN ' n''avait aucun tableau 7 jours après le début prévu.'
                                            ELSE ' had no draw 7 days after the planned start.' END
                        ELSE CASE WHEN o.fr THEN 'Aucune partie jouée dans ' ELSE 'No game was played in ' END || v_name || '.' END,
        'payload', CASE WHEN p_season_id IS NULL
                        THEN jsonb_build_object('tournamentId', p_tournament_id, 'tournamentName', v_name)
                        ELSE jsonb_build_object('entityKind', 'season', 'leagueId', v_league, 'seasonId', p_season_id) END,
        'priority', 'high'))
      INTO v_rows
      FROM (SELECT u AS uid, lt_user_is_fr(u) AS fr FROM unnest(v_people) u WHERE u IS NOT NULL) o;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;
END;
$function$;

-- Same as 20261227235708, on the date the organizer was told.
CREATE OR REPLACE FUNCTION public.lt_cancel_undrawn_tournaments()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t tournaments;
    v_n integer := 0;
BEGIN
    FOR v_t IN
        SELECT t.* FROM tournaments t
         WHERE t.status = 'registration_closed'
           AND now() >= private.lt_undrawn_cancel_at(t)
         ORDER BY t.start_date
           FOR UPDATE SKIP LOCKED
    LOOP
        -- One tournament that fails must not hold back the others.
        BEGIN
            UPDATE tournaments
               SET status           = 'cancelled',
                   cancelled_at     = now(),
                   cancelled_reason = private.lt_no_draw_reason(),
                   version          = version + 1,
                   updated_at       = now()
             WHERE id = v_t.id;

            -- actor_id is NOT NULL: attributed to the organizer, under its own action.
            INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
            VALUES ('tournament', v_t.id, 'auto_cancel_no_draw', v_t.organizer_id,
                    jsonb_build_object('start_date', v_t.start_date));

            PERFORM private.lt_notify_organizers_refunding(v_t.id, NULL);
            v_n := v_n + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'lt_cancel_undrawn_tournaments: % failed: %', v_t.id, SQLERRM;
        END;
    END LOOP;

    RETURN v_n;
END;
$function$;

-- Same as 20260811190000, plus the cancellation date when the no-draw rule applies.
CREATE OR REPLACE FUNCTION public.lt_nudge_tournament_gates()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_rec      record;
    v_rows     jsonb;
    v_sent     integer := 0;
    v_pool     boolean;
    v_needed   integer;
    v_short    boolean;
    v_gate     text;
    v_title_fr text;
    v_title_en text;
    v_body_fr  text;
    v_body_en  text;
    v_back     boolean;
    v_fee      boolean;
BEGIN
    -- ---------------------------------------------------------------
    -- Gate 1: registration is closed and nothing has been drawn.
    -- ---------------------------------------------------------------
    FOR v_rec IN
        SELECT t.id, t.name, t.organizer_id,
               private.lt_undrawn_cancel_at(t) AS cancel_at,
               public.resolve_timezone((SELECT f.timezone FROM facility f WHERE f.id = t.facility_id), t.market_id) AS tz,
               (t.bracket_type = 'pool_knockout') AS is_pool,
               (SELECT count(*) FROM tournament_registrations r
                 WHERE r.tournament_id = t.id AND r.status = 'registered') AS entered
          FROM tournaments t
         WHERE t.status = 'registration_closed'
           -- An old tournament about to be cancelled still gets its warning.
           AND (now() < t.end_date + interval '14 days' OR private.lt_undrawn_cancel_at(t) IS NOT NULL)
           AND (t.draw_nudged_at IS NULL
                OR t.draw_nudged_at < now() - interval '48 hours')
           AND NOT EXISTS (
                 SELECT 1 FROM tournament_matches m WHERE m.tournament_id = t.id)
    LOOP
        v_pool   := v_rec.is_pool;
        v_needed := CASE WHEN v_pool THEN 6 ELSE 2 END;
        v_short  := v_rec.entered < v_needed;

        IF v_short THEN
            v_gate     := 'short_field';
            v_title_fr := 'Trop peu d''inscrits';
            v_title_en := 'Not enough entries';
            v_body_fr  := v_rec.name || ' : ' || v_rec.entered
                || CASE WHEN v_rec.entered = 1 THEN ' inscription' ELSE ' inscriptions' END
                || ', il en faut ' || v_needed
                || CASE WHEN v_pool THEN ' pour former des poules.' ELSE ' pour un tableau.' END
                || ' Rouvre les inscriptions ou repousse les dates.';
            v_body_en := v_rec.name || ': ' || v_rec.entered
                || CASE WHEN v_rec.entered = 1 THEN ' entry' ELSE ' entries' END
                || ', ' || CASE WHEN v_pool THEN 'pools need ' ELSE 'a bracket needs ' END
                || v_needed || '. Reopen registration or push the dates back.';
        ELSE
            v_gate     := CASE WHEN v_pool THEN 'pools' ELSE 'bracket' END;
            v_title_fr := CASE WHEN v_pool THEN 'Poules à lancer' ELSE 'Tableau à tirer' END;
            v_title_en := CASE WHEN v_pool THEN 'Pools ready to start' ELSE 'Bracket ready to draw' END;
            v_body_fr  := v_rec.name || ' : inscriptions fermées (' || v_rec.entered || ').'
                || CASE WHEN v_pool
                     THEN ' Ajuste les têtes de série si tu veux, puis lance les poules.'
                     ELSE ' Tu peux tirer le tableau.' END;
            v_body_en  := v_rec.name || ': registration closed (' || v_rec.entered || ' in).'
                || CASE WHEN v_pool
                     THEN ' Adjust the seeds if you want, then start the pools.'
                     ELSE ' You can draw the bracket now.' END;
        END IF;

        -- The rule that cancels applies: say when, and what happens to the money.
        IF v_rec.cancel_at IS NOT NULL THEN
            v_body_fr := v_rec.name || ' sera annulé le ' || private.lt_when_text(v_rec.cancel_at, v_rec.tz, true)
                || CASE WHEN v_short
                     THEN CASE WHEN v_pool THEN ' s''il n''a toujours pas de poules : ' ELSE ' s''il n''a toujours pas de tableau : ' END
                          || v_rec.entered || CASE WHEN v_rec.entered = 1 THEN ' inscription' ELSE ' inscriptions' END
                          || ', il en faut ' || v_needed || '. Rouvre les inscriptions ou repousse les dates.'
                     WHEN v_pool THEN ' si ses poules ne sont pas dans l''app, même si tu les as faites sur papier.'
                     ELSE ' si son tableau n''est pas dans l''app, même si tu l''as fait sur papier.' END;
            v_body_en := v_rec.name || ' will be cancelled on ' || private.lt_when_text(v_rec.cancel_at, v_rec.tz, false)
                || CASE WHEN v_short
                     THEN CASE WHEN v_pool THEN ' if it still has no pools: ' ELSE ' if it still has no draw: ' END
                          || v_rec.entered || CASE WHEN v_rec.entered = 1 THEN ' entry' ELSE ' entries' END
                          || ', ' || v_needed || ' needed. Reopen registration or push the dates back.'
                     WHEN v_pool THEN ' if its pools aren''t in the app, even if you made them on paper.'
                     ELSE ' if its draw isn''t in the app, even if you did it on paper.' END;

            SELECT count(*) > 0, bool_or(private.lt_keeps_service_fee(p)) INTO v_back, v_fee
              FROM lt_registration_payment p
              JOIN tournament_registrations r ON r.id = p.tournament_registration_id
             WHERE r.tournament_id = v_rec.id
               AND lt_card_back_cents(p) + lt_credit_back_cents(p) > 0;
            IF v_back THEN
                v_body_fr := v_body_fr || ' Les joueurs seront remboursés' || CASE WHEN v_fee THEN ' (sans les frais de service).' ELSE '.' END;
                v_body_en := v_body_en || ' Players will be refunded' || CASE WHEN v_fee THEN ' (service fee not included).' ELSE '.' END;
            END IF;
        END IF;

        SELECT jsonb_agg(jsonb_build_object(
            'user_id', u.uid,
            'type', 'tournament_action_required',
            'target_id', v_rec.id,
            'title', CASE WHEN public.lt_user_is_fr(u.uid) THEN v_title_fr ELSE v_title_en END,
            'body',  CASE WHEN public.lt_user_is_fr(u.uid) THEN v_body_fr  ELSE v_body_en  END,
            'payload', jsonb_build_object(
                'tournamentId', v_rec.id,
                'tournamentName', v_rec.name,
                'gate', v_gate,
                'entered', v_rec.entered,
                'needed', v_needed,
                'cancelAt', v_rec.cancel_at
            ),
            'priority', 'high'
        ))
          INTO v_rows
          FROM (
            SELECT v_rec.organizer_id AS uid
            UNION
            SELECT c.user_id FROM tournament_co_organizers c WHERE c.tournament_id = v_rec.id
          ) u
         WHERE u.uid IS NOT NULL;

        IF v_rows IS NOT NULL THEN
            PERFORM insert_notifications(v_rows);
            -- Deliberately not touching version: the organizer may have this
            -- tournament open, and bumping it would hand them an
            -- OPTIMISTIC_LOCK_CONFLICT the moment they act on the nudge.
            UPDATE tournaments SET draw_nudged_at = now() WHERE id = v_rec.id;
            v_sent := v_sent + 1;
        END IF;
    END LOOP;

    -- ---------------------------------------------------------------
    -- Gate 2: every pool game settled, knockout not launched.
    -- ---------------------------------------------------------------
    FOR v_rec IN
        SELECT t.id, t.name, t.organizer_id
          FROM tournaments t
         WHERE t.status = 'in_progress'
           AND t.bracket_type = 'pool_knockout'
           AND now() < t.end_date + interval '14 days'
           AND (t.knockout_nudged_at IS NULL
                OR t.knockout_nudged_at < now() - interval '48 hours')
           AND EXISTS (
                 SELECT 1 FROM tournament_matches m
                  WHERE m.tournament_id = t.id AND m.bracket_side = 'pool')
           AND NOT EXISTS (
                 SELECT 1 FROM tournament_matches m
                  WHERE m.tournament_id = t.id AND m.bracket_side = 'main')
           -- Same terminal set tournament_generate_knockout gates on, so this
           -- stays quiet while a pool game is still disputed.
           AND NOT EXISTS (
                 SELECT 1 FROM tournament_matches m
                  WHERE m.tournament_id = t.id AND m.bracket_side = 'pool'
                    AND m.status NOT IN ('completed', 'retired', 'walkover', 'cancelled'))
    LOOP
        SELECT jsonb_agg(jsonb_build_object(
            'user_id', u.uid,
            'type', 'tournament_action_required',
            'target_id', v_rec.id,
            'title', CASE WHEN public.lt_user_is_fr(u.uid)
                       THEN 'Éliminatoires à lancer' ELSE 'Knockout ready to launch' END,
            'body', CASE WHEN public.lt_user_is_fr(u.uid)
                      THEN v_rec.name || ' : toutes les parties de poules sont réglées. '
                           || 'Lance la phase éliminatoire pour démarrer le tableau.'
                      ELSE v_rec.name || ': every pool game is settled. '
                           || 'Launch the knockout to start the bracket.'
                    END,
            'payload', jsonb_build_object(
                'tournamentId', v_rec.id,
                'tournamentName', v_rec.name,
                'gate', 'knockout'
            ),
            'priority', 'high'
        ))
          INTO v_rows
          FROM (
            SELECT v_rec.organizer_id AS uid
            UNION
            SELECT c.user_id FROM tournament_co_organizers c WHERE c.tournament_id = v_rec.id
          ) u
         WHERE u.uid IS NOT NULL;

        IF v_rows IS NOT NULL THEN
            PERFORM insert_notifications(v_rows);
            UPDATE tournaments SET knockout_nudged_at = now() WHERE id = v_rec.id;
            v_sent := v_sent + 1;
        END IF;
    END LOOP;

    RETURN v_sent;
END;
$$;

REVOKE ALL ON FUNCTION private.lt_undrawn_cancel_at(public.tournaments), private.lt_when_text(timestamptz, text, boolean),
    private.lt_keeps_service_fee(public.lt_registration_payment) FROM PUBLIC, anon, authenticated;
