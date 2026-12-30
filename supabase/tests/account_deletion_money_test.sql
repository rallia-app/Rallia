-- ============================================
-- Account deletion while event money is still moving
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion_money_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

CREATE TEMP TABLE who ON COMMIT DROP AS
SELECT row_number() OVER (ORDER BY id) AS n, id FROM (
  SELECT p.id FROM public.player p JOIN public.profile pr ON pr.id = p.id
   WHERE pr.account_status = 'active' AND NOT public.is_admin(p.id)
     AND public.account_deletion_blockers(p.id) ->> 'mode' = 'anonymize'
     AND NOT EXISTS (SELECT 1 FROM public.lt_registration_payment x WHERE p.id IN (x.payer_user_id, x.organizer_id))
   ORDER BY p.id LIMIT 5) s;
CREATE FUNCTION pg_temp.p(i int) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM who WHERE n = i $$;

CREATE FUNCTION pg_temp.event(p_org uuid, p_payer uuid, p_event text, p_entry text, p_payment text,
                              OUT tid uuid, OUT pay uuid) LANGUAGE plpgsql AS $$
DECLARE v_reg uuid;
BEGIN
  INSERT INTO tournaments (name, sport_id, max_participants, start_date, end_date, organizer_id, status, organizer_display_name)
  VALUES ('[TEST-MONEY]', (SELECT id FROM sport LIMIT 1), 8, now() - interval '6 days', now() - interval '4 days',
          p_org, p_event::tournament_status, 'Zoltan Testeur')
  RETURNING id INTO tid;
  INSERT INTO tournament_registrations (tournament_id, user_id, status)
  VALUES (tid, p_payer, p_entry::registration_status) RETURNING id INTO v_reg;
  INSERT INTO lt_registration_payment (tournament_registration_id, payer_user_id, organizer_id, entry_cents,
      service_fee_cents, fee_payer, amount_charged_cents, organizer_amount_cents, payout_timing, status, stripe_payment_intent_id)
  VALUES (v_reg, p_payer, p_org, 5000, 250, 'player_pays', 5250, 5000, 'hold_until_event_end',
          p_payment::lt_payment_status_enum, 'pi_f19_' || left(v_reg::text, 8))
  RETURNING id INTO pay;
END $$;

DO $$
DECLARE e record; v jsonb; v_row jsonb; v_due jsonb; v_err text;
BEGIN
  ASSERT (SELECT count(*) FROM who) = 5, 'need 5 players';

  -- Before the end of the event, closing alone is refused and changes nothing: the
  -- event is left first (account_deletion_events_test.sql).
  e := pg_temp.event(pg_temp.p(1), pg_temp.p(2), 'in_progress', 'registered', 'succeeded');
  FOR i IN 1..2 LOOP
    BEGIN
      PERFORM public.anonymize_account(pg_temp.p(i)); v_err := NULL;
    EXCEPTION WHEN raise_exception THEN v_err := SQLERRM; END;
    ASSERT v_err LIKE '%active event%', format('person %s must be refused, got %s', i, v_err);
    ASSERT (SELECT account_status = 'active' FROM profile WHERE id = pg_temp.p(i)), 'a refusal changes nothing';
  END LOOP;

  -- A payment under way (the seat is held while the card is charged): held back too.
  e := pg_temp.event(pg_temp.p(1), pg_temp.p(3), 'registration_open', 'payment_pending', 'pending');
  ASSERT public.account_deletion_blockers(pg_temp.p(3)) ->> 'mode' = 'blocked', 'payment under way';

  -- The event is over, the money is still held: both can go, the payment stays and still reaches the organizer.
  e := pg_temp.event(pg_temp.p(4), pg_temp.p(5), 'completed', 'registered', 'succeeded');
  UPDATE tournaments SET completed_at = now() - interval '3 days' WHERE id = e.tid;
  INSERT INTO player_stripe_account (player_id, stripe_account_id, onboarding_completed) VALUES (pg_temp.p(4), 'acct_f19_money', true);
  SELECT to_jsonb(x) - 'updated_at' INTO v_row FROM lt_registration_payment x WHERE id = e.pay;
  SELECT to_jsonb(x) INTO v_due FROM lt_release_candidates() x WHERE payment_id = e.pay;
  ASSERT v_due ->> 'organizer_stripe_account_id' = 'acct_f19_money', 'fixture: the payout is due';
  FOR i IN 4..5 LOOP
    v := public.anonymize_account(pg_temp.p(i));
    ASSERT v ->> 'mode' = 'anonymized', v::text;
  END LOOP;
  ASSERT (SELECT to_jsonb(x) - 'updated_at' = v_row FROM lt_registration_payment x WHERE id = e.pay), 'the payment is untouched';
  ASSERT (SELECT to_jsonb(x) = v_due FROM lt_release_candidates() x WHERE payment_id = e.pay), 'the organizer is still paid, on the same account';
END $$;

ROLLBACK;
