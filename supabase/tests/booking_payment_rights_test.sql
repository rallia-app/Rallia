-- The payment and refund of a club booking are written by the server only.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

-- Bookings can be closed by a switch; open it when this database has one.
DO $$ BEGIN
  IF to_regclass('public.feature_switch') IS NOT NULL THEN
    EXECUTE 'UPDATE feature_switch SET enabled = true WHERE key = ''club_booking''';
  END IF;
END $$;

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['club_owner','club_admin','club_staff','player']) n;
INSERT INTO organization (id, owner_id, name, nature, slug, email)
VALUES ('c1000000-0000-4000-8000-000000000001', pg_temp.person('club_owner'), 'Club A', 'private', 'club-a-test', 'a@example.test');
INSERT INTO organization_member (organization_id, user_id, role)
SELECT 'c1000000-0000-4000-8000-000000000001', id, replace(name, 'club_', '')::member_role FROM person WHERE name LIKE 'club\_%';
INSERT INTO facility (id, organization_id, name, slug, address, city)
VALUES ('c2000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Club A courts', 'club-a-courts-test', '1 rue Test', 'Montreal');
INSERT INTO court (id, facility_id, name, court_number)
VALUES ('c3000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'Court 1', 1);
INSERT INTO booking (id, organization_id, court_id, player_id, booking_date, start_time, end_time, status, price_cents)
VALUES ('c4000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000001',
        pg_temp.person('player'), current_date + 5, '10:00', '11:00', 'pending', 4000);

CREATE FUNCTION pg_temp.new_booking(p_column text DEFAULT NULL, p_value text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO booking (organization_id, court_id, booking_date, start_time, end_time, status%s)
    VALUES (''c1000000-0000-4000-8000-000000000001'', ''c3000000-0000-4000-8000-000000000001'', current_date + 6, ''10:00'', ''11:00'', ''confirmed''%s)',
    COALESCE(', ' || p_column, ''), COALESCE(', ' || p_value, '')) $$;

SELECT pg_temp.refused(format('%s adds a booking with %s', p, c), p, pg_temp.new_booking(c, v), 'EXISTS (SELECT 1 FROM booking WHERE booking_date = current_date + 6)')
  FROM unnest(ARRAY['club_owner','club_admin','club_staff','player','guest']) p,
       (VALUES ('stripe_payment_intent_id', '''pi_x'''), ('stripe_charge_id', '''ch_x'''), ('refund_amount_cents', '1'), ('refund_status', '''none''')) x(c, v);
SELECT pg_temp.refused(format('%s changes %s', p, c), p, format('UPDATE booking SET %I = %s', c, v), format('EXISTS (SELECT 1 FROM booking WHERE %I IS NOT NULL)', c))
  FROM unnest(ARRAY['club_owner','club_admin','club_staff','player','guest']) p,
       (VALUES ('stripe_payment_intent_id', '''pi_x'''), ('stripe_charge_id', '''ch_x'''), ('refund_amount_cents', '1'), ('refund_status', '''none''')) x(c, v);

SELECT pg_temp.works(p || ' adds a booking', p, pg_temp.new_booking(), 'EXISTS (SELECT 1 FROM booking WHERE booking_date = current_date + 6)')
  FROM unnest(ARRAY['club_owner','club_admin','club_staff']) p;
SELECT pg_temp.works(p || ' cancels a paid booking', p, 'UPDATE booking SET status = ''cancelled'', cancellation_reason = ''rain''',
  '(SELECT status = ''cancelled'' FROM booking)', 'UPDATE booking SET stripe_payment_intent_id = ''pi_x''')
  FROM unnest(ARRAY['club_owner','club_admin','club_staff']) p;
SELECT pg_temp.works('the server records a payment and its refund', 'server',
  'UPDATE booking SET stripe_payment_intent_id = ''pi_x'', stripe_charge_id = ''ch_x'', refund_amount_cents = 4000, refund_status = ''refunded''',
  '(SELECT refund_status = ''refunded'' FROM booking)');
SELECT pg_temp.works('the server adds a paid booking', 'server', pg_temp.new_booking('stripe_payment_intent_id', '''pi_y'''),
  'EXISTS (SELECT 1 FROM booking WHERE stripe_payment_intent_id = ''pi_y'')');

SELECT pg_temp.finish();
ROLLBACK;
