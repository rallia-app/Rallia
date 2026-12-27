-- Club court bookings and program sign-ups are closed until a club asks for them.
-- Turn back on: UPDATE public.feature_switch SET enabled = true, updated_at = now() WHERE key = 'club_booking';

CREATE TABLE public.feature_switch (
  key text PRIMARY KEY,
  enabled boolean NOT NULL DEFAULT false,
  description text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.feature_switch IS 'On/off switches read by the server. Changed in the SQL editor only.';
ALTER TABLE public.feature_switch ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.feature_switch FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.feature_switch TO service_role;

INSERT INTO public.feature_switch (key, enabled, description)
VALUES ('club_booking', false, 'New club court bookings, program sign-ups and their payments. Existing ones can always be finished.');

-- A missing row counts as closed.
CREATE FUNCTION private.club_booking_open()
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$ SELECT COALESCE((SELECT enabled FROM public.feature_switch WHERE key = 'club_booking'), false) $$;
REVOKE ALL ON FUNCTION private.club_booking_open() FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Bookings: no new one while closed, from any client or server
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.guard_club_booking()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF private.club_booking_open() THEN
    RETURN NEW;
  END IF;

  -- An existing booking can be paid, confirmed, played, cancelled and refunded,
  -- but not reopened or turned into another one. Links emptied by a deletion pass.
  IF TG_OP = 'UPDATE'
     AND (OLD.status IS DISTINCT FROM 'cancelled' OR NEW.status = 'cancelled')
     AND (NEW.court_id IS NULL OR NEW.court_id IS NOT DISTINCT FROM OLD.court_id)
     AND (NEW.organization_id IS NULL OR NEW.organization_id IS NOT DISTINCT FROM OLD.organization_id)
     AND (NEW.player_id IS NULL OR NEW.player_id IS NOT DISTINCT FROM OLD.player_id)
     AND (NEW.booking_date, NEW.start_time, NEW.end_time) IS NOT DISTINCT FROM (OLD.booking_date, OLD.start_time, OLD.end_time)
     AND (NEW.price_cents, NEW.currency, NEW.stripe_payment_intent_id)
         IS NOT DISTINCT FROM (OLD.price_cents, OLD.currency, OLD.stripe_payment_intent_id) THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION USING ERRCODE = 'P0001', HINT = 'CLUB_BOOKING_CLOSED',
    MESSAGE = 'Court booking in Rallia is closed for now. You can still book directly with the club.';
END;
$$;
REVOKE ALL ON FUNCTION private.guard_club_booking() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_club_booking BEFORE INSERT OR UPDATE ON public.booking
  FOR EACH ROW EXECUTE FUNCTION private.guard_club_booking();

-- ---------------------------------------------------------------------------
-- Program sign-ups and their payment plans: same rule
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.guard_program_sign_up()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF private.club_booking_open() THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION USING ERRCODE = 'P0001', HINT = 'CLUB_BOOKING_CLOSED',
    MESSAGE = 'Program sign-up in Rallia is closed for now. You can still sign up directly with the club.';
END;
$$;
REVOKE ALL ON FUNCTION private.guard_program_sign_up() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_new_program_sign_up BEFORE INSERT ON public.program_registration
  FOR EACH ROW EXECUTE FUNCTION private.guard_program_sign_up();
CREATE TRIGGER guard_reopened_program_sign_up BEFORE UPDATE ON public.program_registration
  FOR EACH ROW WHEN ((OLD.status IN ('cancelled', 'refunded') AND NEW.status IN ('pending', 'confirmed'))
                     OR NEW.program_id <> OLD.program_id OR NEW.player_id <> OLD.player_id)
  EXECUTE FUNCTION private.guard_program_sign_up();
CREATE TRIGGER guard_new_program_payment BEFORE INSERT ON public.registration_payment
  FOR EACH ROW EXECUTE FUNCTION private.guard_program_sign_up();
CREATE TRIGGER guard_reopened_program_payment BEFORE UPDATE ON public.registration_payment
  FOR EACH ROW WHEN ((OLD.status IN ('succeeded', 'refunded', 'cancelled') AND NEW.status IN ('pending', 'failed'))
                     OR NEW.registration_id <> OLD.registration_id
                     OR NEW.amount_cents <> OLD.amount_cents)
  EXECUTE FUNCTION private.guard_program_sign_up();
