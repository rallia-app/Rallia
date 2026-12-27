-- Tournaments, leagues and an organizer's payout account: nothing is written by
-- a direct request, and creating and editing through the app's functions still works.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['super','organizer','co_organizer','player','payer']) n;
INSERT INTO admin (id, role) VALUES (pg_temp.person('super'), 'super_admin');
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set cup d1000000-0000-4000-8000-000000000001
\set season d2000000-0000-4000-8000-000000000001

INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, entry_fee_cents, currency)
VALUES (:'cup', 'Test Cup', :'sport', 8, now() + interval '20 days', now() + interval '30 days', pg_temp.person('organizer'), 2500, 'CAD');
INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (:'cup', pg_temp.person('co_organizer'), pg_temp.person('organizer'));
INSERT INTO leagues (id, name, sport_id, organizer_id)
VALUES (:'season', 'Test League', :'sport', pg_temp.person('organizer'));
INSERT INTO player_stripe_account (player_id, stripe_account_id) VALUES (pg_temp.person('organizer'), 'acct_test_o');

-- Creating by a direct request ------------------------------------------------
SELECT pg_temp.refused(who || ' creates a public tournament directly', who,
  format('INSERT INTO tournaments (name, sport_id, max_participants, start_date, end_date, organizer_id, status, visibility)
          VALUES (''Fake Cup'', %L, 8, now() + interval ''5 days'', now() + interval ''6 days'', %L, ''registration_open'', ''public'')', :'sport', pg_temp.person(who)),
  'EXISTS (SELECT 1 FROM tournaments WHERE name = ''Fake Cup'')')
FROM unnest(ARRAY['player','organizer']) who;
SELECT pg_temp.refused('a player creates a public league directly', 'player',
  format('INSERT INTO leagues (name, sport_id, organizer_id, visibility) VALUES (''Fake League'', %L, %L, ''public'')', :'sport', pg_temp.person('player')),
  'EXISTS (SELECT 1 FROM leagues WHERE name = ''Fake League'')');

-- Changing by a direct request ------------------------------------------------
SELECT pg_temp.refused(who || ' changes ' || what || ' directly', who,
  format('UPDATE tournaments SET %s WHERE id = %L', change, :'cup'),
  format('EXISTS (SELECT 1 FROM tournaments WHERE id = %L AND %s)', :'cup', state))
FROM unnest(ARRAY['organizer','co_organizer','player']) who,
  (VALUES ('Rallia''s fee', 'fee_pct_bps_override = 0, fee_flat_cents_override = 0', 'fee_pct_bps_override = 0'),
          ('the taxes', 'entry_tax_mode = (SELECT max(e) FROM unnest(enum_range(NULL::entry_tax_mode_enum)) e)', 'entry_tax_mode = (SELECT max(e) FROM unnest(enum_range(NULL::entry_tax_mode_enum)) e)'),
          ('the refund rule', 'refund_policy_kind = ''full''', 'refund_policy_kind = ''full'''),
          ('the entry price', 'entry_fee_cents = 1', 'entry_fee_cents = 1'),
          ('the points', 'ranking_multiplier = 9', 'ranking_multiplier = 9'),
          ('the status', 'status = ''completed''', 'status = ''completed''')) c(what, change, state);
SELECT pg_temp.refused('an organizer changes league rules directly', 'organizer',
  format('UPDATE leagues SET default_rules = ''{"points_win": 99}'' WHERE id = %L', :'season'),
  format('(SELECT default_rules->>''points_win'' = ''99'' FROM leagues WHERE id = %L)', :'season'));
SELECT pg_temp.refused('an organizer closes a league directly', 'organizer',
  format('UPDATE leagues SET status = ''closed'' WHERE id = %L', :'season'),
  format('(SELECT status = ''closed'' FROM leagues WHERE id = %L)', :'season'));

-- Payout account --------------------------------------------------------------
SELECT pg_temp.refused('an organizer marks their own payouts ready', 'organizer',
  'UPDATE player_stripe_account SET charges_enabled = true, payouts_enabled = true, details_submitted = true, onboarding_completed = true',
  '(SELECT charges_enabled OR onboarding_completed FROM player_stripe_account WHERE stripe_account_id = ''acct_test_o'')');
SELECT pg_temp.refused('an organizer points their payouts to another account', 'organizer',
  'UPDATE player_stripe_account SET stripe_account_id = ''acct_other''',
  'EXISTS (SELECT 1 FROM player_stripe_account WHERE stripe_account_id = ''acct_other'')');
SELECT pg_temp.refused('a player writes their own payout record', 'player',
  format('INSERT INTO player_stripe_account (player_id, stripe_account_id, charges_enabled) VALUES (%L, ''acct_other'', true)', pg_temp.person('player')),
  'EXISTS (SELECT 1 FROM player_stripe_account WHERE stripe_account_id = ''acct_other'')');
SELECT pg_temp.refused('an organizer deletes their payout record', 'organizer', 'DELETE FROM player_stripe_account',
  'NOT EXISTS (SELECT 1 FROM player_stripe_account WHERE stripe_account_id = ''acct_test_o'')');
SELECT pg_temp.works('an organizer reads their payout record', 'organizer',
  'DO $q$ BEGIN IF (SELECT count(*) FROM player_stripe_account) <> 1 THEN RAISE EXCEPTION ''not readable''; END IF; END $q$', 'true');
SELECT pg_temp.refused('a player reads someone else''s payout record', 'player',
  'DO $q$ BEGIN IF (SELECT count(*) FROM player_stripe_account) > 0 THEN PERFORM set_config(''test.leak'', ''on'', true); END IF; END $q$',
  'current_setting(''test.leak'', true) = ''on''');
SELECT pg_temp.works('the server updates a payout record', 'server',
  'UPDATE player_stripe_account SET charges_enabled = true WHERE stripe_account_id = ''acct_test_o''',
  '(SELECT charges_enabled FROM player_stripe_account WHERE stripe_account_id = ''acct_test_o'')');

-- The app's own paths ---------------------------------------------------------
SELECT pg_temp.works('an organizer edits a tournament in the app', 'organizer',
  format('SELECT tournament_update(%L, %s, ''{"name": "Renamed Cup"}''::jsonb)', :'cup', (SELECT version FROM tournaments WHERE id = :'cup')),
  format('(SELECT name = ''Renamed Cup'' FROM tournaments WHERE id = %L)', :'cup'));
SELECT pg_temp.works('an organizer changes the price of a draft in the app', 'organizer',
  format('SELECT tournament_update(%L, %s, ''{"entry_fee_cents": 3000}''::jsonb)', :'cup', (SELECT version FROM tournaments WHERE id = :'cup')),
  format('(SELECT entry_fee_cents = 3000 FROM tournaments WHERE id = %L)', :'cup'));
SELECT pg_temp.refused('an organizer changes the price once registration is open', 'organizer',
  format('SELECT tournament_update(%L, %s, ''{"entry_fee_cents": 3000}''::jsonb)', :'cup', (SELECT version FROM tournaments WHERE id = :'cup')),
  format('(SELECT entry_fee_cents = 3000 FROM tournaments WHERE id = %L)', :'cup'),
  format('UPDATE tournaments SET status = ''registration_open'', version = version WHERE id = %L', :'cup'));
SELECT pg_temp.works('an organizer edits a league in the app', 'organizer',
  format('SELECT league_update(%L, %s, ''{"name": "Renamed League"}''::jsonb)', :'season', (SELECT version FROM leagues WHERE id = :'season')),
  format('(SELECT name = ''Renamed League'' FROM leagues WHERE id = %L)', :'season'));

INSERT INTO player_sport (player_id, sport_id, is_active) VALUES (pg_temp.person('super'), :'sport', true) ON CONFLICT DO NOTHING;
SELECT pg_temp.works('Rallia staff create a tournament in the app', 'super',
  format('SELECT tournament_create(''App Cup'', %L, 8::smallint, now() + interval ''20 days'', now() + interval ''30 days'')', :'sport'),
  'EXISTS (SELECT 1 FROM tournaments WHERE name = ''App Cup'')');
SELECT pg_temp.works('Rallia staff create a league in the app', 'super',
  format('SELECT league_create(p_name => ''App League'', p_sport_id => %L)', :'sport'),
  'EXISTS (SELECT 1 FROM leagues WHERE name = ''App League'')');

SELECT pg_temp.finish();
ROLLBACK;
