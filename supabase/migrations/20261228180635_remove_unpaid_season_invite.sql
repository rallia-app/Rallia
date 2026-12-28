-- An organizer can remove an invited player who has not paid. Same as 20260716220000 otherwise.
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

    -- Taking an invitation back: they never had a place.
    IF TG_OP = 'UPDATE' AND OLD.status = 'pending' AND NEW.status = 'disqualified' THEN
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
