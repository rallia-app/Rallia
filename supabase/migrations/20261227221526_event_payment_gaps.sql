-- ============================================
-- Event payments: late payers, retries, hand-made refunds, restricted organizers
-- ============================================

-- Stripe refuses a card charge under 50 cents, so credit leaves that much or covers it all.
CREATE OR REPLACE FUNCTION public.credit_band_cap(p_avail integer, p_total integer, p_floor integer)
RETURNS integer
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
AS $$
    SELECT CASE
        WHEN COALESCE(p_avail, 0) >= COALESCE(p_total, 0) THEN COALESCE(p_total, 0)
        ELSE LEAST(COALESCE(p_avail, 0),
                   GREATEST(COALESCE(p_total, 0) - GREATEST(COALESCE(p_floor, 0), 50), 0))
    END
$$;

-- Same count as tournament_begin_paid_registration, without this registration.
CREATE FUNCTION private.lt_places_taken(p_tournament_id uuid, p_except uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
    SELECT count(*)::integer
      FROM public.tournament_registrations tr
      LEFT JOIN public.lt_registration_payment p
        ON p.tournament_registration_id = tr.id AND p.status = 'pending'
     WHERE tr.tournament_id = p_tournament_id
       AND tr.id <> p_except
       AND (tr.status IN ('registered', 'pending')
            OR (tr.status = 'payment_pending' AND p.expires_at > now()));
$function$;
REVOKE ALL ON FUNCTION private.lt_places_taken(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- Same as 20261224202841, plus: a payment that lands when the event can no longer
-- take the player (closed, drawn, cancelled, full) is marked for a full refund.
CREATE OR REPLACE FUNCTION public.lt_finalize_paid_registration(p_payment_id uuid)
 RETURNS TABLE(ledger_promoted boolean, seated boolean, already_seated boolean, leg text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_pay     lt_registration_payment;
    v_t       tournaments;
    v_slot    text;
    v_done    boolean;
    v_twin    boolean := false;
    v_open    boolean := true;
BEGIN
    ledger_promoted := false;
    seated          := false;
    already_seated  := false;
    leg             := 'none';

    SELECT * INTO v_pay FROM lt_registration_payment WHERE id = p_payment_id;
    IF NOT FOUND THEN
        RETURN NEXT;
        RETURN;
    END IF;

    -- Event, slot, ledger: the order the begin RPCs lock in.
    IF v_pay.tournament_registration_id IS NOT NULL THEN
        leg := 'tournament';
        SELECT t.* INTO v_t FROM tournaments t
          JOIN tournament_registrations r ON r.tournament_id = t.id
         WHERE r.id = v_pay.tournament_registration_id
           FOR UPDATE OF t;
        SELECT status::text INTO v_slot FROM tournament_registrations
         WHERE id = v_pay.tournament_registration_id FOR UPDATE;
        v_done := COALESCE(v_slot = 'registered', false);
        v_open := v_t.status IN ('registration_open', 'registration_closed')
                  AND NOT EXISTS (SELECT 1 FROM tournament_matches m WHERE m.tournament_id = v_t.id)
                  AND private.lt_places_taken(v_t.id, v_pay.tournament_registration_id)
                      < v_t.max_participants;
    ELSE
        leg := 'season';
        SELECT s.status = 'open' INTO v_open FROM seasons s WHERE s.id = v_pay.season_id FOR SHARE;
        SELECT status::text INTO v_slot FROM season_members
         WHERE id = v_pay.season_user_id FOR UPDATE;
        v_done := COALESCE(v_slot = 'enrolled', false);
    END IF;

    SELECT * INTO v_pay FROM lt_registration_payment WHERE id = p_payment_id FOR UPDATE;

    IF v_pay.status = 'pending' THEN
        -- Seated by another payment: this one is a second charge for one place.
        v_twin := v_done AND EXISTS (
            SELECT 1 FROM lt_registration_payment o
             WHERE o.id <> v_pay.id AND o.status = 'succeeded'
               AND (o.tournament_registration_id = v_pay.tournament_registration_id
                    OR o.season_user_id = v_pay.season_user_id));

        IF (v_slot IS DISTINCT FROM 'payment_pending' AND (NOT v_done OR v_twin))
           OR (v_slot = 'payment_pending' AND NOT v_open) THEN
            UPDATE lt_registration_payment
               SET status = 'cancelled',
                   refund_due_at = CASE WHEN amount_charged_cents > 0 THEN now() END,
                   updated_at = now()
             WHERE id = p_payment_id;
            IF leg = 'tournament' THEN
                UPDATE tournament_registrations SET status = 'withdrawn', withdrawn_at = now()
                 WHERE id = v_pay.tournament_registration_id AND status = 'payment_pending';
            ELSE
                UPDATE season_members SET status = 'withdrawn', withdrawn_at = now()
                 WHERE id = v_pay.season_user_id AND status = 'payment_pending';
            END IF;
            RETURN NEXT;
            RETURN;
        END IF;

        UPDATE lt_registration_payment
           SET status = 'succeeded', updated_at = now()
         WHERE id = p_payment_id;
        ledger_promoted := true;
    ELSIF v_pay.status <> 'succeeded' THEN
        RETURN NEXT;
        RETURN;
    END IF;

    IF ledger_promoted AND v_slot = 'payment_pending' THEN
        IF leg = 'tournament' THEN
            UPDATE tournament_registrations
               SET status = 'registered', approved_at = now()
             WHERE id = v_pay.tournament_registration_id;
        ELSE
            UPDATE season_members
               SET status = 'enrolled', enrolled_at = now()
             WHERE id = v_pay.season_user_id;
        END IF;
        seated := true;
    ELSE
        already_seated := v_done;
    END IF;

    RETURN NEXT;
END;
$function$;

-- A checkout that ended without a payment. The intent must already be dead at Stripe.
-- An invited player gets the invitation back; anyone else frees the place.
CREATE FUNCTION public.lt_release_unpaid_slot(p_payment_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_pay  lt_registration_payment;
    v_t    tournaments;
    v_back boolean;
    v_n    integer := 0;
BEGIN
    SELECT * INTO v_pay FROM lt_registration_payment WHERE id = p_payment_id;
    IF NOT FOUND THEN RETURN false; END IF;

    IF v_pay.tournament_registration_id IS NOT NULL THEN
        SELECT t.* INTO v_t FROM tournaments t
          JOIN tournament_registrations r ON r.tournament_id = t.id
         WHERE r.id = v_pay.tournament_registration_id
           FOR UPDATE OF t;
        PERFORM 1 FROM tournament_registrations WHERE id = v_pay.tournament_registration_id FOR UPDATE;
    ELSE
        PERFORM 1 FROM season_members WHERE id = v_pay.season_user_id FOR UPDATE;
    END IF;

    UPDATE lt_registration_payment SET status = 'cancelled', updated_at = now()
     WHERE id = p_payment_id AND status = 'pending';
    SELECT * INTO v_pay FROM lt_registration_payment WHERE id = p_payment_id;

    -- Paid after all, or the player has started again: the place is not ours to free.
    IF v_pay.status NOT IN ('cancelled', 'failed')
       OR EXISTS (SELECT 1 FROM lt_registration_payment o
                   WHERE o.id <> v_pay.id AND o.status = 'pending'
                     AND (o.tournament_registration_id = v_pay.tournament_registration_id
                          OR o.season_user_id = v_pay.season_user_id)) THEN
        RETURN false;
    END IF;

    IF v_pay.tournament_registration_id IS NULL THEN
        UPDATE season_members SET status = 'withdrawn', withdrawn_at = now()
         WHERE id = v_pay.season_user_id AND status = 'payment_pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        RETURN v_n > 0;
    END IF;

    v_back := v_t.status IN ('registration_open', 'registration_closed')
        AND EXISTS (SELECT 1 FROM leagues_tournaments_audit a
                     WHERE a.scope = 'registration'
                       AND a.entity_id = v_pay.tournament_registration_id
                       AND a.action = 'begin_paid_registration'
                       AND a.payload_after ->> 'payment_id' = p_payment_id::text
                       AND (a.payload_after ->> 'invite_accept')::boolean)
        AND private.lt_places_taken(v_t.id, v_pay.tournament_registration_id) < v_t.max_participants;

    IF v_back THEN
        UPDATE tournament_registrations
           SET status = 'pending', partner_user_id = NULL, withdrawn_at = NULL,
               terms_version = NULL, terms_accepted_at = NULL
         WHERE id = v_pay.tournament_registration_id AND status = 'payment_pending'
           AND invited_by IS NOT NULL;
    ELSE
        UPDATE tournament_registrations SET status = 'withdrawn', withdrawn_at = now()
         WHERE id = v_pay.tournament_registration_id AND status = 'payment_pending';
    END IF;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n > 0;
END;
$function$;

-- A refund made by hand in Stripe. p_refunded_cents is all the charge gave back so far.
-- Returns what changed, or no row when the app already knew.
CREATE FUNCTION public.lt_record_outside_refund(p_payment_id uuid, p_refunded_cents integer)
 RETURNS TABLE(status text, event_name text, still_in boolean, already_paid_out boolean, organizer_amount_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_pay  lt_registration_payment;
    v_t    tournaments;
    v_full boolean;
    v_out  boolean := false;
BEGIN
    SELECT * INTO v_pay FROM lt_registration_payment WHERE id = p_payment_id;
    IF NOT FOUND THEN RETURN; END IF;

    IF v_pay.tournament_registration_id IS NOT NULL THEN
        SELECT t.* INTO v_t FROM tournaments t
          JOIN tournament_registrations r ON r.tournament_id = t.id
         WHERE r.id = v_pay.tournament_registration_id
           FOR UPDATE OF t;
        event_name := v_t.name;
        v_out := v_t.status IN ('registration_open', 'registration_closed')
                 AND NOT EXISTS (SELECT 1 FROM tournament_matches m WHERE m.tournament_id = v_t.id);
        PERFORM 1 FROM tournament_registrations WHERE id = v_pay.tournament_registration_id FOR UPDATE;
    ELSE
        SELECT l.name || ' · ' || s.name, s.status = 'open' INTO event_name, v_out
          FROM seasons s JOIN leagues l ON l.id = s.league_id WHERE s.id = v_pay.season_id;
        PERFORM 1 FROM season_members WHERE id = v_pay.season_user_id FOR UPDATE;
    END IF;

    SELECT * INTO v_pay FROM lt_registration_payment WHERE id = p_payment_id FOR UPDATE;
    -- One of our own jobs has it: the next run looks again.
    IF v_pay.status NOT IN ('succeeded', 'partially_refunded') OR v_pay.settling_until > now()
       OR p_refunded_cents <= v_pay.refund_amount_cents THEN
        RETURN;
    END IF;

    v_full := p_refunded_cents >= lt_entry_paid_cents(v_pay);
    UPDATE lt_registration_payment p
       SET status = CASE WHEN v_full THEN 'refunded' ELSE 'partially_refunded' END::lt_payment_status_enum,
           refund_amount_cents = p_refunded_cents,
           refunded_at = now(), updated_at = now()
     WHERE p.id = p_payment_id;

    -- Everything given back and nothing played yet: the player is out.
    IF v_full AND v_out THEN
        UPDATE tournament_registrations r
           SET status = 'withdrawn', withdrawn_at = now(), version = r.version + 1
         WHERE r.id = v_pay.tournament_registration_id AND r.status = 'registered';
        UPDATE season_members m
           SET status = 'withdrawn', withdrawn_at = now(), version = m.version + 1
         WHERE m.id = v_pay.season_user_id AND m.status = 'enrolled';
    END IF;

    status := CASE WHEN v_full THEN 'refunded' ELSE 'partially_refunded' END;
    still_in := EXISTS (SELECT 1 FROM tournament_registrations r
                         WHERE r.id = v_pay.tournament_registration_id AND r.status = 'registered')
             OR EXISTS (SELECT 1 FROM season_members m
                         WHERE m.id = v_pay.season_user_id AND m.status = 'enrolled');
    already_paid_out := v_pay.stripe_payout_id IS NOT NULL;
    organizer_amount_cents := v_pay.organizer_amount_cents;
    RETURN NEXT;
END;
$function$;

-- The organizer's payment account stopped working while people can sign up:
-- alert the team, and tell the organizer (at most once a week). False = nothing open.
CREATE FUNCTION public.lt_report_restricted_organizer(p_organizer_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev    record;
    v_n     integer;
    v_names text;
    v_fr    boolean := lt_user_is_fr(p_organizer_id);
BEGIN
    WITH ev AS (
        SELECT t.id, t.name::text AS name, 'tournamentId' AS k, t.start_date AS d FROM tournaments t
         WHERE t.organizer_id = p_organizer_id AND t.status = 'registration_open' AND t.entry_fee_cents > 0
        UNION ALL
        SELECT l.id, l.name || ' · ' || s.name, 'leagueId', s.start_date
          FROM seasons s JOIN leagues l ON l.id = s.league_id
         WHERE l.organizer_id = p_organizer_id AND s.status = 'open' AND s.entry_fee_cents > 0)
    SELECT e.*, count(*) OVER () AS n, string_agg(e.name, ', ') OVER () AS names
      INTO v_ev FROM ev e ORDER BY e.d LIMIT 1;
    IF NOT FOUND THEN RETURN false; END IF;
    v_n := v_ev.n;
    v_names := v_ev.names;

    PERFORM lt_payment_alert_raise(
        'organizer_restricted:' || p_organizer_id, 'organizer_restricted',
        'Paid sign-ups are blocked: an organizer''s Stripe account is restricted',
        format('Open events: %s (%s). Nobody can pay by card and payouts wait. The organizer was told in the app and must complete their Stripe account. Organizer %s.',
               v_n, v_names, p_organizer_id),
        true);

    IF NOT EXISTS (SELECT 1 FROM notification n
                    WHERE n.user_id = p_organizer_id AND n.type = 'payouts_setup_required'
                      AND n.created_at > now() - interval '7 days') THEN
        PERFORM insert_notification(
            p_organizer_id, 'payouts_setup_required', v_ev.id,
            CASE WHEN v_fr THEN 'Les inscriptions payantes sont bloquées' ELSE 'Paid sign-ups are blocked' END,
            CASE WHEN v_fr
                 THEN 'Stripe a besoin d''infos de ta part. En attendant, personne ne peut payer son inscription à ' || v_ev.name || '. Ouvre l''événement dans Rallia et complète ton compte de paiement.'
                 ELSE 'Stripe needs information from you. Until then, nobody can pay to join ' || v_ev.name || '. Open it in Rallia and complete your payment account.' END,
            jsonb_build_object(v_ev.k, v_ev.id), 'high');
    END IF;
    RETURN true;
END;
$function$;

-- ---------------------------------------------------------------- grants
DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['lt_release_unpaid_slot(uuid)', 'lt_record_outside_refund(uuid, integer)',
                             'lt_report_restricted_organizer(uuid)'] LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
    END LOOP;
END $$;
