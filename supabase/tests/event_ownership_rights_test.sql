-- Nobody names another main organizer, or ends an event to be paid early, by a direct request.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['organizer','co_organizer','certified','player','payer']) n;
UPDATE player SET is_certified_organizer = true WHERE id = pg_temp.person('certified');
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set cup d1000000-0000-4000-8000-000000000001
\set league d2000000-0000-4000-8000-000000000001

INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, status, entry_fee_cents, currency)
VALUES (:'cup', 'Test Cup', :'sport', 8, now() + interval '20 days', now() + interval '30 days', pg_temp.person('organizer'), 'registration_open', 5000, 'CAD');
INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (:'cup', pg_temp.person('co_organizer'), pg_temp.person('organizer'));
INSERT INTO leagues (id, name, sport_id, organizer_id) VALUES (:'league', 'Test League', :'sport', pg_temp.person('organizer'));
INSERT INTO player_stripe_account (player_id, stripe_account_id, charges_enabled) VALUES (pg_temp.person('organizer'), 'acct_test_o', true);
INSERT INTO tournament_registrations (id, tournament_id, user_id, status)
VALUES ('d3000000-0000-4000-8000-000000000001', :'cup', pg_temp.person('payer'), 'payment_pending');
INSERT INTO lt_registration_payment (payer_user_id, organizer_id, entry_cents, service_fee_cents, fee_payer, amount_charged_cents,
                                     organizer_amount_cents, payout_timing, status, tournament_registration_id)
VALUES (pg_temp.person('payer'), pg_temp.person('organizer'), 5000, 250, 'player_pays', 5287, 5000,
        'hold_until_event_end', 'succeeded', 'd3000000-0000-4000-8000-000000000001');
UPDATE tournament_registrations SET status = 'registered' WHERE id = 'd3000000-0000-4000-8000-000000000001';

SELECT pg_temp.refused(format('%s names %s main organizer of a %s', who, target, e), who,
  format('UPDATE %I SET organizer_id = %L WHERE id = %L', tab, pg_temp.person(target), entity),
  format('(SELECT organizer_id <> %L FROM %I WHERE id = %L)', pg_temp.person('organizer'), tab, entity))
FROM unnest(ARRAY['organizer','co_organizer','player']) who, unnest(ARRAY['co_organizer','certified']) target,
     (VALUES ('tournament', 'tournaments', :'cup'), ('league', 'leagues', :'league')) x(e, tab, entity);
SELECT pg_temp.refused(who || ' ends a paid tournament to be paid at once', who,
  format('UPDATE tournaments SET status = ''completed'', start_date = now() - interval ''9 days'', end_date = now() - interval ''8 days'' WHERE id = %L', :'cup'),
  'EXISTS (SELECT 1 FROM lt_release_candidates())')
FROM unnest(ARRAY['organizer','co_organizer','player']) who;
SELECT pg_temp.refused(who || ' creates a finished paid tournament', who,
  format('INSERT INTO tournaments (name, sport_id, max_participants, start_date, end_date, organizer_id, status, entry_fee_cents)
          VALUES (''Fake Cup'', %L, 8, now() - interval ''9 days'', now() - interval ''8 days'', %L, ''completed'', 5000)', :'sport', pg_temp.person(who)),
  'EXISTS (SELECT 1 FROM tournaments WHERE name = ''Fake Cup'')')
FROM unnest(ARRAY['organizer','player']) who;
\set ends 'UPDATE tournaments SET status = ''completed'', start_date = now() - interval ''9 days'', end_date = now() - interval ''8 days'' WHERE id = %L'
SELECT pg_temp.refused('an event the server just ended is paid out at once', 'server', format(:'ends', :'cup'), 'EXISTS (SELECT 1 FROM lt_release_candidates())');
SELECT pg_temp.works('an event the server ended a day ago is paid out', 'server',
  format('UPDATE tournaments SET completed_at = now() - interval ''25 hours'' WHERE id = %L', :'cup'),
  'EXISTS (SELECT 1 FROM lt_release_candidates())', format(:'ends', :'cup'));

SELECT pg_temp.finish();
ROLLBACK;
