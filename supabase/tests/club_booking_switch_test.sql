-- The club booking switch: closed for everyone, one row to open it again, and
-- what already exists can still be finished.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['club_owner','club_staff','player','other','leaving']) n;
\set club '''c1000000-0000-4000-8000-000000000001'''
\set court '''c3000000-0000-4000-8000-000000000001'''
\set court_b '''c3000000-0000-4000-8000-000000000002'''
\set program '''c5000000-0000-4000-8000-000000000001'''
INSERT INTO organization (id, owner_id, name, nature, slug, email)
VALUES (:club, pg_temp.person('club_owner'), 'Club A', 'private', 'club-a-test', 'a@example.test');
INSERT INTO organization_member (organization_id, user_id, role)
SELECT :club, id, replace(name, 'club_', '')::member_role FROM person WHERE name LIKE 'club\_%';
INSERT INTO facility (id, organization_id, name, slug, address, city)
VALUES ('c2000000-0000-4000-8000-000000000001', :club, 'Club A courts', 'club-a-courts-test', '1 rue Test', 'Montreal');
INSERT INTO court (id, facility_id, name, court_number, availability_status) VALUES
  (:court, 'c2000000-0000-4000-8000-000000000001', 'Court 1', 1, 'available'),
  (:court_b, 'c2000000-0000-4000-8000-000000000001', 'Court 2', 2, 'available');
INSERT INTO court_slot (facility_id, day_of_week, start_time, end_time, slot_duration_minutes, price_cents)
SELECT 'c2000000-0000-4000-8000-000000000001', d, '08:00', '20:00', 60, 4000 FROM unnest(enum_range(NULL::day_of_week)) d;
INSERT INTO program (id, organization_id, facility_id, status, name, start_date, price_cents)
VALUES (:program, :club, 'c2000000-0000-4000-8000-000000000001', 'published', 'Clinic', current_date + 20, 10000);

SELECT pg_temp.refused('the switch starts open', 'server', 'SELECT 1',
  '(SELECT enabled FROM feature_switch WHERE key = ''club_booking'')');

-- What existed before the switch was turned off
UPDATE feature_switch SET enabled = true WHERE key = 'club_booking';
INSERT INTO booking (id, organization_id, court_id, player_id, booking_date, start_time, end_time, status, price_cents, stripe_payment_intent_id)
SELECT format('c4000000-0000-4000-8000-00000000000%s', n)::uuid, :club, :court,
       pg_temp.person(CASE n WHEN 5 THEN 'leaving' ELSE 'player' END),
       current_date + 5, make_time(8 + n, 0, 0), make_time(9 + n, 0, 0), st::booking_status, 4000, 'pi_test_' || n
  FROM (VALUES (1, 'pending'), (2, 'confirmed'), (3, 'cancelled'), (4, 'awaiting_approval'), (5, 'confirmed')) v(n, st);
INSERT INTO program_registration (id, program_id, player_id, registered_by, status, total_amount_cents)
VALUES ('c6000000-0000-4000-8000-000000000001', :program, pg_temp.person('player'), pg_temp.person('player'), 'pending', 10000),
       ('c6000000-0000-4000-8000-000000000002', :program, pg_temp.person('leaving'), pg_temp.person('leaving'), 'cancelled', 10000);
INSERT INTO registration_payment (id, registration_id, amount_cents, due_date)
VALUES ('c7000000-0000-4000-8000-000000000001', 'c6000000-0000-4000-8000-000000000001', 10000, current_date);
UPDATE feature_switch SET enabled = false WHERE key = 'club_booking';

-- The switch itself -----------------------------------------------------------
SELECT pg_temp.refused(r || ' opens the switch', r, 'UPDATE feature_switch SET enabled = true', '(SELECT enabled FROM feature_switch WHERE key = ''club_booking'')')
FROM unnest(ARRAY['guest','player','club_owner','server']) r;
SELECT pg_temp.refused(r || ' reads the switch', r, 'CREATE TEMP TABLE seen AS SELECT * FROM feature_switch', 'to_regclass(''pg_temp.seen'') IS NOT NULL')
FROM unnest(ARRAY['guest','player']) r;
SELECT pg_temp.works('the server reads the switch', 'server',
  'DO $x$ BEGIN IF NOT EXISTS (SELECT 1 FROM feature_switch) THEN RAISE EXCEPTION ''hidden''; END IF; END $x$', 'true');

-- New bookings ----------------------------------------------------------------
CREATE FUNCTION pg_temp.book(p_status text, p_type text DEFAULT 'player') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO booking (organization_id, court_id, player_id, booking_date, start_time, end_time, status, price_cents, booking_type)
    VALUES (''c1000000-0000-4000-8000-000000000001'', ''c3000000-0000-4000-8000-000000000001'', %L, current_date + 9, ''10:00'', ''11:00'', %L, 0, %L)',
    CASE WHEN p_type = 'player' THEN pg_temp.person('player') END, p_status, p_type) $$;
\set booked '''EXISTS (SELECT 1 FROM booking WHERE booking_date = current_date + 9)'''
\set open '''UPDATE feature_switch SET enabled = true WHERE key = ''''club_booking'''''''
SELECT pg_temp.refused(r || ' books a court', r, pg_temp.book(st), :booked)
FROM unnest(ARRAY['guest','player','club_staff','club_owner','server']) r, unnest(ARRAY['pending','confirmed']) st;
SELECT pg_temp.refused('club staff hold a court for a program', 'club_staff', pg_temp.book('confirmed', 'program_session'), :booked);
SELECT pg_temp.refused('the server books when the switch row is missing', 'server', pg_temp.book('confirmed'), :booked, 'DELETE FROM feature_switch');
SELECT pg_temp.works(r || ' books a court once the switch is on', r, pg_temp.book('confirmed'), :booked, :open)
FROM unnest(ARRAY['club_staff','server']) r;
SELECT pg_temp.refused('a player still cannot write a booking directly once the switch is on', 'player', pg_temp.book('confirmed'), :booked, :open);

-- An existing booking does not become another one -----------------------------
CREATE FUNCTION pg_temp.change(p_n int, p_set text) RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE booking SET %s WHERE id = ''c4000000-0000-4000-8000-00000000000%s''', p_set, p_n) $$;
CREATE FUNCTION pg_temp.is_now(p_n int, p_cond text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM booking WHERE id = ''c4000000-0000-4000-8000-00000000000%s'' AND %s)', p_n, p_cond) $$;
SELECT pg_temp.refused(format('%s reopens a cancelled booking (%s)', r, st), r, pg_temp.change(3, format('status = %L', st)), pg_temp.is_now(3, 'status <> ''cancelled'''))
FROM unnest(ARRAY['club_staff','server']) r, unnest(ARRAY['pending','confirmed','completed']) st;
SELECT pg_temp.refused(format('club staff change %s', c), 'club_staff', pg_temp.change(2, c), pg_temp.is_now(2, c))
FROM unnest(ARRAY['booking_date = current_date + 6', 'start_time = ''10:15''', 'end_time = ''10:30''', 'price_cents = 1', 'stripe_payment_intent_id = ''pi_other''',
  'court_id = ''c3000000-0000-4000-8000-000000000002''']) c;
SELECT pg_temp.refused('club staff hand a booking to someone else', 'club_staff', pg_temp.change(2, format('player_id = %L', pg_temp.person('other'))),
  pg_temp.is_now(2, format('player_id = %L', pg_temp.person('other'))));

-- An existing booking can be finished -----------------------------------------
SELECT pg_temp.works('a payment already started confirms its booking', 'server',
  pg_temp.change(1, 'status = ''confirmed'', stripe_charge_id = ''ch_1'''), pg_temp.is_now(1, 'status = ''confirmed'' AND stripe_charge_id = ''ch_1'''));
SELECT pg_temp.works('a failed payment cancels its booking', 'server',
  pg_temp.change(1, 'status = ''cancelled'', cancelled_at = now()'), pg_temp.is_now(1, 'status = ''cancelled'''));
SELECT pg_temp.works('a club approves a waiting booking', 'club_staff', pg_temp.change(4, 'status = ''confirmed'', approved_at = now()'), pg_temp.is_now(4, 'status = ''confirmed'''));
SELECT pg_temp.works('a booking ends as ' || st, 'club_staff', pg_temp.change(2, format('status = %L', st)), pg_temp.is_now(2, format('status = %L', st)))
FROM unnest(ARRAY['completed','no_show','cancelled']) st;
SELECT pg_temp.works('a booking is cancelled and refunded', 'server',
  pg_temp.change(2, 'status = ''cancelled'', refund_status = ''refunded'', refund_amount_cents = 4000'), pg_temp.is_now(2, 'refund_status = ''refunded'''));
SELECT pg_temp.works('a refund is recorded on a cancelled booking', 'server',
  pg_temp.change(3, 'refund_status = ''refunded'', refund_amount_cents = 4000'), pg_temp.is_now(3, 'refund_status = ''refunded'''));
SELECT pg_temp.works('a player sees their booking', 'player',
  'DO $x$ BEGIN IF NOT EXISTS (SELECT 1 FROM booking WHERE id = ''c4000000-0000-4000-8000-000000000001'') THEN RAISE EXCEPTION ''hidden''; END IF; END $x$', 'true');
SELECT pg_temp.works('a player with a booking can be deleted', 'server',
  format('DELETE FROM player WHERE id = %L', pg_temp.person('leaving')), format('NOT EXISTS (SELECT 1 FROM player WHERE id = %L)', pg_temp.person('leaving')));
SELECT pg_temp.works('a court with bookings can be deleted', 'server',
  'DELETE FROM court WHERE id = ''c3000000-0000-4000-8000-000000000001''', pg_temp.is_now(2, 'court_id IS NULL'));

-- Programs --------------------------------------------------------------------
\set signed_up '''EXISTS (SELECT 1 FROM program_registration r JOIN person p ON p.id = r.player_id WHERE p.name = ''''other'''')'''
CREATE FUNCTION pg_temp.sign_up(p_status text, p_by text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO program_registration (program_id, player_id, registered_by, status, total_amount_cents)
    VALUES (''c5000000-0000-4000-8000-000000000001'', %L, %L, %L, 10000)', pg_temp.person('other'), pg_temp.person(p_by), p_status) $$;
SELECT pg_temp.refused(r || ' signs up for a program', r, pg_temp.sign_up('confirmed', CASE r WHEN 'club_staff' THEN r ELSE 'other' END), :signed_up)
FROM unnest(ARRAY['other','club_staff','server']) r;
SELECT pg_temp.works('the server signs a player up once the switch is on', 'server', pg_temp.sign_up('pending', 'other'), :signed_up, :open);
SELECT pg_temp.refused('the server reopens a cancelled sign-up', 'server',
  'UPDATE program_registration SET status = ''confirmed'' WHERE id = ''c6000000-0000-4000-8000-000000000002''',
  'EXISTS (SELECT 1 FROM program_registration WHERE id = ''c6000000-0000-4000-8000-000000000002'' AND status = ''confirmed'')');
SELECT pg_temp.refused(r || ' adds a program payment', r,
  'INSERT INTO registration_payment (registration_id, amount_cents, due_date) VALUES (''c6000000-0000-4000-8000-000000000001'', 9999, current_date)',
  'EXISTS (SELECT 1 FROM registration_payment WHERE amount_cents = 9999)') FROM unnest(ARRAY['club_staff','server']) r;
SELECT pg_temp.refused('club staff raise a planned payment', 'club_staff',
  'UPDATE registration_payment SET amount_cents = 9999 WHERE id = ''c7000000-0000-4000-8000-000000000001''',
  'EXISTS (SELECT 1 FROM registration_payment WHERE amount_cents = 9999)');
SELECT pg_temp.works('an existing sign-up ends as ' || st, 'server',
  format('UPDATE program_registration SET status = %L WHERE id = ''c6000000-0000-4000-8000-000000000001''', st),
  format('EXISTS (SELECT 1 FROM program_registration WHERE id = ''c6000000-0000-4000-8000-000000000001'' AND status = %L)', st))
FROM unnest(ARRAY['confirmed','cancelled','refunded']) st;
SELECT pg_temp.works('an existing payment is recorded as ' || st, 'server',
  format('UPDATE registration_payment SET status = %L WHERE id = ''c7000000-0000-4000-8000-000000000001''', st),
  format('EXISTS (SELECT 1 FROM registration_payment WHERE status = %L)', st)) FROM unnest(ARRAY['succeeded','refunded']) st;

-- Court pages do not change ---------------------------------------------------
SELECT pg_temp.works(r || ' still sees courts and open hours', r, 'DO $x$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM court WHERE id = ''c3000000-0000-4000-8000-000000000001'')
     OR (SELECT count(*) FROM get_available_slots(''c3000000-0000-4000-8000-000000000001'', current_date + 9)) <> 12 THEN RAISE EXCEPTION ''changed''; END IF; END $x$', 'true')
FROM unnest(ARRAY['guest','player']) r;

SELECT pg_temp.finish();
ROLLBACK;
