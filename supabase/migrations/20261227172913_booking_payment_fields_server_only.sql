-- The payment and refund of a club booking are written by the server only.
-- Club staff still add, confirm and cancel bookings directly.
CREATE FUNCTION public.guard_booking_payment()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
DECLARE
  v_old public.booking := CASE WHEN TG_OP = 'UPDATE' THEN OLD END;
BEGIN
  IF private.is_client_write()
     AND (NEW.stripe_payment_intent_id, NEW.stripe_charge_id, NEW.refund_amount_cents, NEW.refund_status)
         IS DISTINCT FROM
         (v_old.stripe_payment_intent_id, v_old.stripe_charge_id, v_old.refund_amount_cents, v_old.refund_status) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_booking_payment() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_booking_payment BEFORE INSERT OR UPDATE ON public.booking
  FOR EACH ROW EXECUTE FUNCTION public.guard_booking_payment();
