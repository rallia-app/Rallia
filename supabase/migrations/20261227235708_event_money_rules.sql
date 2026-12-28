-- Four rules on event money:
-- g105 a paid tournament without a draw 7 days after its start is cancelled and refunded,
-- g106 a season closed with nothing played refunds the players,
-- g031 a player who left without a refund takes the place back for free,
-- g030 a cancelled event gives back what is left of a partly refunded entry.

-- ---------------------------------------------------------------- what is still owed back
CREATE FUNCTION public.lt_card_back_cents(p public.lt_registration_payment)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE WHEN p.status IN ('succeeded', 'partially_refunded') AND p.entry_cents > 0
                     AND p.dispute_status IS DISTINCT FROM 'lost'
                THEN GREATEST(public.lt_entry_paid_cents(p) - p.refund_amount_cents, 0) ELSE 0 END;
$function$;

CREATE FUNCTION public.lt_credit_back_cents(p public.lt_registration_payment)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE WHEN p.status IN ('succeeded', 'partially_refunded') AND p.entry_cents > 0
                THEN GREATEST(p.credit_applied_cents - p.credit_refund_cents, 0) ELSE 0 END;
$function$;

-- ---------------------------------------------------------------- g030: cancelled after a partial refund
-- Same as 20261227215046, plus partly refunded entries in the two cancel legs.
CREATE OR REPLACE FUNCTION public.lt_cancel_refund_candidates()
 RETURNS TABLE(payment_id uuid, stripe_payment_intent_id text, stripe_charge_id text, entry_cents integer, currency character varying, payout_timing payout_timing_enum, released_transfer_id text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    -- Tournament leg: the whole event is off. The amount is the total owed, so a
    -- partly refunded entry gets only the rest.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN p.refund_amount_cents ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE p.status IN ('succeeded', 'partially_refunded')
       AND p.entry_cents > 0
       AND t.status = 'cancelled'
    UNION ALL
    -- Tournament removed-player leg. forfeited_at excludes the mid-pool exit:
    -- that player had their window, so the entry stays with the event.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN 0 ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND r.status = 'disqualified'
       AND r.forfeited_at IS NULL
       AND t.status <> 'cancelled'
    UNION ALL
    -- Season cancel leg.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN p.refund_amount_cents ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
     WHERE p.status IN ('succeeded', 'partially_refunded')
       AND p.entry_cents > 0
       AND s.status = 'cancelled'
    UNION ALL
    -- Season removed-player leg. payout_id IS NULL keeps an already-settled entry
    -- (removed after the season closed and paid out) from being clawed back.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN 0 ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND sm.status = 'disqualified'
       AND p.stripe_payout_id IS NULL
       AND s.status <> 'cancelled';   -- cancel leg already covers these
$function$;

-- Same as 20261224202841, plus partly refunded entries.
CREATE OR REPLACE FUNCTION public.lt_claim_payment(p_payment_id uuid, p_action text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_n integer;
BEGIN
    UPDATE lt_registration_payment
       SET settling_until = now() + interval '10 minutes'
     WHERE id = p_payment_id
       AND (settling_until IS NULL OR settling_until < now())
       AND CASE p_action
             WHEN 'payout' THEN status IN ('succeeded', 'partially_refunded')
                                AND stripe_payout_id IS NULL AND refund_due_at IS NULL
             WHEN 'cancel_refund' THEN status IN ('succeeded', 'partially_refunded')
                                       AND refund_due_at IS NULL
             WHEN 'late_refund' THEN status IN ('failed', 'cancelled') AND refund_due_at IS NOT NULL
             ELSE false END;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n > 0;
END;
$function$;

-- Same as 20261227223040, counting what is left to give back.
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

    -- Same entries and amounts as the tournament leg of lt_cancel_refund_candidates.
    RETURN QUERY
    SELECT COUNT(*)::integer,
           COALESCE(SUM(public.lt_card_back_cents(p)), 0)::bigint,
           COALESCE(SUM(public.lt_credit_back_cents(p)), 0)::bigint,
           MAX(p.currency)::varchar(3)
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
     WHERE r.tournament_id = p_tournament_id
       AND public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0;
END;
$function$;

-- Same as 20261224202841: a cancelled event waits for its partial refunds too.
CREATE OR REPLACE FUNCTION public.tournament_archive(p_tournament_id uuid, p_version_was integer)
 RETURNS tournaments
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id uuid := auth.uid();
    v_from      tournament_status;
    v_row       tournaments;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    IF NOT public.is_tournament_organizer(p_tournament_id) AND NOT public.is_admin() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    -- Money still in flight: a succeeded payment that has been neither refunded
    -- (cancel path) nor paid out (completion path). Archiving now would drop the
    -- tournament out of lt_cancel_refund_candidates / lt_release_candidates,
    -- which both match on the exact pre-archive status.
    IF EXISTS (
        SELECT 1
          FROM lt_registration_payment p
          JOIN tournament_registrations r ON r.id = p.tournament_registration_id
         WHERE r.tournament_id = p_tournament_id
           AND ((p.status = 'succeeded' AND p.stripe_payout_id IS NULL)
                OR (p.status = 'partially_refunded'
                    AND EXISTS (SELECT 1 FROM tournaments t
                                 WHERE t.id = p_tournament_id
                                   AND (t.status = 'cancelled'
                                        OR (t.status = 'completed' AND public.lt_unpaid_share_cents(p) > 0)))))
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SETTLEMENT_PENDING';
    END IF;

    SELECT status INTO v_from FROM tournaments WHERE id = p_tournament_id;

    UPDATE tournaments
       SET status       = 'archived',
           archived_at  = now(),
           version      = version + 1,
           updated_at   = now()
     WHERE id = p_tournament_id
       AND version = p_version_was
       AND status IN ('completed', 'cancelled')
    RETURNING * INTO v_row;

    IF v_row.id IS NULL THEN
        IF EXISTS (SELECT 1 FROM tournaments WHERE id = p_tournament_id AND version <> p_version_was) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_ARCHIVABLE';
    END IF;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'tournament', v_row.id, 'archive', v_caller_id,
        jsonb_build_object('archived_from', v_from)
    );

    RETURN v_row;
END;
$function$;

-- Same as 20261227215046, without the leftover the refund job now gives back.
CREATE OR REPLACE FUNCTION public.lt_money_watchlist()
 RETURNS TABLE(key text, kind text, title text, detail text, remind boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH unpaid AS (
        SELECT p.*, public.lt_unpaid_share_cents(p) AS share_cents
          FROM lt_registration_payment p
         WHERE public.lt_unpaid_share_cents(p) > 0
    )
    SELECT 'payout_blocked:' || c.event_id || ':' || c.organizer_onboarded,
           'payout_blocked',
           'Organizer not paid for more than 3 days: ' || c.event_name,
           format('Entries: %s. Total: %s %s, due since %s. ',
                  count(*), to_char(sum(c.organizer_amount_cents) / 100.0, 'FM999999990.00'),
                  c.currency, to_char(min(c.due_at), 'YYYY-MM-DD'))
           || CASE WHEN c.organizer_onboarded
                   THEN 'The payout has not gone through yet. Check the organizer''s balance in Stripe.'
                   ELSE 'The organizer''s payment account is not complete. Ask them to finish it in the app.'
              END,
           true
      FROM lt_release_candidates() c
      JOIN lt_registration_payment d ON d.id = c.payment_id
     WHERE c.due_at < now() - interval '3 days'
       -- Held on purpose: the dispute has its own alert.
       AND d.dispute_status IS DISTINCT FROM 'open'
     GROUP BY c.event_id, c.event_name, c.organizer_onboarded, c.currency
    UNION ALL
    SELECT 'event_not_closed:' || t.id, 'event_not_closed',
           CASE WHEN t.status = 'archived' THEN 'Tournament archived with unpaid money: '
                ELSE 'Tournament over but never completed: ' END || t.name,
           format('Entries: %s. Total: %s %s, waiting for the organizer. Planned end: %s. '
                  || CASE WHEN t.status = 'archived' THEN 'Unarchive the tournament to release it.'
                          ELSE 'They are paid only once the tournament is completed.' END,
                  count(*), to_char(sum(u.share_cents) / 100.0, 'FM999999990.00'), u.currency,
                  to_char(t.end_date, 'YYYY-MM-DD')),
           true
      FROM unpaid u
      JOIN tournament_registrations r ON r.id = u.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE t.end_date < now() - interval '7 days'
       AND (t.status IN ('registration_open', 'registration_closed', 'in_progress')
            OR (t.status = 'archived' AND t.cancelled_at IS NULL))
     GROUP BY t.id, t.name, t.status, t.end_date, u.currency
    UNION ALL
    SELECT 'event_not_closed:' || s.id, 'event_not_closed',
           'League season over but never closed: ' || l.name || ' · ' || s.name,
           format('Entries: %s. Total: %s %s, waiting for the organizer. Planned end: %s. They are paid only once the season is closed.',
                  count(*), to_char(sum(u.share_cents) / 100.0, 'FM999999990.00'), u.currency,
                  to_char(s.end_date, 'YYYY-MM-DD')),
           true
      FROM unpaid u
      JOIN seasons s ON s.id = u.season_id
      JOIN leagues l ON l.id = s.league_id
     WHERE s.status = 'open' AND s.end_date < current_date - 7
     GROUP BY s.id, s.name, l.name, s.end_date, u.currency
    UNION ALL
    -- The refund job reports its own failures; this covers the job not running.
    SELECT 'late_refund:' || p.id, 'late_refund',
           'Player charged without a place, not refunded yet',
           format('%s %s owed back since %s. Payment %s, Stripe %s.',
                  to_char(p.amount_charged_cents / 100.0, 'FM999999990.00'), p.currency,
                  to_char(p.refund_due_at, 'YYYY-MM-DD HH24:MI') || ' UTC', p.id, p.stripe_payment_intent_id),
           true
      FROM lt_registration_payment p
     WHERE p.refund_due_at < now() - interval '1 hour'
       AND p.status IN ('failed', 'cancelled')
       AND NOT EXISTS (SELECT 1 FROM lt_payment_alert a
                        WHERE a.key = 'late_refund:' || p.id
                          AND a.last_seen_at > now() - interval '1 hour');
$function$;

-- ---------------------------------------------------------------- what players and organizers are told
CREATE FUNCTION private.lt_money_text(p_cents bigint, p_currency text, p_fr boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
    SELECT CASE WHEN p_fr
                THEN replace(to_char(p_cents / 100.0, 'FM999999990.00'), '.', ',') || chr(160) || '$'
                ELSE '$' || to_char(p_cents / 100.0, 'FM999999990.00') END
           || CASE WHEN p_currency IN ('CAD', 'USD') THEN '' ELSE ' ' || p_currency END;
$function$;

-- Stored as the event's reason, which installed apps show as it is.
CREATE FUNCTION private.lt_no_draw_reason() RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $$ SELECT 'Aucun tableau publié à temps. / No draw was published in time.' $$;
CREATE FUNCTION private.lt_no_play_reason() RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $$ SELECT 'Aucune partie jouée. / No game was played.' $$;

CREATE FUNCTION private.lt_cancel_reason_text(p_reason text, p_fr boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
    SELECT CASE p_reason
        WHEN private.lt_no_draw_reason() THEN CASE WHEN p_fr THEN 'aucun tableau n''a été publié à temps' ELSE 'no draw was published in time' END
        WHEN private.lt_no_play_reason() THEN CASE WHEN p_fr THEN 'aucune partie n''a été jouée' ELSE 'no game was played' END
        ELSE nullif(btrim(p_reason), '') END;
$function$;

-- " Remboursement : 15,00 $." for a player of a cancelled event, or ''.
CREATE FUNCTION private.lt_cancel_refund_text(p_user_id uuid, p_tournament_id uuid, p_season_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    WITH due AS (
        SELECT COALESCE(sum(public.lt_card_back_cents(p)), 0) AS card,
               COALESCE(sum(public.lt_credit_back_cents(p)), 0) AS credit,
               max(p.currency)::text AS cur, public.lt_user_is_fr(p_user_id) AS fr
          FROM public.lt_registration_payment p
          LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
         WHERE p.payer_user_id = p_user_id
           AND (r.tournament_id = p_tournament_id OR p.season_id = p_season_id)
           -- Nothing is promised while the bank decides.
           AND p.dispute_status IS DISTINCT FROM 'open'
    )
    SELECT CASE
        WHEN card > 0 AND credit > 0 AND fr THEN ' Remboursement : ' || private.lt_money_text(card, cur, fr) || ', plus ' || private.lt_money_text(credit, cur, fr) || ' en crédit.'
        WHEN card > 0 AND credit > 0 THEN ' Refund: ' || private.lt_money_text(card, cur, fr) || ', plus ' || private.lt_money_text(credit, cur, fr) || ' in credit.'
        WHEN card > 0 THEN CASE WHEN fr THEN ' Remboursement : ' ELSE ' Refund: ' END || private.lt_money_text(card, cur, fr) || '.'
        WHEN credit > 0 THEN CASE WHEN fr THEN ' Crédit rendu : ' ELSE ' Credit returned: ' END || private.lt_money_text(credit, cur, fr) || '.'
        ELSE '' END
      FROM due;
$function$;

-- Payers with money coming back, who may have left the event already.
CREATE FUNCTION private.lt_cancel_payers(p_tournament_id uuid, p_season_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT DISTINCT p.payer_user_id
      FROM public.lt_registration_payment p
      LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
     WHERE (r.tournament_id = p_tournament_id OR p.season_id = p_season_id)
       AND public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0;
$function$;

-- Same as 20260916191240: the cancelled branch says what comes back, also to payers who left.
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
      'body', CASE WHEN public.lt_user_is_fr(mem.player_id)
                THEN NEW.name || ' a été annulé'
                     || coalesce(' : ' || private.lt_cancel_reason_text(NEW.cancelled_reason, true), '')
                     || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, true) ~ '[.!?]$' THEN '' ELSE '.' END
                ELSE NEW.name || ' has been cancelled'
                     || coalesce(': ' || private.lt_cancel_reason_text(NEW.cancelled_reason, false), '')
                     || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, false) ~ '[.!?]$' THEN '' ELSE '.' END
              END || private.lt_cancel_refund_text(mem.player_id, NEW.id, NULL),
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

-- Same as 20260730180100: says what comes back, also to payers who left.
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
        'body', CASE WHEN public.lt_user_is_fr(sr.player_id)
                  THEN coalesce(v_league_name, 'Ta ligue') || ' : ' || NEW.name
                       || ' a été annulée'
                       || coalesce(' : ' || private.lt_cancel_reason_text(NEW.cancelled_reason, true), '')
                       || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, true) ~ '[.!?]$' THEN '' ELSE '.' END
                  ELSE coalesce(v_league_name, 'Your league') || ': ' || NEW.name
                       || ' has been cancelled'
                       || coalesce(': ' || private.lt_cancel_reason_text(NEW.cancelled_reason, false), '')
                       || CASE WHEN private.lt_cancel_reason_text(NEW.cancelled_reason, false) ~ '[.!?]$' THEN '' ELSE '.' END
                END || private.lt_cancel_refund_text(sr.player_id, NULL, NEW.id),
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

-- The organizer side of an automatic cancellation, with the number of entries and the amount.
CREATE FUNCTION private.lt_notify_organizers_refunding(p_tournament_id uuid, p_season_id uuid)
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
    v_people uuid[];
    v_rows   jsonb;
BEGIN
    SELECT count(*), COALESCE(sum(lt_card_back_cents(p)), 0), COALESCE(sum(lt_credit_back_cents(p)), 0), max(p.currency)
      INTO v_n, v_card, v_credit, v_cur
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
        'body', v_name || CASE WHEN o.fr THEN ' : ' ELSE ': ' END
                || CASE WHEN p_season_id IS NULL
                        THEN CASE WHEN o.fr THEN 'aucun tableau publié 7 jours après le début prévu, donc le tournoi est annulé'
                                  ELSE 'no draw 7 days after the planned start, so the tournament is cancelled' END
                        ELSE CASE WHEN o.fr THEN 'aucune partie jouée, donc la saison est annulée'
                                  ELSE 'no game was played, so the season is cancelled' END END
                || CASE WHEN v_n = 0 THEN '.'
                        WHEN o.fr THEN CASE WHEN v_n = 1 THEN '. 1 inscription est remboursée : '
                                            ELSE '. ' || v_n || ' inscriptions sont remboursées : ' END
                        ELSE CASE WHEN v_n = 1 THEN '. 1 entry is being refunded: '
                                  ELSE '. ' || v_n || ' entries are being refunded: ' END END
                || CASE WHEN v_n = 0 THEN ''
                        ELSE private.lt_money_text(v_card, v_cur, o.fr)
                             || CASE WHEN v_credit = 0 THEN ''
                                     WHEN o.fr THEN ', plus ' || private.lt_money_text(v_credit, v_cur, true) || ' en crédit'
                                     ELSE ', plus ' || private.lt_money_text(v_credit, v_cur, false) || ' in credit' END
                             || '.' END,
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

-- ---------------------------------------------------------------- g106: a season closed with nothing played
CREATE FUNCTION private.season_was_played(p_season_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT EXISTS (
        SELECT 1 FROM public.session_matches m JOIN public.sessions se ON se.id = m.session_id
         WHERE se.season_id = p_season_id AND m.status NOT IN ('pending', 'cancelled'));
$function$;

-- What closing the season would do to the money, for the organizer's confirmation.
CREATE FUNCTION public.season_close_preview(p_season_id uuid)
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
       AND public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0;
END;
$function$;

-- Same as 20260618140000: paid with nothing played becomes a cancellation, so everyone is refunded.
CREATE OR REPLACE FUNCTION public.season_close(
    p_season_id   uuid,
    p_version_was integer
)
RETURNS seasons
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller    uuid := auth.uid();
    v_season    seasons;
    v_standings jsonb;
    v_row       seasons;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_season FROM seasons WHERE id = p_season_id;
    IF v_season.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
    END IF;

    IF NOT (public.is_league_organizer(v_season.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    IF v_season.status <> 'open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_OPEN';
    END IF;

    IF EXISTS (
        SELECT 1 FROM sessions
         WHERE season_id = p_season_id AND status IN ('published', 'in_progress')
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_HAS_OPEN_SESSIONS';
    END IF;

    IF (SELECT will_refund FROM public.season_close_preview(p_season_id)) THEN
        v_row := public.season_cancel(p_season_id, private.lt_no_play_reason(), p_version_was);
        PERFORM private.lt_notify_organizers_refunding(NULL, p_season_id);
        RETURN v_row;
    END IF;

    PERFORM public.recalc_season_ranking(p_season_id);

    SELECT jsonb_agg(
             jsonb_build_object(
               'user_id', user_id, 'rank', rank, 'points', points,
               'wins', wins, 'losses', losses
             ) ORDER BY rank
           )
      INTO v_standings
      FROM season_rankings WHERE season_id = p_season_id;

    UPDATE seasons
       SET status = 'closed', closed_at = now(),
           final_standings = COALESCE(v_standings, '[]'::jsonb),
           version = version + 1, updated_at = now()
     WHERE id = p_season_id AND version = p_version_was AND status = 'open'
    RETURNING * INTO v_row;

    IF v_row.id IS NULL THEN
        IF EXISTS (SELECT 1 FROM seasons WHERE id = p_season_id AND version <> p_version_was) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_OPEN';
    END IF;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'season', p_season_id, 'close', v_caller,
        jsonb_build_object('league_id', v_season.league_id, 'standings', v_standings)
    );

    RETURN v_row;
END;
$$;

-- ---------------------------------------------------------------- g031: back after leaving without a refund
-- The payment that still covers this place, if no part of it was ever given back.
CREATE FUNCTION private.lt_kept_payment(p_registration_id uuid, p_season_member_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT p.id
      FROM public.lt_registration_payment p
     WHERE (p.tournament_registration_id = p_registration_id OR p.season_user_id = p_season_member_id)
       AND p.status = 'succeeded'
       AND p.refund_amount_cents = 0 AND p.credit_refund_cents = 0
       AND p.dispute_status IS DISTINCT FROM 'lost'
       -- A refund was granted and is still on its way.
       AND NOT EXISTS (
           SELECT 1 FROM public.leagues_tournaments_audit a
            WHERE a.scope = CASE WHEN p_registration_id IS NULL THEN 'membership' ELSE 'registration' END::public.audit_scope
              AND a.entity_id = COALESCE(p_registration_id, p_season_member_id)
              AND a.action IN ('withdraw_refund', 'organizer_refund')
              AND a.payload_after ->> 'payment_id' = p.id::text
              AND (a.payload_after ->> 'refundable_entry_cents')::integer > 0)
     ORDER BY p.created_at DESC
     LIMIT 1;
$function$;

-- Same as 20260910143506, plus the free way back.
CREATE OR REPLACE FUNCTION public.tournament_begin_paid_registration(
    p_tournament_id   uuid,
    p_partner_user_id uuid    DEFAULT NULL,
    p_terms_version   integer DEFAULT NULL
)
RETURNS TABLE (
    payment_id                  uuid,
    registration_id             uuid,
    entry_cents                 integer,
    entry_tax_cents             integer,
    service_fee_cents           integer,
    fee_tax_cents               integer,
    amount_charged_cents        integer,
    credit_applied_cents        integer,
    organizer_amount_cents      integer,
    fee_payer                   fee_payer_enum,
    payout_timing               payout_timing_enum,
    currency                    varchar,
    organizer_id                uuid,
    organizer_stripe_account_id text,
    organizer_onboarded         boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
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

    -- Participation terms. Gate OFF: NULL passes (pre-checkbox clients). A
    -- client that sends a version vouches the player accepted THAT text, so a
    -- stale one is refused before any row is written. Flip point: see header.
    IF p_terms_version IS NOT NULL
       AND p_terms_version <> (SELECT max(version) FROM lt_participation_terms) THEN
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
$$;

-- Same as 20260910143506, plus the free way back.
CREATE OR REPLACE FUNCTION public.season_begin_paid_enrollment(
    p_season_id     uuid,
    p_terms_version integer DEFAULT NULL
)
RETURNS TABLE (
    payment_id                  uuid,
    season_user_id              uuid,
    entry_cents                 integer,
    entry_tax_cents             integer,
    service_fee_cents           integer,
    fee_tax_cents               integer,
    amount_charged_cents        integer,
    credit_applied_cents        integer,
    organizer_amount_cents      integer,
    fee_payer                   fee_payer_enum,
    payout_timing               payout_timing_enum,
    currency                    varchar(3),
    organizer_id                uuid,
    organizer_stripe_account_id text,
    organizer_onboarded         boolean
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller uuid := auth.uid();
    v_s      seasons;
    v_league leagues;
    v_member season_members;
    v_pct    integer;
    v_flat   integer;
    v_cap    integer;
    v_fee    integer;
    v_tax    integer;
    v_entry_tax integer;
    v_entry_chg integer;
    v_charge integer;
    v_org_amt integer;
    v_pay_id uuid;
    v_credit integer := 0;
    v_acct   record;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    -- Participation terms. Gate OFF: NULL passes (pre-checkbox clients). A
    -- client that sends a version vouches the player accepted THAT text, so a
    -- stale one is refused before any row is written. Flip point: see header.
    IF p_terms_version IS NOT NULL
       AND p_terms_version <> (SELECT max(version) FROM lt_participation_terms) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TERMS_ACCEPTANCE_REQUIRED';
    END IF;

    SELECT * INTO v_s FROM seasons WHERE id = p_season_id;
    IF v_s.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = v_s.league_id;

    IF v_s.status <> 'open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_OPEN';
    END IF;

    IF v_s.entry_fee_cents <= 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_PAID';
    END IF;

    -- Same eligibility gate as season_enroll.
    IF NOT (public.is_league_organizer(v_s.league_id)
            OR public.is_admin()
            OR public.is_active_league_member(v_s.league_id)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_LEAGUE_MEMBER';
    END IF;

    SELECT * INTO v_member FROM season_members
     WHERE season_id = p_season_id AND user_id = v_caller
     FOR UPDATE;

    -- Organizer-removed members are blocked permanently, as on the tournament
    -- side; without this the reuse branch below re-admits them.
    IF v_member.id IS NOT NULL AND v_member.status = 'disqualified' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ENROLLMENT_REMOVED';
    END IF;

    IF v_member.id IS NOT NULL AND v_member.status = 'enrolled' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_ENROLLED';
    END IF;

    -- Left without a refund: the entry is still paid.
    IF v_member.status IN ('withdrawn', 'payment_pending') THEN
        v_pay_id := private.lt_kept_payment(NULL, v_member.id);
    END IF;
    IF v_pay_id IS NOT NULL THEN
        UPDATE season_members
           SET status       = 'enrolled',
               terms_version = p_terms_version,
               terms_accepted_at = CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END,
               withdrawn_at = NULL,
               version      = version + 1,
               updated_at   = now()
         WHERE id = v_member.id;
        UPDATE lt_registration_payment p
           SET status = 'cancelled', updated_at = now()
         WHERE p.season_user_id = v_member.id AND p.status = 'pending';
        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES ('membership', v_member.id, 'return_already_paid', v_caller,
                jsonb_build_object('season_id', p_season_id, 'payment_id', v_pay_id,
                                   'terms_version', p_terms_version));

        SELECT psa.stripe_account_id, psa.onboarding_completed INTO v_acct
          FROM player_stripe_account psa
         WHERE psa.player_id = v_league.organizer_id;
        payment_id                  := v_pay_id;
        season_user_id              := v_member.id;
        entry_cents                 := v_s.entry_fee_cents;
        entry_tax_cents             := 0;
        service_fee_cents           := 0;
        fee_tax_cents               := 0;
        amount_charged_cents        := 0;
        credit_applied_cents        := 0;
        organizer_amount_cents      := 0;
        fee_payer                   := v_s.fee_payer;
        payout_timing               := v_s.payout_timing;
        currency                    := v_s.currency;
        organizer_id                := v_league.organizer_id;
        organizer_stripe_account_id := v_acct.stripe_account_id;
        organizer_onboarded         := COALESCE(v_acct.onboarding_completed, false);
        RETURN NEXT;
        RETURN;
    END IF;

    SELECT p.pct_bps, p.flat_cents, p.cap_cents INTO v_pct, v_flat, v_cap
      FROM public.resolve_service_fee_policy(
             v_league.organizer_id, v_s.fee_pct_bps_override,
             v_s.fee_flat_cents_override, v_s.fee_cap_cents_override) p;

    v_fee := public.compute_service_fee_cents(v_s.entry_fee_cents, v_pct, v_flat, v_cap);
    v_tax := public.compute_fee_tax_cents(v_fee);

    -- Entry tax, on the LISTED entry, before credit (twin of the tournament).
    v_entry_tax := public.compute_entry_tax_cents(v_s.entry_fee_cents, v_s.entry_tax_mode);
    v_entry_chg := public.lt_entry_charged_cents(v_s.entry_fee_cents, v_entry_tax, v_s.entry_tax_mode);

    IF v_s.fee_payer = 'player_pays' THEN
        v_charge  := v_entry_chg + v_fee + v_tax;
        v_org_amt := v_entry_chg;
    ELSE
        v_charge  := v_entry_chg;
        v_org_amt := GREATEST(v_entry_chg - v_fee - v_tax, 0);
    END IF;

    -- Claim the slot at payment_pending (the trigger above permits exactly this).
    IF v_member.id IS NULL THEN
        INSERT INTO season_members (season_id, user_id, status, terms_version, terms_accepted_at)
        VALUES (p_season_id, v_caller, 'payment_pending',
                p_terms_version, CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END)
        RETURNING * INTO v_member;
    ELSE
        UPDATE season_members
           SET status       = 'payment_pending',
               terms_version = p_terms_version,
               terms_accepted_at = CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END,
               withdrawn_at = NULL,
               version      = version + 1,
               updated_at   = now()
         WHERE id = v_member.id
        RETURNING * INTO v_member;

        -- Supersede any still-pending attempt so only one reservation is live.
        -- Qualified: season_user_id alone is ambiguous against the OUT param.
        UPDATE lt_registration_payment p
           SET status = 'cancelled', updated_at = now()
         WHERE p.season_user_id = v_member.id AND p.status = 'pending';
    END IF;

    -- Referral credit: Rallia-run (house) events only (see tournament twin) —
    -- reserved before the single ledger insert against a pre-generated id.
    v_pay_id := gen_random_uuid();
    IF EXISTS (SELECT 1 FROM profile pr WHERE pr.id = v_league.organizer_id AND pr.is_house_organizer) THEN
        v_credit := public.reserve_player_credit(v_caller, v_pay_id, v_charge, v_fee + v_tax);
        IF v_credit > 0 THEN
            v_charge  := v_charge - v_credit;
            v_org_amt := GREATEST(v_org_amt - v_credit, 0);
        END IF;
    END IF;

    -- A credit Rallia grants and nobody reimburses is a price reduction, so
    -- the entry tax rides on what the player actually pays for the entry, not
    -- on the listed price. The floor keeps fee + fee tax out of the credit, so
    -- everything drawn came off the entry side. Carved out of the paid amount
    -- in both modes: a fully covered registration carries no tax at all.
    IF v_credit > 0 AND v_s.entry_tax_mode <> 'none' THEN
        v_entry_tax := public.compute_entry_tax_cents(
            GREATEST(v_entry_chg - v_credit, 0), 'included');
    END IF;

    INSERT INTO lt_registration_payment (
        id, season_id, season_user_id, payer_user_id, organizer_id,
        entry_cents, entry_tax_cents, entry_tax_mode,
        service_fee_cents, fee_tax_cents, fee_payer,
        amount_charged_cents, credit_applied_cents, organizer_amount_cents, currency,
        payout_timing, status, expires_at
    ) VALUES (
        v_pay_id, p_season_id, v_member.id, v_caller, v_league.organizer_id,
        v_s.entry_fee_cents, v_entry_tax, v_s.entry_tax_mode,
        v_fee, v_tax, v_s.fee_payer,
        v_charge, v_credit, v_org_amt, v_s.currency,
        v_s.payout_timing, 'pending', now() + interval '15 minutes'
    );

    SELECT psa.stripe_account_id, psa.onboarding_completed INTO v_acct
      FROM player_stripe_account psa
     WHERE psa.player_id = v_league.organizer_id;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', v_member.id, 'begin_paid_enrollment', v_caller,
            jsonb_build_object('season_id', p_season_id, 'payment_id', v_pay_id,
                               'terms_version', p_terms_version));

    payment_id                  := v_pay_id;
    season_user_id              := v_member.id;
    entry_cents                 := v_s.entry_fee_cents;
    entry_tax_cents             := v_entry_tax;
    service_fee_cents           := v_fee;
    fee_tax_cents               := v_tax;
    amount_charged_cents        := v_charge;
    credit_applied_cents        := v_credit;
    organizer_amount_cents      := v_org_amt;
    fee_payer                   := v_s.fee_payer;
    payout_timing               := v_s.payout_timing;
    currency                    := v_s.currency;
    organizer_id                := v_league.organizer_id;
    organizer_stripe_account_id := v_acct.stripe_account_id;
    organizer_onboarded         := COALESCE(v_acct.onboarding_completed, false);

    RETURN NEXT;
END;
$$;

-- Same as 20260910020252: zero for a player whose entry is still paid.
CREATE OR REPLACE FUNCTION public.tournament_fee_quote(p_tournament_id uuid)
RETURNS TABLE (
    entry_cents              integer,   -- the listed price, unchanged by the mode
    entry_tax_cents          integer,   -- GST+QST on the entry (0 when mode = none)
    service_fee_cents        integer,
    fee_tax_cents            integer,   -- GST+QST on the service fee
    total_cents              integer,   -- what the player is charged
    organizer_receives_cents integer,
    fee_payer                fee_payer_enum,
    currency                 varchar,
    refund_policy_kind       refund_policy_kind_enum,
    refund_partial_bps       integer,
    refund_cutoff_at         timestamptz,
    credit_applicable_cents  integer
)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
    t         public.tournaments;
    pol       record;
    fee       integer;
    fee_tax   integer;
    entry_tax integer;
    entry_chg integer;
BEGIN
    SELECT * INTO t FROM public.tournaments WHERE id = p_tournament_id;
    IF t.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
    END IF;

    SELECT * INTO pol FROM public.resolve_service_fee_policy(
        t.organizer_id, t.fee_pct_bps_override, t.fee_flat_cents_override, t.fee_cap_cents_override
    );

    fee     := public.compute_service_fee_cents(t.entry_fee_cents, pol.pct_bps, pol.flat_cents, pol.cap_cents);
    fee_tax := public.compute_fee_tax_cents(fee);

    -- Entry tax. 'included' leaves entry_chg equal to the listed price, so the
    -- charge and every downstream total are untouched; only the split is new.
    entry_tax := public.compute_entry_tax_cents(t.entry_fee_cents, t.entry_tax_mode);
    entry_chg := public.lt_entry_charged_cents(t.entry_fee_cents, entry_tax, t.entry_tax_mode);

    entry_cents       := t.entry_fee_cents;
    entry_tax_cents   := entry_tax;
    service_fee_cents := fee;
    fee_tax_cents     := fee_tax;
    IF t.fee_payer = 'player_pays' THEN
        total_cents              := entry_chg + fee + fee_tax;
        organizer_receives_cents := entry_chg;
    ELSE
        total_cents              := entry_chg;
        organizer_receives_cents := GREATEST(entry_chg - fee - fee_tax, 0);
    END IF;
    fee_payer          := t.fee_payer;
    currency           := t.currency;
    refund_policy_kind := t.refund_policy_kind;
    refund_partial_bps := t.refund_partial_bps;
    refund_cutoff_at   := t.refund_cutoff_at;

    -- Left without a refund: coming back costs nothing.
    IF EXISTS (SELECT 1 FROM tournament_registrations r
              WHERE r.tournament_id = t.id AND r.user_id = auth.uid()
                AND r.status IN ('withdrawn', 'payment_pending')
                AND private.lt_kept_payment(r.id, NULL) IS NOT NULL) THEN
        entry_cents := 0; entry_tax_cents := 0; service_fee_cents := 0; fee_tax_cents := 0;
        total_cents := 0; organizer_receives_cents := 0; credit_applicable_cents := 0;
        RETURN NEXT;
        RETURN;
    END IF;

    -- Preview only: the begin RPC re-resolves and reserves under lock.
    -- Banded like the reserve: full cover, or leave at least fee+tax to
    -- charge — Stripe refuses an amount below its application fee. The entry
    -- tax is not an application fee, so it stays out of the floor.
    credit_applicable_cents := 0;
    IF auth.uid() IS NOT NULL
       AND EXISTS (SELECT 1 FROM profile pr WHERE pr.id = t.organizer_id AND pr.is_house_organizer) THEN
        credit_applicable_cents := public.credit_band_cap(
            public.player_credit_available_cents(auth.uid()), total_cents, fee + fee_tax);
    END IF;
    RETURN NEXT;
END;
$$;

-- Same as 20260910020252: zero for a player whose entry is still paid.
CREATE OR REPLACE FUNCTION public.season_fee_quote(p_season_id uuid)
RETURNS TABLE (
    entry_cents             integer,
    entry_tax_cents         integer,
    service_fee_cents       integer,
    fee_tax_cents           integer,
    total_cents             integer,
    organizer_receives_cents integer,
    fee_payer               fee_payer_enum,
    currency                varchar(3),
    refund_policy_kind      refund_policy_kind_enum,
    refund_partial_bps      integer,
    refund_cutoff_at        timestamptz,
    credit_applicable_cents integer
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_s        seasons;
    v_org      uuid;
    v_pct      integer;
    v_flat     integer;
    v_cap      integer;
    v_fee      integer;
    v_tax      integer;
    v_entry_tax integer;
    v_entry_chg integer;
BEGIN
    SELECT * INTO v_s FROM seasons WHERE id = p_season_id;
    IF v_s.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
    END IF;

    SELECT l.organizer_id INTO v_org FROM leagues l WHERE l.id = v_s.league_id;

    SELECT p.pct_bps, p.flat_cents, p.cap_cents
      INTO v_pct, v_flat, v_cap
      FROM public.resolve_service_fee_policy(
             v_org, v_s.fee_pct_bps_override, v_s.fee_flat_cents_override, v_s.fee_cap_cents_override) p;

    v_fee := public.compute_service_fee_cents(v_s.entry_fee_cents, v_pct, v_flat, v_cap);
    v_tax := public.compute_fee_tax_cents(v_fee);

    v_entry_tax := public.compute_entry_tax_cents(v_s.entry_fee_cents, v_s.entry_tax_mode);
    v_entry_chg := public.lt_entry_charged_cents(v_s.entry_fee_cents, v_entry_tax, v_s.entry_tax_mode);

    entry_cents        := v_s.entry_fee_cents;
    entry_tax_cents    := v_entry_tax;
    service_fee_cents  := v_fee;
    fee_tax_cents      := v_tax;
    fee_payer          := v_s.fee_payer;
    currency           := v_s.currency;
    refund_policy_kind := v_s.refund_policy_kind;
    refund_partial_bps := v_s.refund_partial_bps;
    refund_cutoff_at   := v_s.refund_cutoff_at;

    -- The service-fee customer is the organizer in both modes. The ENTRY tax
    -- is Rallia's own only when Rallia is the organizer, which is what
    -- entry_tax_mode says; for a third-party season it stays 'none'.
    IF v_s.fee_payer = 'player_pays' THEN
        total_cents              := v_entry_chg + v_fee + v_tax;
        organizer_receives_cents := v_entry_chg;
    ELSE
        total_cents              := v_entry_chg;
        organizer_receives_cents := GREATEST(v_entry_chg - v_fee - v_tax, 0);
    END IF;

    -- Left without a refund: coming back costs nothing.
    IF EXISTS (SELECT 1 FROM season_members sm
              WHERE sm.season_id = v_s.id AND sm.user_id = auth.uid()
                AND sm.status IN ('withdrawn', 'payment_pending')
                AND private.lt_kept_payment(NULL, sm.id) IS NOT NULL) THEN
        entry_cents := 0; entry_tax_cents := 0; service_fee_cents := 0; fee_tax_cents := 0;
        total_cents := 0; organizer_receives_cents := 0; credit_applicable_cents := 0;
        RETURN NEXT;
        RETURN;
    END IF;

    -- Banded like the reserve: full cover, or leave at least fee+tax to charge.
    credit_applicable_cents := 0;
    IF auth.uid() IS NOT NULL
       AND EXISTS (SELECT 1 FROM profile pr WHERE pr.id = v_org AND pr.is_house_organizer) THEN
        credit_applicable_cents := public.credit_band_cap(
            public.player_credit_available_cents(auth.uid()), total_cents, v_fee + v_tax);
    END IF;

    RETURN NEXT;
END;
$$;

-- ---------------------------------------------------------------- g105: paid, no draw 7 days after the start
-- Nothing is cancelled before 7 days after updated_at. Turn off:
-- UPDATE public.feature_switch SET enabled = false WHERE key = 'cancel_undrawn_tournaments';
-- Turn back on: the same with enabled = true, updated_at = now().
INSERT INTO public.feature_switch (key, enabled, description)
VALUES ('cancel_undrawn_tournaments', true,
        'Cancel and refund a paid tournament that has no draw 7 days after its planned start, or after this switch was turned on if later.');

CREATE FUNCTION public.lt_cancel_undrawn_tournaments()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_since timestamptz;
    v_t     tournaments;
    v_n     integer := 0;
BEGIN
    SELECT updated_at INTO v_since FROM feature_switch
     WHERE key = 'cancel_undrawn_tournaments' AND enabled;
    IF v_since IS NULL THEN
        RETURN 0;
    END IF;

    FOR v_t IN
        SELECT t.* FROM tournaments t
         WHERE t.status = 'registration_closed'
           AND t.entry_fee_cents > 0
           AND now() >= GREATEST(t.start_date, v_since) + interval '7 days'
           AND NOT EXISTS (SELECT 1 FROM tournament_matches m WHERE m.tournament_id = t.id)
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

SELECT cron.schedule('lt-cancel-undrawn-tournaments', '40 * * * *', 'SELECT public.lt_cancel_undrawn_tournaments();');

-- ---------------------------------------------------------------- grants
DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY[
        'lt_card_back_cents(public.lt_registration_payment)',
        'lt_credit_back_cents(public.lt_registration_payment)',
        'lt_cancel_undrawn_tournaments()']
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
    END LOOP;
    FOREACH f IN ARRAY ARRAY[
        'lt_money_text(bigint, text, boolean)', 'lt_no_draw_reason()', 'lt_no_play_reason()',
        'lt_cancel_reason_text(text, boolean)', 'lt_cancel_refund_text(uuid, uuid, uuid)',
        'lt_cancel_payers(uuid, uuid)', 'lt_notify_organizers_refunding(uuid, uuid)',
        'season_was_played(uuid)', 'lt_kept_payment(uuid, uuid)']
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION private.%s FROM PUBLIC, anon, authenticated', f);
    END LOOP;
END $$;
REVOKE ALL ON FUNCTION public.season_close_preview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.season_close_preview(uuid) TO authenticated, service_role;
