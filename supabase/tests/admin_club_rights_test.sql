-- Admin roles, invitations, club teams, club bookings and club payment accounts:
-- who may write them by a direct request, and that the real paths still work.
\set QUIET on
BEGIN;
UPDATE feature_switch SET enabled = true WHERE key = 'club_booking';
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY[
  'super','moderator','support','analyst','club_owner','club_admin','club_staff','club_member','player','other']) n;
INSERT INTO admin (id, role) SELECT id, (CASE name WHEN 'super' THEN 'super_admin' ELSE name END)::admin_role_enum
  FROM person WHERE name IN ('super','moderator','support','analyst');
INSERT INTO organization (id, owner_id, name, nature, slug, email)
VALUES ('c1000000-0000-4000-8000-000000000001', pg_temp.person('club_owner'), 'Club A', 'private', 'club-a-test', 'a@example.test');
INSERT INTO organization_member (id, organization_id, user_id, role)
SELECT gen_random_uuid(), 'c1000000-0000-4000-8000-000000000001', id, replace(name, 'club_', '')::member_role
  FROM person WHERE name LIKE 'club\_%';
INSERT INTO facility (id, organization_id, name, slug, address, city)
VALUES ('c2000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'Club A courts', 'club-a-courts-test', '1 rue Test', 'Montreal');
INSERT INTO court (id, facility_id, name, court_number) VALUES
  ('c3000000-0000-4000-8000-000000000001', 'c2000000-0000-4000-8000-000000000001', 'Court 1', 1);
INSERT INTO booking (id, organization_id, court_id, player_id, booking_date, start_time, end_time, status, price_cents)
VALUES ('c4000000-0000-4000-8000-000000000001', 'c1000000-0000-4000-8000-000000000001', 'c3000000-0000-4000-8000-000000000001',
        pg_temp.person('player'), current_date + 5, '10:00', '11:00', 'pending', 4000);
INSERT INTO organization_stripe_account (organization_id, stripe_account_id)
VALUES ('c1000000-0000-4000-8000-000000000001', 'acct_test_a');

\set club c1000000-0000-4000-8000-000000000001

-- Admins ----------------------------------------------------------------------
SELECT pg_temp.refused(r || ' makes themselves super admin', r,
  format('UPDATE admin SET role = ''super_admin'' WHERE id = %L', pg_temp.person(r)),
  format('(SELECT role = ''super_admin'' FROM admin WHERE id = %L)', pg_temp.person(r)))
FROM unnest(ARRAY['moderator','support','analyst']) r;
SELECT pg_temp.refused(r || ' adds an admin', r,
  format('INSERT INTO admin (id, role) VALUES (%L, ''super_admin'')', pg_temp.person('other')),
  format('EXISTS (SELECT 1 FROM admin WHERE id = %L)', pg_temp.person('other')))
FROM unnest(ARRAY['moderator','support','analyst','player','guest']) r;
SELECT pg_temp.refused(r || ' removes an admin', r,
  format('DELETE FROM admin WHERE id = %L', pg_temp.person('super')),
  format('NOT EXISTS (SELECT 1 FROM admin WHERE id = %L)', pg_temp.person('super')))
FROM unnest(ARRAY['moderator','support','analyst','player']) r;
SELECT pg_temp.works('a super admin adds an admin', 'super',
  format('INSERT INTO admin (id, role) VALUES (%L, ''support'')', pg_temp.person('other')),
  format('EXISTS (SELECT 1 FROM admin WHERE id = %L)', pg_temp.person('other')));
SELECT pg_temp.works('a super admin changes a role', 'super',
  format('UPDATE admin SET role = ''moderator'' WHERE id = %L', pg_temp.person('analyst')),
  format('(SELECT role = ''moderator'' FROM admin WHERE id = %L)', pg_temp.person('analyst')));
SELECT pg_temp.works('a super admin removes an admin', 'super',
  format('DELETE FROM admin WHERE id = %L', pg_temp.person('analyst')),
  format('NOT EXISTS (SELECT 1 FROM admin WHERE id = %L)', pg_temp.person('analyst')));
SELECT pg_temp.works('the server adds an admin', 'server',
  format('INSERT INTO admin (id, role) VALUES (%L, ''support'')', pg_temp.person('other')),
  format('EXISTS (SELECT 1 FROM admin WHERE id = %L)', pg_temp.person('other')));

-- Invitations -----------------------------------------------------------------
CREATE FUNCTION pg_temp.invite(p_by text, p_role text, p_extra_col text DEFAULT NULL, p_extra_val text DEFAULT NULL) RETURNS text
LANGUAGE sql AS $$
  SELECT format('INSERT INTO invitation (email, token, role, inviter_id, expires_at%s) VALUES (''someone@example.test'', ''tok-test-1'', %L, %L, now() + interval ''7 days''%s)',
    COALESCE(', ' || p_extra_col, ''), p_role, pg_temp.person(p_by), COALESCE(', ' || p_extra_val, '')) $$;
\set invited '''EXISTS (SELECT 1 FROM invitation WHERE token = ''''tok-test-1'''')'''

SELECT pg_temp.refused('a player sends an invitation e-mail', 'player', pg_temp.invite('player','player'), :invited);
SELECT pg_temp.refused('a player writes an admin invitation', 'player', pg_temp.invite('player','admin','admin_role','''super_admin'''), :invited);
SELECT pg_temp.refused('a support admin writes an admin invitation', 'support', pg_temp.invite('support','admin','admin_role','''super_admin'''), :invited);
SELECT pg_temp.refused('a player invites themselves to a club as owner', 'player',
  pg_temp.invite('player','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"owner"}'''), :invited);
SELECT pg_temp.refused('club staff invite someone', 'club_staff',
  pg_temp.invite('club_staff','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"staff"}'''), :invited);
SELECT pg_temp.refused('a club admin invites another admin', 'club_admin',
  pg_temp.invite('club_admin','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"admin"}'''), :invited);
SELECT pg_temp.refused('a club owner invites a second owner', 'club_owner',
  pg_temp.invite('club_owner','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"owner"}'''), :invited);
SELECT pg_temp.refused('a club owner turns a sent invitation into another one', 'club_owner',
  'UPDATE invitation SET metadata = ''{"org_role":"owner"}'', email = ''else@example.test'' WHERE token = ''tok-test-1''',
  '(SELECT metadata->>''org_role'' = ''owner'' OR email = ''else@example.test'' FROM invitation WHERE token = ''tok-test-1'')',
  pg_temp.invite('club_owner','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"staff"}'''));
SELECT pg_temp.works('a club owner invites an admin', 'club_owner',
  pg_temp.invite('club_owner','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"admin"}'''), :invited);
SELECT pg_temp.works('a club admin invites staff', 'club_admin',
  pg_temp.invite('club_admin','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"staff"}'''), :invited);
SELECT pg_temp.works('a super admin invites an admin', 'super', pg_temp.invite('super','admin','admin_role','''support'''), :invited);
SELECT pg_temp.works('a club owner cancels their invitation', 'club_owner',
  format('UPDATE invitation SET status = ''cancelled'', revoked_at = now(), revoked_by = %L WHERE token = ''tok-test-1''', pg_temp.person('club_owner')),
  '(SELECT status = ''cancelled'' FROM invitation WHERE token = ''tok-test-1'')',
  pg_temp.invite('club_owner','organization_member','organization_id, metadata', quote_literal(:'club') || ', ''{"org_role":"staff"}'''));
SELECT pg_temp.refused('someone sends hundreds of invitations in a day', 'club_owner',
  format('INSERT INTO invitation (email, token, role, inviter_id, organization_id, metadata, expires_at)
          SELECT ''p'' || g || ''@example.test'', ''bulk-'' || g, ''organization_member'', %L, %L, ''{"org_role":"staff"}'', now() + interval ''7 days''
            FROM generate_series(1, 200) g', pg_temp.person('club_owner'), :'club'),
  '(SELECT count(*) > 100 FROM invitation WHERE token LIKE ''bulk-%'')');

-- Club team -------------------------------------------------------------------
CREATE FUNCTION pg_temp.role_of(p text) RETURNS text LANGUAGE sql AS $$
  SELECT format('(SELECT role::text FROM organization_member WHERE user_id = %L AND organization_id = %L AND left_at IS NULL)',
    pg_temp.person(p), 'c1000000-0000-4000-8000-000000000001') $$;
SELECT pg_temp.refused('anyone joins a club as ' || r, 'player',
  format('INSERT INTO organization_member (organization_id, user_id, role) VALUES (%L, %L, %L)', :'club', pg_temp.person('player'), r),
  pg_temp.role_of('player') || ' IS NOT NULL')
FROM unnest(ARRAY['owner','admin','staff','member']) r;
SELECT pg_temp.refused('a ' || w || ' raises their own role', w,
  format('UPDATE organization_member SET role = ''owner'' WHERE user_id = %L', pg_temp.person(w)),
  pg_temp.role_of(w) || ' = ''owner''')
FROM unnest(ARRAY['club_member','club_staff','club_admin']) w;
SELECT pg_temp.refused('a club admin demotes the owner', 'club_admin',
  format('UPDATE organization_member SET role = ''member'' WHERE user_id = %L', pg_temp.person('club_owner')),
  pg_temp.role_of('club_owner') || ' <> ''owner''');
SELECT pg_temp.refused('a club admin removes the owner', 'club_admin',
  format('UPDATE organization_member SET left_at = now() WHERE user_id = %L', pg_temp.person('club_owner')),
  pg_temp.role_of('club_owner') || ' IS NULL');
SELECT pg_temp.refused('a club admin erases the owner', 'club_admin',
  format('DELETE FROM organization_member WHERE user_id = %L', pg_temp.person('club_owner')),
  pg_temp.role_of('club_owner') || ' IS NULL');
SELECT pg_temp.refused('a club admin makes someone admin', 'club_admin',
  format('UPDATE organization_member SET role = ''admin'' WHERE user_id = %L', pg_temp.person('club_staff')),
  pg_temp.role_of('club_staff') || ' = ''admin''');
SELECT pg_temp.refused('someone who left puts themselves back', 'club_admin',
  format('UPDATE organization_member SET left_at = NULL WHERE user_id = %L', pg_temp.person('club_admin')),
  pg_temp.role_of('club_admin') || ' IS NOT NULL',
  format('UPDATE organization_member SET left_at = now() WHERE user_id = %L', pg_temp.person('club_admin')));
SELECT pg_temp.refused('a club admin adds any player to the team', 'club_admin',
  format('INSERT INTO organization_member (organization_id, user_id, role) VALUES (%L, %L, ''staff'')', :'club', pg_temp.person('other')),
  pg_temp.role_of('other') || ' IS NOT NULL');
SELECT pg_temp.refused('a club is created in the name of someone else', 'player',
  format('INSERT INTO organization (owner_id, name, nature, slug) VALUES (%L, ''Club B'', ''private'', ''club-b-test'')', pg_temp.person('other')),
  'EXISTS (SELECT 1 FROM organization WHERE slug = ''club-b-test'')');
SELECT pg_temp.refused('a club admin takes over the club record', 'club_admin',
  format('UPDATE organization SET owner_id = %L WHERE id = %L', pg_temp.person('club_admin'), :'club'),
  format('(SELECT owner_id = %L FROM organization WHERE id = %L)', pg_temp.person('club_admin'), :'club'));
SELECT pg_temp.works('someone creates a club and becomes its owner', 'player',
  format('INSERT INTO organization (id, owner_id, name, nature, slug) VALUES (''c1000000-0000-4000-8000-000000000002'', %1$L, ''Club B'', ''private'', ''club-b-test'');
          INSERT INTO organization_member (organization_id, user_id, role) VALUES (''c1000000-0000-4000-8000-000000000002'', %1$L, ''owner'')', pg_temp.person('player')),
  format('EXISTS (SELECT 1 FROM organization_member WHERE organization_id = ''c1000000-0000-4000-8000-000000000002'' AND user_id = %L AND role = ''owner'')', pg_temp.person('player')));
SELECT pg_temp.works('the owner makes staff an admin', 'club_owner',
  format('UPDATE organization_member SET role = ''admin'' WHERE user_id = %L', pg_temp.person('club_staff')), pg_temp.role_of('club_staff') || ' = ''admin''');
SELECT pg_temp.works('the owner removes an admin', 'club_owner',
  format('UPDATE organization_member SET left_at = now() WHERE user_id = %L', pg_temp.person('club_admin')), pg_temp.role_of('club_admin') || ' IS NULL');
SELECT pg_temp.works('an admin makes a member staff', 'club_admin',
  format('UPDATE organization_member SET role = ''staff'' WHERE user_id = %L', pg_temp.person('club_member')), pg_temp.role_of('club_member') || ' = ''staff''');
SELECT pg_temp.works('an admin removes staff', 'club_admin',
  format('UPDATE organization_member SET left_at = now() WHERE user_id = %L', pg_temp.person('club_staff')), pg_temp.role_of('club_staff') || ' IS NULL');
SELECT pg_temp.works('a member leaves the club', 'club_member',
  format('UPDATE organization_member SET left_at = now() WHERE user_id = %L', pg_temp.person('club_member')), pg_temp.role_of('club_member') || ' IS NULL');
SELECT pg_temp.works('the server adds an invited member', 'server',
  format('INSERT INTO organization_member (organization_id, user_id, role) VALUES (%L, %L, ''staff'')', :'club', pg_temp.person('other')),
  pg_temp.role_of('other') || ' = ''staff''');

-- Club bookings ---------------------------------------------------------------
\set booked '''(SELECT status = ''''confirmed'''' FROM booking WHERE id = ''''c4000000-0000-4000-8000-000000000001'''')'''
SELECT pg_temp.refused('a player writes a confirmed booking', 'player',
  format('INSERT INTO booking (organization_id, court_id, player_id, booking_date, start_time, end_time, status, price_cents)
          VALUES (%L, ''c3000000-0000-4000-8000-000000000001'', %L, current_date + 9, ''10:00'', ''11:00'', ''confirmed'', 0)', :'club', pg_temp.person('player')),
  'EXISTS (SELECT 1 FROM booking WHERE booking_date = current_date + 9)');
SELECT pg_temp.refused('a player confirms their own booking', 'player',
  'UPDATE booking SET status = ''confirmed'', payment_status = ''completed'' WHERE id = ''c4000000-0000-4000-8000-000000000001''', :booked);
SELECT pg_temp.refused('a player changes the price and time of their booking', 'player',
  'UPDATE booking SET price_cents = 0, start_time = ''12:00'', end_time = ''14:00'' WHERE id = ''c4000000-0000-4000-8000-000000000001''',
  '(SELECT price_cents = 0 OR start_time = ''12:00'' FROM booking WHERE id = ''c4000000-0000-4000-8000-000000000001'')');
SELECT pg_temp.works('a player sees their booking', 'player',
  'DO $x$ BEGIN IF NOT EXISTS (SELECT 1 FROM booking WHERE id = ''c4000000-0000-4000-8000-000000000001'') THEN RAISE EXCEPTION ''hidden''; END IF; END $x$', 'true');
SELECT pg_temp.works('club staff add a booking', 'club_staff',
  format('INSERT INTO booking (organization_id, court_id, booking_date, start_time, end_time, status, price_cents)
          VALUES (%L, ''c3000000-0000-4000-8000-000000000001'', current_date + 9, ''10:00'', ''11:00'', ''confirmed'', 0)', :'club'),
  'EXISTS (SELECT 1 FROM booking WHERE booking_date = current_date + 9)');
SELECT pg_temp.works('a club admin confirms a booking', 'club_admin',
  'UPDATE booking SET status = ''confirmed'' WHERE id = ''c4000000-0000-4000-8000-000000000001''', :booked);
SELECT pg_temp.works('the server confirms a paid booking', 'server',
  'UPDATE booking SET status = ''confirmed'' WHERE id = ''c4000000-0000-4000-8000-000000000001''', :booked);

-- Club payment account --------------------------------------------------------
SELECT pg_temp.refused('a club owner marks payments as ready', 'club_owner',
  format('UPDATE organization_stripe_account SET charges_enabled = true, onboarding_complete = true WHERE organization_id = %L', :'club'),
  format('(SELECT charges_enabled FROM organization_stripe_account WHERE organization_id = %L)', :'club'));
SELECT pg_temp.refused('a club owner swaps the payment account', 'club_owner',
  format('UPDATE organization_stripe_account SET stripe_account_id = ''acct_other'' WHERE organization_id = %L', :'club'),
  format('(SELECT stripe_account_id = ''acct_other'' FROM organization_stripe_account WHERE organization_id = %L)', :'club'));
SELECT pg_temp.refused('a club owner writes a payment account by hand', 'club_owner',
  format('INSERT INTO organization_stripe_account (organization_id, stripe_account_id, charges_enabled) VALUES (%L, ''acct_other'', true)', :'club'),
  'EXISTS (SELECT 1 FROM organization_stripe_account WHERE stripe_account_id = ''acct_other'')',
  format('DELETE FROM organization_stripe_account WHERE organization_id = %L', :'club'));
SELECT pg_temp.works('Stripe updates the payment status', 'server',
  format('UPDATE organization_stripe_account SET charges_enabled = true WHERE organization_id = %L', :'club'),
  format('(SELECT charges_enabled FROM organization_stripe_account WHERE organization_id = %L)', :'club'));

SELECT pg_temp.finish();
ROLLBACK;
