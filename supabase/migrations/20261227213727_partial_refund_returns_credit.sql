-- ============================================
-- A partial refund gives back the same share of the credit
-- ============================================

ALTER TABLE public.lt_registration_payment
    ADD COLUMN credit_refund_cents integer NOT NULL DEFAULT 0
        CONSTRAINT lt_registration_payment_credit_refund_chk
        CHECK (credit_refund_cents BETWEEN 0 AND credit_applied_cents);
COMMENT ON COLUMN public.lt_registration_payment.credit_refund_cents IS
    'Credit given back when the player withdrew. The card part is refund_amount_cents.';

-- Credit part of a partial refund. Card part + credit part = the policy share of
-- the entry, to the cent. The service fee is never part of it.
CREATE FUNCTION private.lt_partial_credit_back_cents(p public.lt_registration_payment, p_bps integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
    WITH e AS (
        SELECT public.lt_entry_paid_cents(p) AS card,
               GREATEST(p.amount_charged_cents + p.credit_applied_cents
                        - CASE WHEN p.fee_payer = 'player_pays'
                               THEN p.service_fee_cents + p.fee_tax_cents ELSE 0 END, 0) AS entry)
    SELECT CASE WHEN p.credit_applied_cents = 0 THEN 0
                ELSE LEAST(GREATEST(ROUND(e.entry * COALESCE(p_bps, 0) / 10000.0)
                                    - ROUND(e.card * COALESCE(p_bps, 0) / 10000.0), 0),
                           p.credit_applied_cents)::integer END
      FROM e;
$function$;
REVOKE ALL ON FUNCTION private.lt_partial_credit_back_cents(public.lt_registration_payment, integer)
    FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_lt_payment_credit_sync()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_left integer;
    v_take integer;
    rec    record;
BEGIN
    IF NEW.status = 'succeeded' THEN
        UPDATE public.player_credit_redemption
           SET status = 'redeemed', updated_at = now()
         WHERE payment_id = NEW.id AND status = 'pending';
    ELSIF NEW.status IN ('cancelled', 'failed') THEN
        UPDATE public.player_credit_redemption
           SET status = 'released', updated_at = now()
         WHERE payment_id = NEW.id AND status = 'pending';
    ELSIF NEW.status = 'refunded' THEN
        -- Organizer-cancelled: the credit part returns to the balance.
        UPDATE public.player_credit_redemption
           SET status = 'released', updated_at = now()
         WHERE payment_id = NEW.id AND status IN ('pending', 'redeemed');
    ELSIF NEW.status = 'partially_refunded' THEN
        -- Credit that lasts longest first. A split draw keeps the two parts on record.
        v_left := NEW.credit_refund_cents;
        FOR rec IN
            SELECT r.id, r.credit_id, r.amount_cents
              FROM public.player_credit_redemption r
              JOIN public.player_credit c ON c.id = r.credit_id
             WHERE r.payment_id = NEW.id AND r.status = 'redeemed'
             ORDER BY c.expires_at DESC NULLS FIRST, r.id
               FOR UPDATE OF r
        LOOP
            EXIT WHEN v_left <= 0;
            v_take := LEAST(v_left, rec.amount_cents);
            v_left := v_left - v_take;
            IF v_take = rec.amount_cents THEN
                UPDATE public.player_credit_redemption
                   SET status = 'released', updated_at = now() WHERE id = rec.id;
            ELSE
                UPDATE public.player_credit_redemption
                   SET amount_cents = amount_cents - v_take, updated_at = now() WHERE id = rec.id;
                INSERT INTO public.player_credit_redemption (credit_id, payment_id, amount_cents, status)
                VALUES (rec.credit_id, NEW.id, v_take, 'released');
            END IF;
        END LOOP;
    END IF;
    RETURN NEW;
END;
$function$;

-- Same as 20261224202841, plus the credit part.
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
    v_credit     integer := 0;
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
        v_credit     := v_pay.credit_applied_cents;
        v_full       := true;
    ELSE  -- partial
        v_refundable := CAST(
            ROUND(v_base::numeric * COALESCE(v_t.refund_partial_bps, 0) / 10000.0)
            AS integer);
        v_credit := private.lt_partial_credit_back_cents(v_pay, v_t.refund_partial_bps);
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

    -- Nothing goes back to the card: no later step closes the row, so do it here.
    -- Otherwise the credit returns when the card refund is recorded.
    UPDATE lt_registration_payment p
       SET credit_refund_cents = v_credit,
           status      = CASE WHEN v_refundable > 0 THEN p.status
                              WHEN v_full THEN 'refunded'
                              WHEN v_credit > 0 THEN 'partially_refunded'
                              ELSE p.status END::lt_payment_status_enum,
           refunded_at = CASE WHEN v_refundable = 0 AND (v_full OR v_credit > 0) THEN now() ELSE p.refunded_at END,
           updated_at  = now()
     WHERE p.id = v_pay.id AND p.status = 'succeeded';

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('registration', p_registration_id, 'withdraw_refund', v_caller,
            jsonb_build_object('payment_id', v_pay.id, 'refundable_entry_cents', v_refundable,
                               'credit_refund_cents', v_credit));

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
    v_credit integer := 0;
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
        v_credit := v_pay.credit_applied_cents;
        v_full   := true;
    ELSE
        v_refund := ROUND(v_base * COALESCE(v_s.refund_partial_bps, 0) / 10000.0);
        v_credit := private.lt_partial_credit_back_cents(v_pay, v_s.refund_partial_bps);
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

    -- Nothing goes back to the card: no later step closes the row, so do it here.
    -- Otherwise the credit returns when the card refund is recorded.
    UPDATE lt_registration_payment p
       SET credit_refund_cents = v_credit,
           status      = CASE WHEN v_refund > 0 THEN p.status
                              WHEN v_full THEN 'refunded'
                              WHEN v_credit > 0 THEN 'partially_refunded'
                              ELSE p.status END::lt_payment_status_enum,
           refunded_at = CASE WHEN v_refund = 0 AND (v_full OR v_credit > 0) THEN now() ELSE p.refunded_at END,
           updated_at  = now()
     WHERE p.id = v_pay.id AND p.status = 'succeeded';

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', p_season_member_id, 'withdraw_refund', v_caller,
            jsonb_build_object('payment_id', v_pay.id, 'refundable_entry_cents', v_refund,
                               'credit_refund_cents', v_credit));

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
