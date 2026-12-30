-- What each club role, someone who left, a player and a guest may read and do
-- by a direct request, and that the normal paths of the club screens still work.
\set QUIET on
BEGIN;
UPDATE feature_switch SET enabled = true WHERE key = 'club_booking';
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY[
  'owner','clubadmin','manager','staff','member','left_admin','left_owner','player','stranger','booker','super','support','analyst']) n;
INSERT INTO admin (id, role) VALUES (pg_temp.person('super'), 'super_admin'), (pg_temp.person('support'), 'support'), (pg_temp.person('analyst'), 'analyst');

INSERT INTO organization (id, owner_id, name, nature, slug, email) VALUES
 ('c1000000-0000-4000-8000-000000000001', pg_temp.person('owner'), 'Club A', 'private', 'club-a-test', 'club@example.test');
INSERT INTO organization (id, owner_id, name, nature, slug, email, is_active) VALUES
 ('c1000000-0000-4000-8000-000000000002', pg_temp.person('stranger'), 'Closed club', 'private', 'club-closed-test', 'closed@example.test', false),
 ('c1000000-0000-4000-8000-000000000003', pg_temp.person('owner'), 'Club without courts', 'private', 'club-empty-test', 'empty@example.test', true);
INSERT INTO organization_member (organization_id, user_id, role) VALUES
 ('c1000000-0000-4000-8000-000000000003', pg_temp.person('owner'), 'owner'), ('c1000000-0000-4000-8000-000000000003', pg_temp.person('clubadmin'), 'admin');
INSERT INTO organization_member (id, organization_id, user_id, role, left_at)
SELECT gen_random_uuid(), 'c1000000-0000-4000-8000-000000000001', pg_temp.person(n), r::member_role, l
FROM (VALUES ('owner','owner',NULL::timestamptz), ('clubadmin','admin',NULL), ('manager','manager',NULL), ('staff','staff',NULL),
             ('member','member',NULL), ('left_admin','admin',now() - interval '1 day'), ('left_owner','owner',now() - interval '1 day')) v(n, r, l);
INSERT INTO facility (id, organization_id, name, slug, address, city)
VALUES ('c2000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Club A courts', 'club-a-courts-test', '1 rue Test', 'Montreal');
INSERT INTO court (id, facility_id, name, court_number) VALUES ('c3000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'Court 1', 1);
INSERT INTO facility_contact (id, facility_id, contact_type, email) VALUES ('c5000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'general', 'desk@example.test');
INSERT INTO pricing_rule (id, organization_id, name, days_of_week, start_time, end_time, price_cents)
VALUES ('e1000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Day', '{1}', '08:00', '12:00', 1000);
INSERT INTO availability_block (id, facility_id, block_date) VALUES ('e2000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', '2030-01-01');
INSERT INTO court_one_time_availability (id, facility_id, availability_date, start_time, end_time)
VALUES ('e3000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', '2030-01-01', '08:00', '09:00');
INSERT INTO organization_settings (id, organization_id, slot_duration_minutes) VALUES ('e4000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 60)
ON CONFLICT (organization_id) DO UPDATE SET slot_duration_minutes = 60;
INSERT INTO cancellation_policy (organization_id, free_cancellation_hours) VALUES ('c1000000-0000-4000-8000-000000000001', 24)
ON CONFLICT (organization_id) DO UPDATE SET free_cancellation_hours = 24;
INSERT INTO organization_player_block (id, organization_id, player_id, reason) VALUES ('e5000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', pg_temp.person('stranger'), 'r');
INSERT INTO instructor_profile (id, organization_id, display_name, email, phone, hourly_rate_cents)
VALUES ('e6000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Coach', 'coach@example.test', '5550000', 9900);
INSERT INTO instructor_profile (id, organization_id, organization_member_id, display_name, email)
SELECT 'e6000000-0000-4000-8000-000000000002', organization_id, id, 'Staff coach', 'staffcoach@example.test' FROM organization_member WHERE user_id = pg_temp.person('staff');
INSERT INTO program (id, organization_id, facility_id, name, start_date, price_cents, status)
VALUES ('e7000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'Clinic', '2030-01-01', 5000, 'draft'),
       ('e7000000-0000-4000-8000-000000000002', 'c1000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'Open clinic', '2030-01-01', 5000, 'published');
INSERT INTO program_session (id, program_id, date, start_time, end_time) VALUES ('e8000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000001', '2030-01-01', '08:00', '09:00');
INSERT INTO program_registration (id, program_id, player_id, registered_by, total_amount_cents)
VALUES ('e9000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000002', pg_temp.person('player'), pg_temp.person('player'), 5000);
INSERT INTO registration_payment (id, registration_id, amount_cents, due_date) VALUES ('ea000000-0000-4000-8000-000000000001', 'e9000000-0000-4000-8000-000000000001', 5000, '2030-01-01');
INSERT INTO booking (id, organization_id, court_id, player_id, booking_date, start_time, end_time, status)
VALUES ('eb000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000001', pg_temp.person('booker'), '2030-01-01', '08:00', '09:00', 'confirmed');
INSERT INTO file (id, uploaded_by, storage_key, url, original_name, file_type, mime_type, file_size)
VALUES ('ec000000-0000-4000-8000-000000000001', pg_temp.person('owner'), 'facility-files/c2000000-0000-4000-8000-000000000001/a.pdf', 'u', 'contract.pdf', 'document', 'application/pdf', 1),
       ('ec000000-0000-4000-8000-000000000002', pg_temp.person('owner'), 'facility-images/c2000000-0000-4000-8000-000000000001/b.png', 'u', 'b.png', 'image', 'image/png', 1);
INSERT INTO facility_file (id, facility_id, file_id) VALUES ('ed000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'ec000000-0000-4000-8000-000000000001');
INSERT INTO storage.objects (bucket_id, name) VALUES
 ('facility-files', 'c2000000-0000-4000-8000-000000000001/a.pdf'), ('facility-images', 'c2000000-0000-4000-8000-000000000001/a.png');

CREATE FUNCTION pg_temp.reads(p_query text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT set_config(''t.got'', (SELECT count(q::text) FROM (%s) q)::text, true)', p_query) $$;
\set saw 'COALESCE(NULLIF(current_setting(''t.got'', true), ''''), ''0'')::int > 0'

CREATE TEMP TABLE rights_case (name text, roles text[], sql text, state text);
INSERT INTO rights_case VALUES
 -- Prices, closed times, one-time openings, settings, refunds, blocked players
 ('sees the prices', '{owner,clubadmin,manager,staff,member}', pg_temp.reads('SELECT id FROM pricing_rule'), :'saw'),
 ('changes a price', '{owner,clubadmin}', 'UPDATE pricing_rule SET price_cents = 1', '(SELECT price_cents = 1 FROM pricing_rule WHERE id = ''e1000000-0000-4000-8000-000000000001'')'),
 ('adds a price', '{owner,clubadmin}', 'INSERT INTO pricing_rule (organization_id, name, days_of_week, start_time, end_time, price_cents) VALUES (''c1000000-0000-4000-8000-000000000001'', ''N'', ''{2}'', ''08:00'', ''09:00'', 1)',
   'EXISTS (SELECT 1 FROM pricing_rule WHERE name = ''N'')'),
 ('deletes a price', '{owner,clubadmin}', 'DELETE FROM pricing_rule', 'NOT EXISTS (SELECT 1 FROM pricing_rule WHERE id = ''e1000000-0000-4000-8000-000000000001'')'),
 ('sees the closed times', '{owner,clubadmin,manager,staff,member}', pg_temp.reads('SELECT id FROM availability_block'), :'saw'),
 ('adds a closed time', '{owner,clubadmin}', 'INSERT INTO availability_block (facility_id, block_date) VALUES (''c2000000-0000-4000-8000-000000000001'', ''2031-01-01'')',
   'EXISTS (SELECT 1 FROM availability_block WHERE block_date = ''2031-01-01'')'),
 ('removes a closed time', '{owner,clubadmin}', 'DELETE FROM availability_block', 'NOT EXISTS (SELECT 1 FROM availability_block WHERE id = ''e2000000-0000-4000-8000-000000000001'')'),
 ('changes a one-time opening', '{owner,clubadmin}', 'UPDATE court_one_time_availability SET price_cents = 1',
   '(SELECT price_cents = 1 FROM court_one_time_availability WHERE id = ''e3000000-0000-4000-8000-000000000001'')'),
 ('adds a one-time opening', '{owner,clubadmin}', 'INSERT INTO court_one_time_availability (facility_id, availability_date, start_time, end_time) VALUES (''c2000000-0000-4000-8000-000000000001'', ''2031-01-01'', ''08:00'', ''09:00'')',
   'EXISTS (SELECT 1 FROM court_one_time_availability WHERE availability_date = ''2031-01-01'')'),
 ('sees the settings', '{owner,clubadmin,manager,staff,member}', pg_temp.reads('SELECT id FROM organization_settings'), :'saw'),
 ('changes the settings', '{owner,clubadmin}', 'UPDATE organization_settings SET slot_duration_minutes = 30',
   '(SELECT slot_duration_minutes = 30 FROM organization_settings WHERE organization_id = ''c1000000-0000-4000-8000-000000000001'')'),
 ('changes the refund rules', '{owner,clubadmin}', 'UPDATE cancellation_policy SET free_cancellation_hours = 99',
   '(SELECT free_cancellation_hours = 99 FROM cancellation_policy WHERE organization_id = ''c1000000-0000-4000-8000-000000000001'')'),
 ('sees the blocked players', '{owner,clubadmin,staff}', pg_temp.reads('SELECT id FROM organization_player_block'), :'saw'),
 ('blocks a player', '{owner,clubadmin}', format('INSERT INTO organization_player_block (organization_id, player_id) VALUES (''c1000000-0000-4000-8000-000000000001'', %L)', pg_temp.person('booker')),
   format('EXISTS (SELECT 1 FROM organization_player_block WHERE player_id = %L)', pg_temp.person('booker'))),
 -- Courts
 ('adds a facility', '{owner,clubadmin,super}', 'INSERT INTO facility (organization_id, name, slug) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test'')',
   'EXISTS (SELECT 1 FROM facility WHERE slug = ''new-place-test'')'),
 ('changes a facility', '{owner,clubadmin,super}', 'UPDATE facility SET description = ''X'' WHERE id = ''c2000000-0000-4000-8000-000000000001''',
   '(SELECT description = ''X'' FROM facility WHERE id = ''c2000000-0000-4000-8000-000000000001'')'),
 ('adds a court', '{owner,clubadmin,super}', 'INSERT INTO court (facility_id, name) VALUES (''c2000000-0000-4000-8000-000000000001'', ''New'')', 'EXISTS (SELECT 1 FROM court WHERE name = ''New'' AND facility_id = ''c2000000-0000-4000-8000-000000000001'')'),
 ('changes a court', '{owner,clubadmin,super}', 'UPDATE court SET name = ''X'' WHERE id = ''c3000000-0000-4000-8000-000000000001''', '(SELECT name = ''X'' FROM court WHERE id = ''c3000000-0000-4000-8000-000000000001'')'),
 ('changes a court contact', '{owner,clubadmin,super}', 'UPDATE facility_contact SET email = ''x@example.test'' WHERE id = ''c5000000-0000-4000-8000-000000000001''',
   '(SELECT email = ''x@example.test'' FROM facility_contact WHERE id = ''c5000000-0000-4000-8000-000000000001'')'),
 ('adds a court photo', '{owner,clubadmin,super}', 'INSERT INTO facility_image (facility_id, storage_key, url) VALUES (''c2000000-0000-4000-8000-000000000001'', ''k'', ''u'')',
   'EXISTS (SELECT 1 FROM facility_image WHERE facility_id = ''c2000000-0000-4000-8000-000000000001'')'),
 ('sets the sport of a court', '{owner,clubadmin,super}', 'INSERT INTO court_sport (court_id, sport_id) SELECT ''c3000000-0000-4000-8000-000000000001'', id FROM sport LIMIT 1',
   'EXISTS (SELECT 1 FROM court_sport WHERE court_id = ''c3000000-0000-4000-8000-000000000001'')'),
 ('sets the sport of a facility', '{owner,clubadmin,super}', 'INSERT INTO facility_sport (facility_id, sport_id) SELECT ''c2000000-0000-4000-8000-000000000001'', id FROM sport LIMIT 1',
   'EXISTS (SELECT 1 FROM facility_sport WHERE facility_id = ''c2000000-0000-4000-8000-000000000001'')'),
 -- Documents
 ('sees the document list', '{owner,clubadmin,manager,staff,member,super,support}', pg_temp.reads('SELECT id FROM facility_file'), :'saw'),
 ('sees the name of a document', '{owner,clubadmin,manager,staff,member,super,support}', pg_temp.reads('SELECT id FROM file WHERE original_name = ''contract.pdf'''), :'saw'),
 ('sees another shared file', '{owner,clubadmin,manager,staff,member,left_admin,left_owner,super,support,analyst,player}', pg_temp.reads('SELECT id FROM file WHERE original_name = ''b.png'''), :'saw'),
 ('adds a document', '{owner,clubadmin,super}', 'INSERT INTO facility_file (facility_id, file_id) VALUES (''c2000000-0000-4000-8000-000000000001'', ''ec000000-0000-4000-8000-000000000002'')',
   'EXISTS (SELECT 1 FROM facility_file WHERE file_id = ''ec000000-0000-4000-8000-000000000002'')'),
 ('removes a document', '{owner,clubadmin,super}', 'DELETE FROM facility_file', 'NOT EXISTS (SELECT 1 FROM facility_file WHERE id = ''ed000000-0000-4000-8000-000000000001'')'),
 ('opens a document file', '{owner,clubadmin,manager,staff,member,super,support}', pg_temp.reads('SELECT id FROM storage.objects WHERE bucket_id = ''facility-files'''), :'saw'),
 ('uploads a document file', '{owner,clubadmin,super}', 'INSERT INTO storage.objects (bucket_id, name) VALUES (''facility-files'', ''c2000000-0000-4000-8000-000000000001/new.pdf'')',
   'EXISTS (SELECT 1 FROM storage.objects WHERE name = ''c2000000-0000-4000-8000-000000000001/new.pdf'')'),
 ('deletes a document file', '{owner,clubadmin,super}', 'SELECT set_config(''storage.allow_delete_query'', ''true'', true); DELETE FROM storage.objects WHERE bucket_id = ''facility-files''',
   'NOT EXISTS (SELECT 1 FROM storage.objects WHERE name = ''c2000000-0000-4000-8000-000000000001/a.pdf'')'),
 ('uploads a photo file', '{owner,clubadmin,super}', 'INSERT INTO storage.objects (bucket_id, name) VALUES (''facility-images'', ''c2000000-0000-4000-8000-000000000001/new.png'')',
   'EXISTS (SELECT 1 FROM storage.objects WHERE name = ''c2000000-0000-4000-8000-000000000001/new.png'')'),
 -- Instructors
 ('sees the instructors', '{owner,clubadmin,manager,staff,member}', pg_temp.reads('SELECT id, display_name FROM instructor_profile WHERE id = ''e6000000-0000-4000-8000-000000000001'''), :'saw'),
 ('reads an instructor''s phone or pay in the table', '{}', pg_temp.reads('SELECT email, phone, hourly_rate_cents FROM instructor_profile WHERE id = ''e6000000-0000-4000-8000-000000000001'''), :'saw'),
 ('changes an instructor', '{owner,clubadmin}', 'UPDATE instructor_profile SET hourly_rate_cents = 1 WHERE id = ''e6000000-0000-4000-8000-000000000001''',
   '(SELECT hourly_rate_cents = 1 FROM instructor_profile WHERE id = ''e6000000-0000-4000-8000-000000000001'')'),
 ('adds an instructor', '{owner,clubadmin}', 'INSERT INTO instructor_profile (organization_id, display_name, email) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New coach'', ''n@example.test'')',
   'EXISTS (SELECT 1 FROM instructor_profile WHERE display_name = ''New coach'')'),
 -- Programs
 ('sees a draft program', '{owner,clubadmin,manager,staff,member}', pg_temp.reads('SELECT id FROM program WHERE status = ''draft'''), :'saw'),
 ('changes a program', '{owner,clubadmin,staff}', 'UPDATE program SET name = ''X''', '(SELECT bool_and(name = ''X'') FROM program WHERE organization_id = ''c1000000-0000-4000-8000-000000000001'')'),
 ('changes a program session', '{owner,clubadmin,staff}', 'UPDATE program_session SET notes = ''X''', '(SELECT notes = ''X'' FROM program_session WHERE id = ''e8000000-0000-4000-8000-000000000001'')'),
 ('sees the sign-ups', '{owner,clubadmin,staff,player}', pg_temp.reads('SELECT id FROM program_registration'), :'saw'),
 ('writes a sign-up for anyone', '{}', format('INSERT INTO program_registration (program_id, player_id, registered_by, status, total_amount_cents, paid_amount_cents) VALUES (''e7000000-0000-4000-8000-000000000002'', %L, auth.uid(), ''confirmed'', 5000, 5000)', pg_temp.person('stranger')),
   format('EXISTS (SELECT 1 FROM program_registration WHERE player_id = %L)', pg_temp.person('stranger'))),
 ('marks a sign-up as paid', '{}', 'UPDATE program_registration SET paid_amount_cents = 5000, status = ''confirmed''', '(SELECT paid_amount_cents = 5000 FROM program_registration WHERE id = ''e9000000-0000-4000-8000-000000000001'')'),
 ('marks a payment as made', '{}', 'UPDATE registration_payment SET status = ''succeeded''', '(SELECT status = ''succeeded'' FROM registration_payment WHERE id = ''ea000000-0000-4000-8000-000000000001'')'),
 ('puts anyone on a waiting list', '{}', format('INSERT INTO program_waitlist (program_id, player_id, added_by, position) VALUES (''e7000000-0000-4000-8000-000000000002'', %L, auth.uid(), 1)', pg_temp.person('stranger')),
   format('EXISTS (SELECT 1 FROM program_waitlist WHERE player_id = %L)', pg_temp.person('stranger'))),
 -- The club record
 ('finds an open club', '{owner,clubadmin,manager,staff,member,left_admin,left_owner,super,support,analyst,player,guest}', pg_temp.reads('SELECT id, name, email, phone, website FROM organization WHERE slug = ''club-a-test'''), :'saw'),
 ('reads a closed club', '{super,support}', pg_temp.reads('SELECT id, email FROM organization WHERE slug = ''club-closed-test'''), :'saw'),
 ('reads the owner''s account of a club', '{}', pg_temp.reads('SELECT owner_id FROM organization WHERE slug = ''club-a-test'''), :'saw'),
 ('changes the club record', '{owner,clubadmin,super}', 'UPDATE organization SET description = ''X'' WHERE slug = ''club-a-test''', '(SELECT description = ''X'' FROM organization WHERE slug = ''club-a-test'')'),
 ('deletes the club', '{super}', 'DELETE FROM organization WHERE slug = ''club-empty-test''', 'NOT EXISTS (SELECT 1 FROM organization WHERE slug = ''club-empty-test'')'),
 ('sees the bookings', '{owner,clubadmin,manager,staff,member}', pg_temp.reads('SELECT id FROM booking'), :'saw');

SELECT CASE WHEN r = ANY (c.roles) THEN pg_temp.works(r || ' ' || c.name, r, c.sql, c.state)
            ELSE pg_temp.refused(r || ' ' || c.name, r, c.sql, c.state) END
FROM rights_case c
CROSS JOIN unnest(ARRAY['owner','clubadmin','manager','staff','member','left_admin','left_owner','player','super','support','analyst','guest']) r;

-- Contact details -------------------------------------------------------------
CREATE FUNCTION pg_temp.contact(p_player text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.reads(format('SELECT * FROM get_org_contacts(''c1000000-0000-4000-8000-000000000001'', ARRAY[%L]::uuid[]) c WHERE c.email IS NOT NULL', pg_temp.person(p_player))) $$;
SELECT CASE WHEN r = ANY ('{owner,clubadmin,manager,staff,super,support}') THEN
  pg_temp.works(r || ' reads the contact of someone who signed up', r, pg_temp.contact('player'), :'saw')
  ELSE pg_temp.refused(r || ' reads the contact of someone who signed up', r, pg_temp.contact('player'), :'saw') END
FROM unnest(ARRAY['owner','clubadmin','manager','staff','member','left_admin','left_owner','super','support','analyst','player','guest']) r;
SELECT pg_temp.works('staff reads the contact of a team member', 'staff', pg_temp.contact('owner'), :'saw');
SELECT pg_temp.refused('staff reads the contact of someone who left', 'staff', pg_temp.contact('left_admin'), :'saw');
SELECT pg_temp.refused('staff gets a contact by writing a booking for that person', 'staff',
  format('INSERT INTO booking (organization_id, court_id, player_id, booking_date, start_time, end_time, status) VALUES (''c1000000-0000-4000-8000-000000000001'', ''c3000000-0000-4000-8000-000000000001'', %L, ''2030-02-01'', ''08:00'', ''09:00'', ''confirmed''); %s',
    pg_temp.person('stranger'), pg_temp.contact('stranger')), :'saw');
SELECT pg_temp.refused('staff gets a contact by signing that person up', 'staff', pg_temp.contact('stranger'), :'saw',
  format('INSERT INTO program_registration (program_id, player_id, registered_by, total_amount_cents) VALUES (''e7000000-0000-4000-8000-000000000002'', %L, %L, 1)', pg_temp.person('stranger'), pg_temp.person('staff')));
SELECT pg_temp.refused('staff gets a contact by adding that person to a waiting list', 'staff', pg_temp.contact('stranger'), :'saw',
  format('INSERT INTO program_waitlist (program_id, player_id, added_by, position) VALUES (''e7000000-0000-4000-8000-000000000002'', %L, %L, 1)', pg_temp.person('stranger'), pg_temp.person('staff')));

-- An instructor's e-mail, phone and pay ----------------------------------------
CREATE TEMP TABLE coach_case AS SELECT pg_temp.reads('SELECT * FROM get_instructor_private_details(ARRAY[''e6000000-0000-4000-8000-000000000001'']::uuid[]) d WHERE d.email IS NOT NULL') AS other,
  pg_temp.reads('SELECT * FROM get_instructor_private_details(ARRAY[''e6000000-0000-4000-8000-000000000002'']::uuid[]) d WHERE d.email IS NOT NULL') AS own;
SELECT CASE WHEN r IN ('owner','clubadmin') THEN pg_temp.works(r || ' reads an instructor''s contact and pay', r, other, :'saw')
            ELSE pg_temp.refused(r || ' reads an instructor''s contact and pay', r, other, :'saw') END
FROM unnest(ARRAY['owner','clubadmin','manager','staff','member','left_admin','left_owner','player','super','guest']) r, coach_case;
SELECT pg_temp.works('an instructor reads their own contact and pay', 'staff', own, :'saw') FROM coach_case;

-- New facilities wait for Rallia ------------------------------------------------
SELECT pg_temp.refused('a club adds a facility that players see at once', 'owner',
  'INSERT INTO facility (organization_id, name, slug, is_active) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test'', true)',
  '(SELECT is_active FROM facility WHERE slug = ''new-place-test'')');
SELECT pg_temp.refused('a club switches on a facility nobody checked', 'owner', 'UPDATE facility SET is_active = true WHERE slug = ''new-place-test''',
  '(SELECT is_active FROM facility WHERE slug = ''new-place-test'')',
  format('SELECT pg_temp.act_as(''owner''); INSERT INTO facility (organization_id, name, slug) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test''); UPDATE facility SET is_active = false WHERE slug = ''new-place-test''; RESET ROLE'));
SELECT pg_temp.works('a super admin adds a facility that players see at once', 'super',
  'INSERT INTO facility (organization_id, name, slug, is_active) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test'', true)',
  '(SELECT is_active FROM facility WHERE slug = ''new-place-test'')');
SELECT pg_temp.works('a super admin switches on a facility added by a club', 'super', 'UPDATE facility SET is_active = true WHERE slug = ''new-place-test''',
  '(SELECT is_active FROM facility WHERE slug = ''new-place-test'')',
  format('SELECT pg_temp.act_as(''owner''); INSERT INTO facility (organization_id, name, slug) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test''); UPDATE facility SET is_active = false WHERE slug = ''new-place-test''; RESET ROLE'));
SELECT pg_temp.works('a club closes and reopens a facility already checked', 'owner',
  'UPDATE facility SET is_active = false WHERE id = ''c2000000-0000-4000-8000-000000000001''; UPDATE facility SET is_active = true WHERE id = ''c2000000-0000-4000-8000-000000000001''',
  '(SELECT is_active FROM facility WHERE id = ''c2000000-0000-4000-8000-000000000001'')');
SELECT pg_temp.refused('a club moves its facility to another club', 'owner',
  'UPDATE facility SET organization_id = ''c1000000-0000-4000-8000-000000000002'' WHERE id = ''c2000000-0000-4000-8000-000000000001''',
  '(SELECT organization_id = ''c1000000-0000-4000-8000-000000000002'' FROM facility WHERE id = ''c2000000-0000-4000-8000-000000000001'')');

-- The server keeps every right ----------------------------------------------------
SELECT pg_temp.works('the server signs a player up', 'server',
  format('INSERT INTO program_registration (program_id, player_id, registered_by, total_amount_cents) VALUES (''e7000000-0000-4000-8000-000000000002'', %L, %L, 1)', pg_temp.person('stranger'), pg_temp.person('stranger')),
  format('EXISTS (SELECT 1 FROM program_registration WHERE player_id = %L)', pg_temp.person('stranger')));
SELECT pg_temp.works('the import adds a facility that players see at once', 'server',
  'INSERT INTO facility (organization_id, name, slug) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test'')',
  '(SELECT is_active FROM facility WHERE slug = ''new-place-test'')');
SELECT pg_temp.works('super admins hear about a facility added by a club', 'owner',
  'INSERT INTO facility (organization_id, name, slug) VALUES (''c1000000-0000-4000-8000-000000000001'', ''New'', ''new-place-test'')',
  '(SELECT count(*) = 1 FROM admin_alert a JOIN facility f ON f.id = a.source_id WHERE f.slug = ''new-place-test'' AND a.target_roles = ''{super_admin}'')');
SELECT pg_temp.works('someone creates a club', 'player',
  'INSERT INTO organization (owner_id, name, nature, slug) VALUES (auth.uid(), ''Mine'', ''private'', ''mine-test'') RETURNING id',
  'EXISTS (SELECT 1 FROM organization WHERE slug = ''mine-test'')');
SELECT pg_temp.refused('someone creates a club without an owner', 'player',
  'INSERT INTO organization (name, nature, slug) VALUES (''Mine'', ''private'', ''mine-test'')', 'EXISTS (SELECT 1 FROM organization WHERE slug = ''mine-test'')');

-- Club booking closed: a club role does not get around the switch ----------------
UPDATE feature_switch SET enabled = false WHERE key = 'club_booking';
SELECT pg_temp.refused(r || ' books a court while club booking is closed', r,
  format('INSERT INTO booking (organization_id, court_id, player_id, booking_date, start_time, end_time, status) VALUES (''c1000000-0000-4000-8000-000000000001'', ''c3000000-0000-4000-8000-000000000001'', %L, ''2030-03-01'', ''08:00'', ''09:00'', ''confirmed'')', pg_temp.person('player')),
  'EXISTS (SELECT 1 FROM booking WHERE booking_date = ''2030-03-01'')')
FROM unnest(ARRAY['owner','clubadmin','manager','staff','member','left_admin','left_owner','player','super','guest','server']) r;
SELECT pg_temp.refused(r || ' opens club booking', r, 'UPDATE feature_switch SET enabled = true', '(SELECT enabled FROM feature_switch WHERE key = ''club_booking'')')
FROM unnest(ARRAY['owner','clubadmin','manager','staff','super','server']) r;
SELECT pg_temp.works('staff still see the bookings while club booking is closed', 'staff', pg_temp.reads('SELECT id FROM booking'), :'saw');
SELECT pg_temp.works('staff cancel an existing booking while club booking is closed', 'staff',
  'UPDATE booking SET status = ''cancelled'' WHERE id = ''eb000000-0000-4000-8000-000000000001''',
  '(SELECT status = ''cancelled'' FROM booking WHERE id = ''eb000000-0000-4000-8000-000000000001'')');
SELECT pg_temp.refused('staff change who made a booking', 'staff',
  'UPDATE booking SET created_by = player_id WHERE id = ''eb000000-0000-4000-8000-000000000001''',
  '(SELECT created_by IS NOT NULL FROM booking WHERE id = ''eb000000-0000-4000-8000-000000000001'')');
SELECT pg_temp.works('an account that made a booking can be deleted while club booking is closed', 'server',
  'SELECT 1', '(SELECT created_by IS NULL FROM booking WHERE id = ''eb000000-0000-4000-8000-000000000001'')',
  format('UPDATE booking SET created_by = %1$L WHERE id = ''eb000000-0000-4000-8000-000000000001''; DELETE FROM profile WHERE id = %1$L', pg_temp.person('stranger')));

SELECT pg_temp.finish();
ROLLBACK;
