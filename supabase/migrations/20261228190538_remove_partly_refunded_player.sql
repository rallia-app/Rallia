-- An organizer can remove a player whose entry was partly refunded by hand in
-- Stripe, from a season or a tournament. The player gets the rest of the entry.

-- What removing a player gives back. Someone who left with a partial refund and
-- paid again has two payments on the same place: only the last one counts.
CREATE FUNCTION private.lt_owed_on_removal(p public.lt_registration_payment)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT (p.season_user_id IS NULL OR p.stripe_payout_id IS NULL)
       AND (p.status = 'succeeded'
            OR (p.status = 'partially_refunded' AND NOT EXISTS (
                SELECT 1 FROM public.lt_registration_payment later
                 WHERE (later.tournament_registration_id = p.tournament_registration_id
                        OR later.season_user_id = p.season_user_id)
                   AND later.status IN ('succeeded', 'partially_refunded', 'refunded')
                   AND later.created_at > p.created_at)));
$function$;

CREATE FUNCTION private.lt_refund_text(p_user_id uuid, p_payments uuid[])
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
         WHERE p.payer_user_id = p_user_id
           AND p.id = ANY (p_payments)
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

CREATE OR REPLACE FUNCTION private.lt_cancel_refund_text(p_user_id uuid, p_tournament_id uuid, p_season_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT private.lt_refund_text(p_user_id, ARRAY(
        SELECT p.id
          FROM public.lt_registration_payment p
          LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
         WHERE p.payer_user_id = p_user_id
           AND (r.tournament_id = p_tournament_id OR p.season_id = p_season_id)));
$function$;

CREATE FUNCTION private.lt_removal_refund_text(p_user_id uuid, p_registration_id uuid, p_season_member_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    SELECT private.lt_refund_text(p_user_id, ARRAY(
        SELECT p.id
          FROM public.lt_registration_payment p
         WHERE (p.tournament_registration_id = p_registration_id OR p.season_user_id = p_season_member_id)
           AND private.lt_owed_on_removal(p)));
$function$;

REVOKE ALL ON FUNCTION private.lt_owed_on_removal(public.lt_registration_payment),
    private.lt_refund_text(uuid, uuid[]), private.lt_removal_refund_text(uuid, uuid, uuid)
    FROM PUBLIC, anon, authenticated;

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
           CASE WHEN p.dispute_status = 'lost' THEN p.refund_amount_cents ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE private.lt_owed_on_removal(p)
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
    -- Season removed-player leg.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           CASE WHEN p.dispute_status = 'lost' THEN p.refund_amount_cents ELSE public.lt_entry_paid_cents(p) END,
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
     WHERE private.lt_owed_on_removal(p)
       AND p.entry_cents > 0
       AND sm.status = 'disqualified'
       AND s.status <> 'cancelled';   -- cancel leg already covers these
$function$;

CREATE OR REPLACE FUNCTION public.tg_season_member_requires_payment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_fee integer;
BEGIN
    SELECT entry_fee_cents INTO v_fee FROM seasons WHERE id = NEW.season_id;

    -- Free season: nothing to enforce.
    IF COALESCE(v_fee, 0) <= 0 THEN
        RETURN NEW;
    END IF;

    -- Organizer invites may sit 'pending' unpaid; they pay when they accept.
    IF NEW.status = 'pending' AND NEW.invited_by IS NOT NULL THEN
        RETURN NEW;
    END IF;

    -- The checkout reservation and every exit path are always allowed.
    IF NEW.status IN ('payment_pending', 'withdrawn') THEN
        RETURN NEW;
    END IF;

    -- The organizer takes a place or an invitation back, whatever was paid or refunded.
    IF TG_OP = 'UPDATE' AND OLD.status IN ('pending', 'enrolled') AND NEW.status = 'disqualified' THEN
        RETURN NEW;
    END IF;

    -- Landing on 'enrolled' must be paid for. Resolve the payment by
    -- (season_id, user_id) rather than NEW.id: on an upsert's INSERT attempt
    -- NEW.id is a fresh default that nothing references yet.
    IF NOT EXISTS (
        SELECT 1
          FROM lt_registration_payment p
          JOIN season_members sm ON sm.id = p.season_user_id
         WHERE sm.season_id = NEW.season_id
           AND sm.user_id   = NEW.user_id
           AND p.status     = 'succeeded'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PAYMENT_REQUIRED';
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.season_remove_member(
    p_season_member_id uuid,
    p_version_was      integer
)
RETURNS season_members
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_id uuid := auth.uid();
    v_member    season_members;
    v_season    seasons;
    v_row       season_members;
    v_fr        boolean;
    v_name      text;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_member FROM season_members WHERE id = p_season_member_id FOR UPDATE;
    IF v_member.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MEMBER_NOT_FOUND';
    END IF;

    SELECT * INTO v_season FROM seasons WHERE id = v_member.season_id;

    IF NOT (public.is_league_organizer(v_season.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    IF v_member.status NOT IN ('enrolled', 'pending') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_REMOVABLE';
    END IF;
    IF v_member.version <> p_version_was THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
    END IF;

    -- 'disqualified' is the involuntary-exit marker, distinct from the voluntary
    -- 'withdrawn'. An entry with money left on it, not yet paid out, then matches
    -- the removed leg of lt_cancel_refund_candidates and the cron refunds it; a
    -- free entry just drops off the roster. No money guard is needed here: the
    -- release side excludes disqualified members, and the refund leg is gated on
    -- the payout not having gone out, so a removal can neither strand money nor
    -- claw back an entry already settled to the organizer.
    UPDATE season_members
       SET status       = 'disqualified',
           withdrawn_at  = now(),
           version       = version + 1,
           updated_at    = now()
     WHERE id = v_member.id
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', v_row.id, 'remove_member', v_caller_id,
            jsonb_build_object('season_id', v_row.season_id, 'league_id', v_season.league_id,
                               'user_id', v_row.user_id, 'prev_status', v_member.status));

    -- They are told, with what the refund job really gives back.
    IF v_member.user_id <> v_caller_id THEN
        v_fr := public.lt_user_is_fr(v_member.user_id);
        SELECT v_season.name || ' (' || l.name || ')' INTO v_name FROM leagues l WHERE l.id = v_season.league_id;
        PERFORM insert_notification(
            v_member.user_id,
            'season_member_removed',
            v_season.league_id,
            CASE WHEN v_fr THEN 'Tu ne fais plus partie de la saison' ELSE 'You''re no longer in the season' END,
            private.lt_removal_refund_text(v_member.user_id, NULL, v_member.id)
            || CASE WHEN v_fr THEN 'Un organisateur t''a retiré de ' || v_name || '.'
                    ELSE 'An organizer removed you from ' || v_name || '.' END,
            jsonb_build_object('entityKind', 'league', 'leagueId', v_season.league_id, 'seasonId', v_season.id),
            'high');
    END IF;

    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.league_remove_member(p_member_id uuid, p_version_was integer)
 RETURNS league_members
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id uuid := auth.uid();
    v_member    league_members;
    v_league    leagues;
    v_row       league_members;
    v_paid      uuid;
    v_paid_slot uuid;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_member FROM league_members WHERE id = p_member_id FOR UPDATE;
    IF v_member.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MEMBER_NOT_FOUND';
    END IF;

    IF NOT (public.is_league_organizer(v_member.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = v_member.league_id;
    IF v_member.user_id = v_league.organizer_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CANNOT_REMOVE_ORGANIZER';
    END IF;
    IF v_member.user_id = v_caller_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CANNOT_REMOVE_SELF';
    END IF;

    IF v_member.status NOT IN ('active', 'pending', 'suspended') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_REMOVABLE';
    END IF;
    IF v_member.version <> p_version_was THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
    END IF;

    UPDATE league_members
       SET status     = 'inactive',
           left_at    = now(),
           version    = version + 1,
           updated_at = now()
     WHERE id = v_member.id
    RETURNING * INTO v_row;

    -- Removing a queued player also removes them from the queue.
    DELETE FROM league_member_waitlist
     WHERE league_id = v_member.league_id AND user_id = v_member.user_id
       AND promoted_at IS NULL;

    -- They paid an open season: out of it too, which the refund job picks up.
    WITH gone AS (
        UPDATE season_members sm
           SET status       = 'disqualified',
               withdrawn_at = now(),
               version      = sm.version + 1,
               updated_at   = now()
          FROM seasons s
         WHERE s.id = sm.season_id
           AND s.league_id = v_member.league_id
           AND s.status = 'open'
           AND sm.user_id = v_member.user_id
           AND sm.status = 'enrolled'
           AND EXISTS (SELECT 1 FROM lt_registration_payment p
                        WHERE p.season_user_id = sm.id AND p.status IN ('succeeded', 'partially_refunded'))
        RETURNING sm.season_id, sm.id
    )
    SELECT gone.season_id, gone.id INTO v_paid, v_paid_slot FROM gone LIMIT 1;

    -- Payment sheet still open: no place left, a late payment is refunded whole.
    UPDATE season_members sm
       SET status = 'withdrawn', withdrawn_at = now(), version = sm.version + 1, updated_at = now()
      FROM seasons s
     WHERE s.id = sm.season_id AND s.league_id = v_member.league_id
       AND sm.user_id = v_member.user_id AND sm.status = 'payment_pending';

    IF v_paid IS NOT NULL THEN
        PERFORM insert_notifications(jsonb_build_array(jsonb_build_object(
            'user_id', v_member.user_id,
            'type', 'league_member_rejected',
            'target_id', v_member.league_id,
            'title', CASE WHEN public.lt_user_is_fr(v_member.user_id)
                          THEN 'Tu ne fais plus partie de la ligue' ELSE 'You''re no longer in the league' END,
            'body', private.lt_removal_refund_text(v_member.user_id, NULL, v_paid_slot)
                    || CASE WHEN public.lt_user_is_fr(v_member.user_id)
                            THEN 'L''organisateur t''a retiré de ' || v_league.name || '.'
                            ELSE 'The organizer removed you from ' || v_league.name || '.' END,
            'payload', jsonb_build_object('entityKind', 'league', 'leagueId', v_member.league_id, 'seasonId', v_paid),
            'priority', 'high')));
    END IF;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', v_row.id, 'remove_member', v_caller_id,
            jsonb_build_object('league_id', v_member.league_id, 'user_id', v_member.user_id,
                               'prev_status', v_member.status, 'refunded_season_id', v_paid));

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.notify_tournament_registration_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_t_name text;
  v_registrant_name text;
  v_rows jsonb;
  v_declined boolean;
BEGIN
  SELECT name INTO v_t_name FROM tournaments WHERE id = NEW.tournament_id;

  -- A) New (or re-) pending self-request -> organizer side. Organizer-initiated
  --    invites (invited_by set) are excluded — those notify the invitee instead.
  IF NEW.status = 'pending'
     AND NEW.invited_by IS NULL
     AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM NEW.status) THEN
    SELECT trim(first_name || ' ' || coalesce(last_name, ''))
      INTO v_registrant_name
      FROM profile WHERE id = NEW.user_id;

    SELECT jsonb_agg(jsonb_build_object(
      'user_id', o.uid,
      'type', 'tournament_registration_received',
      'target_id', NEW.tournament_id,
      'title', CASE WHEN public.lt_user_is_fr(o.uid)
                 THEN 'Nouvelle demande d''inscription' ELSE 'New registration request' END,
      'body', CASE WHEN public.lt_user_is_fr(o.uid)
                THEN coalesce(nullif(v_registrant_name, ''), 'Un joueur')
                     || ' veut s''inscrire à ' || coalesce(v_t_name, 'ton tournoi') || '.'
                ELSE coalesce(nullif(v_registrant_name, ''), 'A player')
                     || ' wants to join ' || coalesce(v_t_name, 'your tournament') || '.'
              END,
      'payload', jsonb_build_object(
        'tournamentId', NEW.tournament_id,
        'tournamentName', v_t_name,
        'registrationId', NEW.id,
        'registrantId', NEW.user_id,
        'registrantName', v_registrant_name
      ),
      'priority', 'normal'
    ))
    INTO v_rows
    FROM (
      SELECT t.organizer_id AS uid FROM tournaments t WHERE t.id = NEW.tournament_id
      UNION
      SELECT co.user_id FROM tournament_co_organizers co WHERE co.tournament_id = NEW.tournament_id
    ) o
    WHERE o.uid IS NOT NULL
      AND o.uid IS DISTINCT FROM v_actor;

    IF v_rows IS NOT NULL THEN
      PERFORM insert_notifications(v_rows);
    END IF;

  -- B) Approved by someone outside the entry (organizer or future approval RPC)
  ELSIF TG_OP = 'UPDATE'
        AND OLD.status = 'pending' AND NEW.status = 'registered'
        AND v_actor IS DISTINCT FROM NEW.user_id
        AND v_actor IS DISTINCT FROM NEW.partner_user_id THEN
    PERFORM insert_notification(
      m,
      'tournament_registration_approved',
      NEW.tournament_id,
      CASE WHEN public.lt_user_is_fr(m) THEN 'Inscription approuvée' ELSE 'You''re in' END,
      CASE WHEN public.lt_user_is_fr(m)
        THEN 'Ton inscription à ' || coalesce(v_t_name, 'ce tournoi') || ' a été approuvée.'
        ELSE 'Your registration for ' || coalesce(v_t_name, 'the tournament') || ' was approved.'
      END,
      jsonb_build_object('tournamentId', NEW.tournament_id, 'tournamentName', v_t_name),
      'high'
    )
    FROM unnest(array_remove(ARRAY[NEW.user_id, NEW.partner_user_id], NULL)) m;

  -- C) Removed by an organizer, or a request the organizer turned down
  ELSIF TG_OP = 'UPDATE'
        AND NEW.status = 'disqualified'
        AND OLD.status IN ('registered', 'pending', 'waitlisted') THEN
    v_declined := OLD.status = 'pending' AND OLD.invited_by IS NULL;
    PERFORM insert_notification(
      m,
      'tournament_registration_removed',
      NEW.tournament_id,
      CASE WHEN v_declined AND public.lt_user_is_fr(m) THEN 'Demande refusée'
           WHEN v_declined THEN 'Request declined'
           WHEN public.lt_user_is_fr(m) THEN 'Retiré du tournoi'
           ELSE 'Removed from tournament' END,
      -- A mid-pool exit keeps the entry with the event, so no refund is announced.
      CASE WHEN NEW.forfeited_at IS NULL
           THEN private.lt_removal_refund_text(m, NEW.id, NULL) ELSE '' END
      || CASE WHEN v_declined AND public.lt_user_is_fr(m)
             THEN 'Ta demande d''inscription à ' || coalesce(v_t_name, 'ce tournoi') || ' n''a pas été retenue.'
           WHEN v_declined
             THEN 'Your request to join ' || coalesce(v_t_name, 'the tournament') || ' wasn''t accepted.'
           WHEN public.lt_user_is_fr(m)
             THEN 'Un organisateur t''a retiré de ' || coalesce(v_t_name, 'ce tournoi') || '.'
           ELSE 'An organizer removed you from ' || coalesce(v_t_name, 'the tournament') || '.'
      END,
      jsonb_build_object('tournamentId', NEW.tournament_id, 'tournamentName', v_t_name, 'declined', v_declined),
      'high'
    )
    FROM unnest(array_remove(ARRAY[NEW.user_id, NEW.partner_user_id], NULL)) m
    WHERE m IS DISTINCT FROM v_actor;
  END IF;

  -- Clear the now-stale organizer invitation notification once a pending invite
  -- is resolved (accepted, declined/withdrawn, or removed by an organizer).
  IF TG_OP = 'UPDATE'
     AND OLD.status = 'pending'
     AND OLD.invited_by IS NOT NULL
     AND NEW.status IS DISTINCT FROM 'pending' THEN
    DELETE FROM notification
     WHERE type      = 'tournament_invitation'
       AND target_id = NEW.tournament_id
       AND user_id   = NEW.user_id;
  END IF;

  RETURN NEW;
END;
$function$;

-- One more column: what was already refunded.
DROP FUNCTION public.season_removal_refund_preview(uuid, uuid);
CREATE FUNCTION public.season_removal_refund_preview(p_season_id uuid, p_user_id uuid)
 RETURNS TABLE(card_cents bigint, credit_cents bigint, refunded_cents bigint, currency character varying)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (public.is_admin() OR EXISTS (
        SELECT 1 FROM seasons s WHERE s.id = p_season_id AND public.is_league_organizer(s.league_id)
    )) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    RETURN QUERY
    SELECT COALESCE(sum(public.lt_card_back_cents(p)), 0)::bigint,
           COALESCE(sum(public.lt_credit_back_cents(p)), 0)::bigint,
           COALESCE(sum(p.refund_amount_cents), 0)::bigint,
           max(p.currency)::varchar(3)
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
     WHERE sm.season_id = p_season_id
       AND sm.user_id = p_user_id
       AND sm.status IN ('enrolled', 'pending')
       AND private.lt_owed_on_removal(p);
END;
$function$;

CREATE FUNCTION public.tournament_removal_refund_preview(p_registration_id uuid)
 RETURNS TABLE(card_cents bigint, credit_cents bigint, refunded_cents bigint, currency character varying)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (public.is_admin() OR EXISTS (
        SELECT 1 FROM tournament_registrations r
         WHERE r.id = p_registration_id AND public.is_tournament_organizer(r.tournament_id)
    )) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    RETURN QUERY
    SELECT COALESCE(sum(public.lt_card_back_cents(p)), 0)::bigint,
           COALESCE(sum(public.lt_credit_back_cents(p)), 0)::bigint,
           COALESCE(sum(p.refund_amount_cents), 0)::bigint,
           max(p.currency)::varchar(3)
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
     WHERE r.id = p_registration_id
       AND r.status IN ('registered', 'pending', 'waitlisted')
       AND private.lt_owed_on_removal(p);
END;
$function$;

REVOKE ALL ON FUNCTION public.season_removal_refund_preview(uuid, uuid),
    public.tournament_removal_refund_preview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.season_removal_refund_preview(uuid, uuid),
    public.tournament_removal_refund_preview(uuid) TO authenticated, service_role;
