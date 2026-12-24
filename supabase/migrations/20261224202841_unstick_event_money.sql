-- ============================================
-- Event money that got stuck: late payments, partial refunds, silent failures
-- ============================================

-- ---------------------------------------------------------------- ledger columns
ALTER TABLE public.lt_registration_payment
    ADD COLUMN IF NOT EXISTS refund_due_at  timestamptz,
    ADD COLUMN IF NOT EXISTS settling_until timestamptz;

COMMENT ON COLUMN public.lt_registration_payment.refund_due_at IS
    'Set when the player was charged but could not be seated: the whole charge is owed back.';
COMMENT ON COLUMN public.lt_registration_payment.settling_until IS
    'Short lock held by the job that is moving this money (see lt_claim_payment).';

CREATE INDEX IF NOT EXISTS lt_reg_payment_refund_due_idx
    ON public.lt_registration_payment (refund_due_at)
    WHERE refund_due_at IS NOT NULL AND status IN ('failed', 'cancelled');

-- ---------------------------------------------------------------- amounts
-- What the player really paid towards the entry: no service fee, no credit.
CREATE OR REPLACE FUNCTION public.lt_entry_paid_cents(p public.lt_registration_payment)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE WHEN p.fee_payer = 'player_pays'
                THEN GREATEST(p.amount_charged_cents - p.service_fee_cents - p.fee_tax_cents, 0)
                ELSE p.amount_charged_cents END;
$function$;

-- What is still owed to the organizer for one entry.
CREATE OR REPLACE FUNCTION public.lt_unpaid_share_cents(p public.lt_registration_payment)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN p.stripe_payout_id IS NOT NULL OR p.refund_due_at IS NOT NULL THEN 0
        WHEN p.status = 'succeeded' THEN p.organizer_amount_cents
        WHEN p.status = 'partially_refunded'
            THEN GREATEST(p.organizer_amount_cents - p.refund_amount_cents, 0)
        ELSE 0 END;
$function$;

-- ---------------------------------------------------------------- payouts
-- Return type changes, so drop first (service_role grant restated below).
DROP FUNCTION IF EXISTS public.lt_release_candidates();
CREATE FUNCTION public.lt_release_candidates()
 RETURNS TABLE(payment_id uuid, stripe_charge_id text, organizer_id uuid, organizer_amount_cents integer, currency character varying, organizer_stripe_account_id text, organizer_onboarded boolean, stripe_payment_intent_id text, refund_amount_cents integer, event_id uuid, event_name text, due_at timestamptz)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT p.id, p.stripe_charge_id, p.organizer_id, public.lt_unpaid_share_cents(p), p.currency,
           psa.stripe_account_id, COALESCE(psa.onboarding_completed, false),
           p.stripe_payment_intent_id, p.refund_amount_cents, t.id, t.name,
           GREATEST(t.end_date, t.completed_at) + interval '24 hours'
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
      LEFT JOIN player_stripe_account psa ON psa.player_id = p.organizer_id
     WHERE public.lt_unpaid_share_cents(p) > 0
       AND t.status = 'completed'
       AND t.end_date < now() - interval '24 hours'
       AND (r.status <> 'disqualified' OR r.forfeited_at IS NOT NULL)
    UNION ALL
    -- Season leg: a season's "event end" is its close, guarded by the same 24h
    -- settle delay so late corrections/refunds land first. Removed (disqualified)
    -- members are excluded so their entry is refunded, not paid out.
    SELECT p.id, p.stripe_charge_id, p.organizer_id, public.lt_unpaid_share_cents(p), p.currency,
           psa.stripe_account_id, COALESCE(psa.onboarding_completed, false),
           p.stripe_payment_intent_id, p.refund_amount_cents, s.id, l.name || ' · ' || s.name,
           s.closed_at + interval '24 hours'
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
      JOIN leagues l ON l.id = s.league_id
      LEFT JOIN player_stripe_account psa ON psa.player_id = p.organizer_id
     WHERE public.lt_unpaid_share_cents(p) > 0
       AND s.status = 'closed'
       AND s.closed_at < now() - interval '24 hours'
       AND sm.status <> 'disqualified';
$function$;

-- Connected accounts whose payouts the job must look at this hour.
CREATE OR REPLACE FUNCTION public.lt_payout_accounts()
 RETURNS TABLE(stripe_account_id text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT DISTINCT psa.stripe_account_id
      FROM player_stripe_account psa
     WHERE psa.stripe_account_id IS NOT NULL
       AND (EXISTS (SELECT 1 FROM lt_registration_payment p
                     WHERE p.organizer_id = psa.player_id
                       AND p.released_at > now() - interval '30 days')
            OR psa.player_id IN (SELECT c.organizer_id FROM lt_release_candidates() c));
$function$;

-- One job at a time may move the money of one entry; also re-checks its state.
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
             WHEN 'cancel_refund' THEN status = 'succeeded' AND refund_due_at IS NULL
             WHEN 'late_refund' THEN status IN ('failed', 'cancelled') AND refund_due_at IS NOT NULL
             ELSE false END;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n > 0;
END;
$function$;

-- ---------------------------------------------------------------- refunds
CREATE OR REPLACE FUNCTION public.lt_cancel_refund_candidates()
 RETURNS TABLE(payment_id uuid, stripe_payment_intent_id text, stripe_charge_id text, entry_cents integer, currency character varying, payout_timing payout_timing_enum, released_transfer_id text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    -- Tournament leg: the organizer called the whole event off.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           public.lt_entry_paid_cents(p),
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN tournament_registrations r ON r.id = p.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND t.status = 'cancelled'
    UNION ALL
    -- Tournament removed-player leg. forfeited_at excludes the mid-pool exit:
    -- that player had their window, so the entry stays with the event.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           public.lt_entry_paid_cents(p),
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
           public.lt_entry_paid_cents(p),
           p.currency, p.payout_timing, p.released_transfer_id
      FROM lt_registration_payment p
      JOIN season_members sm ON sm.id = p.season_user_id
      JOIN seasons s ON s.id = p.season_id
     WHERE p.status = 'succeeded'
       AND p.entry_cents > 0
       AND s.status = 'cancelled'
    UNION ALL
    -- Season removed-player leg. payout_id IS NULL keeps an already-settled entry
    -- (removed after the season closed and paid out) from being clawed back.
    SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id,
           public.lt_entry_paid_cents(p),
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

CREATE OR REPLACE FUNCTION public.tournament_request_refund(p_registration_id uuid, p_version_was integer)
 RETURNS TABLE(payment_id uuid, stripe_payment_intent_id text, stripe_charge_id text, payout_timing payout_timing_enum, entry_cents integer, refundable_entry_cents integer, released_transfer_id text, currency character varying)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller     uuid := auth.uid();
    v_reg        tournament_registrations;
    v_t          tournaments;
    v_pay        lt_registration_payment;
    v_base       integer;
    v_refundable integer;
    v_full       boolean := false;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_reg
      FROM tournament_registrations
     WHERE id = p_registration_id AND user_id = v_caller;
    IF v_reg.id IS NULL THEN
        IF EXISTS (SELECT 1 FROM tournament_registrations WHERE id = p_registration_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_OWNER';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REGISTRATION_NOT_FOUND';
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_reg.tournament_id;
    IF v_t.status <> 'registration_open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WITHDRAW_NOT_ALLOWED';
    END IF;

    SELECT * INTO v_pay
      FROM lt_registration_payment
     WHERE tournament_registration_id = v_reg.id AND status = 'succeeded'
     ORDER BY created_at DESC
     LIMIT 1;
    IF v_pay.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NO_PAID_REGISTRATION';
    END IF;

    -- Refundable ENTRY per policy + cutoff. The service fee is never included.
    -- The entry tax IS: a partial policy prorates entry and tax together.
    v_base := public.lt_entry_paid_cents(v_pay);

    IF v_t.refund_policy_kind = 'none'
       OR (v_t.refund_cutoff_at IS NOT NULL AND now() > v_t.refund_cutoff_at) THEN
        v_refundable := 0;
    ELSIF v_t.refund_policy_kind = 'full' THEN
        v_refundable := v_base;
        v_full       := true;
    ELSE  -- partial
        v_refundable := CAST(
            ROUND(v_base::numeric * COALESCE(v_t.refund_partial_bps, 0) / 10000.0)
            AS integer);
    END IF;

    -- Withdraw. The version lock makes a double-tap fail the second time, which
    -- is what prevents a double refund.
    UPDATE tournament_registrations
       SET status = 'withdrawn', withdrawn_at = now(), version = version + 1, updated_at = now()
     WHERE id = v_reg.id
       AND version = p_version_was
       AND status IN ('registered', 'pending', 'waitlisted')
    RETURNING * INTO v_reg;
    IF v_reg.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
    END IF;

    -- Entry fully covered by credit: no card to refund, so give the credit back here.
    IF v_full AND v_base = 0 THEN
        UPDATE lt_registration_payment p
           SET status = 'refunded', refunded_at = now(), updated_at = now()
         WHERE p.id = v_pay.id AND p.status = 'succeeded';
    END IF;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('registration', p_registration_id, 'withdraw_refund', v_caller,
            jsonb_build_object('payment_id', v_pay.id, 'refundable_entry_cents', v_refundable));

    payment_id               := v_pay.id;
    stripe_payment_intent_id := v_pay.stripe_payment_intent_id;
    stripe_charge_id         := v_pay.stripe_charge_id;
    payout_timing            := v_pay.payout_timing;
    entry_cents              := v_base;
    refundable_entry_cents   := v_refundable;
    released_transfer_id     := v_pay.released_transfer_id;
    currency                 := v_pay.currency;
    RETURN NEXT;
END;
$function$;

CREATE OR REPLACE FUNCTION public.season_request_refund(p_season_member_id uuid, p_version_was integer)
 RETURNS TABLE(payment_id uuid, stripe_payment_intent_id text, stripe_charge_id text, payout_timing payout_timing_enum, entry_cents integer, refundable_entry_cents integer, released_transfer_id text, currency character varying)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller uuid := auth.uid();
    v_member season_members;
    v_s      seasons;
    v_pay    lt_registration_payment;
    v_base   integer;
    v_refund integer;
    v_full   boolean := false;
    v_rows   integer;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_member FROM season_members WHERE id = p_season_member_id;
    IF v_member.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ENROLLMENT_NOT_FOUND';
    END IF;

    IF v_member.user_id <> v_caller THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_OWNER';
    END IF;

    SELECT * INTO v_s FROM seasons WHERE id = v_member.season_id;
    IF v_s.status <> 'open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WITHDRAW_NOT_ALLOWED';
    END IF;

    SELECT * INTO v_pay
      FROM lt_registration_payment
     WHERE season_user_id = p_season_member_id AND status = 'succeeded'
     ORDER BY created_at DESC
     LIMIT 1;
    IF v_pay.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NO_PAID_ENROLLMENT';
    END IF;

    -- Refund policy applies to the ENTRY only. The service fee and the GST/QST
    -- on it are never returned (20260710210000): Rallia has already remitted
    -- it. Entry tax is a different animal and goes back with the entry.
    v_base := public.lt_entry_paid_cents(v_pay);

    IF v_s.refund_policy_kind = 'none'
       OR (v_s.refund_cutoff_at IS NOT NULL AND now() > v_s.refund_cutoff_at) THEN
        v_refund := 0;
    ELSIF v_s.refund_policy_kind = 'full' THEN
        v_refund := v_base;
        v_full   := true;
    ELSE
        v_refund := ROUND(v_base * COALESCE(v_s.refund_partial_bps, 0) / 10000.0);
    END IF;

    -- The optimistic lock here is the double-refund guard: a second concurrent
    -- request finds the row already withdrawn / version-bumped and loses.
    UPDATE season_members
       SET status       = 'withdrawn',
           withdrawn_at = now(),
           version      = version + 1,
           updated_at   = now()
     WHERE id      = p_season_member_id
       AND version = p_version_was
       AND status IN ('enrolled', 'pending');
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows = 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
    END IF;

    -- Entry fully covered by credit: no card to refund, so give the credit back here.
    IF v_full AND v_base = 0 THEN
        UPDATE lt_registration_payment p
           SET status = 'refunded', refunded_at = now(), updated_at = now()
         WHERE p.id = v_pay.id AND p.status = 'succeeded';
    END IF;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', p_season_member_id, 'withdraw_refund', v_caller,
            jsonb_build_object('payment_id', v_pay.id, 'refundable_entry_cents', v_refund));

    payment_id               := v_pay.id;
    stripe_payment_intent_id := v_pay.stripe_payment_intent_id;
    stripe_charge_id         := v_pay.stripe_charge_id;
    payout_timing            := v_pay.payout_timing;
    entry_cents              := v_base;
    refundable_entry_cents   := v_refund;
    released_transfer_id     := v_pay.released_transfer_id;
    currency                 := v_pay.currency;

    RETURN NEXT;
END;
$function$;

-- ---------------------------------------------------------------- finalize
-- Same contract as 20260826170000, plus: a payment that cannot be seated is no
-- longer promoted (it would be paid to the organizer), its refund is recorded.
CREATE OR REPLACE FUNCTION public.lt_finalize_paid_registration(p_payment_id uuid)
 RETURNS TABLE(ledger_promoted boolean, seated boolean, already_seated boolean, leg text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_pay     lt_registration_payment;
    v_slot    text;
    v_done    boolean;
    v_twin    boolean := false;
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

    -- Slot before ledger, the order the begin RPCs lock in.
    IF v_pay.tournament_registration_id IS NOT NULL THEN
        leg := 'tournament';
        SELECT status::text INTO v_slot FROM tournament_registrations
         WHERE id = v_pay.tournament_registration_id FOR UPDATE;
        v_done := COALESCE(v_slot = 'registered', false);
    ELSE
        leg := 'season';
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

        IF v_slot IS DISTINCT FROM 'payment_pending' AND (NOT v_done OR v_twin) THEN
            UPDATE lt_registration_payment
               SET status = 'cancelled',
                   refund_due_at = CASE WHEN amount_charged_cents > 0 THEN now() END,
                   updated_at = now()
             WHERE id = p_payment_id;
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

    IF v_slot = 'payment_pending' THEN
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

-- ---------------------------------------------------------------- archive + earnings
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
                -- A partly refunded entry of a cancelled event is never paid out.
                OR (p.status = 'partially_refunded' AND public.lt_unpaid_share_cents(p) > 0
                    AND EXISTS (SELECT 1 FROM tournaments t
                                 WHERE t.id = p_tournament_id AND t.status = 'completed')))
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

CREATE OR REPLACE FUNCTION public.lt_event_earnings(p_tournament_id uuid DEFAULT NULL::uuid, p_season_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(paid_count integer, pending_count integer, refunded_count integer, entry_cents bigint, service_fee_cents bigint, fee_tax_cents bigint, charged_cents bigint, refunded_cents bigint, net_to_organizer_cents bigint, released_count integer, currency character varying)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_org uuid;
BEGIN
    IF (p_tournament_id IS NULL) = (p_season_id IS NULL) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ONE_EVENT_ID_REQUIRED';
    END IF;

    IF p_tournament_id IS NOT NULL THEN
        SELECT t.organizer_id INTO v_org FROM tournaments t WHERE t.id = p_tournament_id;
        IF v_org IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
        END IF;
    ELSE
        SELECT l.organizer_id INTO v_org
          FROM seasons s JOIN leagues l ON l.id = s.league_id
         WHERE s.id = p_season_id;
        IF v_org IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
        END IF;
    END IF;

    -- The money view is the organizer's (or an admin's). Participants have
    -- their own RLS-scoped ledger rows; this aggregate is not for them.
    IF v_org IS DISTINCT FROM auth.uid() AND NOT public.is_admin() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    RETURN QUERY
    SELECT
        COUNT(*) FILTER (WHERE p.status = 'succeeded')::integer,
        COUNT(*) FILTER (WHERE p.status = 'pending')::integer,
        COUNT(*) FILTER (WHERE p.status = 'refunded')::integer,
        COALESCE(SUM(p.entry_cents)          FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.service_fee_cents)    FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.fee_tax_cents)        FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.amount_charged_cents) FILTER (WHERE p.status = 'succeeded'), 0)::bigint,
        COALESCE(SUM(p.refund_amount_cents), 0)::bigint,
        COALESCE(SUM(GREATEST(p.organizer_amount_cents - p.refund_amount_cents, 0))
                 FILTER (WHERE p.status IN ('succeeded', 'partially_refunded')), 0)::bigint,
        COUNT(*) FILTER (WHERE p.released_at IS NOT NULL)::integer,
        MAX(p.currency)::varchar(3)
    FROM lt_registration_payment p
    LEFT JOIN tournament_registrations r ON r.id = p.tournament_registration_id
    WHERE (p_tournament_id IS NOT NULL AND r.tournament_id = p_tournament_id)
       OR (p_season_id IS NOT NULL AND p.season_id = p_season_id);
END;
$function$;

-- ---------------------------------------------------------------- team alerts
CREATE TABLE public.lt_payment_alert (
    key           text PRIMARY KEY,
    kind          text NOT NULL,
    title         text NOT NULL,
    detail        text NOT NULL,
    -- true: still-open problem, reminded weekly. false: one-time event.
    remind        boolean NOT NULL,
    first_seen_at timestamptz NOT NULL DEFAULT now(),
    last_seen_at  timestamptz NOT NULL DEFAULT now(),
    claimed_until timestamptz,
    notified_at   timestamptz,
    resolved_at   timestamptz
);
ALTER TABLE public.lt_payment_alert ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lt_payment_alert FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.lt_payment_alert TO service_role;
COMMENT ON TABLE public.lt_payment_alert IS
    'Money problems the team is e-mailed about, once each. Server only.';

CREATE OR REPLACE FUNCTION public.lt_payment_alert_raise(p_key text, p_kind text, p_title text, p_detail text, p_remind boolean DEFAULT true)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    INSERT INTO lt_payment_alert AS a (key, kind, title, detail, remind)
    VALUES (p_key, p_kind, p_title, p_detail, p_remind)
    ON CONFLICT (key) DO UPDATE
       SET title = EXCLUDED.title, detail = EXCLUDED.detail, remind = EXCLUDED.remind,
           last_seen_at = now(),
           -- Back after a day or more without it: tell the team again.
           notified_at = CASE WHEN a.remind AND a.resolved_at < now() - interval '24 hours'
                              THEN NULL ELSE a.notified_at END,
           resolved_at = NULL;
$function$;

-- Alerts to e-mail now. Two runs never get the same one; an e-mail that fails is
-- offered again once the claim runs out.
CREATE OR REPLACE FUNCTION public.lt_payment_alerts_claim()
 RETURNS TABLE(key text, kind text, title text, detail text, first_seen_at timestamptz, is_reminder boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    UPDATE lt_payment_alert
       SET resolved_at = now()
     WHERE resolved_at IS NULL AND remind AND last_seen_at < now() - interval '3 hours';

    RETURN QUERY
    UPDATE lt_payment_alert a
       SET claimed_until = now() + interval '10 minutes'
     WHERE a.resolved_at IS NULL
       AND (a.claimed_until IS NULL OR a.claimed_until < now())
       AND (a.notified_at IS NULL OR (a.remind AND a.notified_at < now() - interval '7 days'))
    RETURNING a.key, a.kind, a.title, a.detail, a.first_seen_at, a.notified_at IS NOT NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lt_payment_alerts_sent(p_keys text[])
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    UPDATE lt_payment_alert SET notified_at = now(), claimed_until = NULL WHERE key = ANY (p_keys);
$function$;

-- Problems visible from the database alone.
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
     WHERE c.due_at < now() - interval '3 days'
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
    -- Kept part of a partial refund, then the whole event was called off.
    SELECT 'cancelled_leftover:' || u.id, 'cancelled_leftover',
           'Cancelled event, part of an entry still with the organizer: ' || COALESCE(t.name, l.name || ' · ' || s.name),
           format('The player withdrew with a partial refund before the event was cancelled. %s %s stays in the organizer''s Stripe balance and nothing pays it out or returns it. Payment %s.',
                  to_char(u.share_cents / 100.0, 'FM999999990.00'), u.currency, u.id),
           false
      FROM unpaid u
      LEFT JOIN tournament_registrations r ON r.id = u.tournament_registration_id
      LEFT JOIN tournaments t ON t.id = r.tournament_id
      LEFT JOIN seasons s ON s.id = u.season_id
      LEFT JOIN leagues l ON l.id = s.league_id
     WHERE u.status = 'partially_refunded' AND (t.status = 'cancelled' OR s.status = 'cancelled')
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

-- ---------------------------------------------------------------- grants (server only)
DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY[
        'lt_entry_paid_cents(public.lt_registration_payment)',
        'lt_unpaid_share_cents(public.lt_registration_payment)',
        'lt_release_candidates()', 'lt_payout_accounts()', 'lt_claim_payment(uuid, text)',
        'lt_payment_alert_raise(text, text, text, text, boolean)',
        'lt_payment_alerts_claim()', 'lt_payment_alerts_sent(text[])', 'lt_money_watchlist()']
    LOOP
        EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
        EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
    END LOOP;
END $$;
