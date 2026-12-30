-- The "last chance" notice of a tournament reaches only players who are not in it.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n)
  FROM unnest(ARRAY['organizer','captain','partner','alone','left_captain','left_partner','outsider']) n;

INSERT INTO public.tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, status, registration_closes_at)
SELECT '00000000-0000-4000-8000-0000000000f2', 'Doubles open', (SELECT id FROM public.sport WHERE name = 'tennis'), 16,
       now() + interval '20 days', now() + interval '21 days', pg_temp.person('organizer'), 'registration_open', now() + interval '2 days';
INSERT INTO public.tournament_registrations (tournament_id, user_id, partner_user_id, status, withdrawn_at)
SELECT '00000000-0000-4000-8000-0000000000f2', pg_temp.person(who), pg_temp.person(mate), st::public.registration_status,
       CASE WHEN st = 'withdrawn' THEN now() END
  FROM (VALUES ('captain','partner','registered'), ('alone',NULL,'registered'), ('left_captain','left_partner','withdrawn')) v(who, mate, st);
INSERT INTO public.notification (user_id, type, title, body, target_id)
SELECT id, 'tournament_registration_open', 'x', 'x', '00000000-0000-4000-8000-0000000000f2' FROM person;

-- Only this test's job is waiting.
DELETE FROM public.tournament_closing_fanout_job;
INSERT INTO public.tournament_closing_fanout_job (tournament_id) VALUES ('00000000-0000-4000-8000-0000000000f2');
SELECT public.process_tournament_closing_soon_fanout();

SELECT pg_temp.works(name || CASE WHEN wanted THEN ' gets' ELSE ' does not get' END || ' the last chance notice', 'server', 'SELECT 1',
  format('%s EXISTS (SELECT 1 FROM public.notification WHERE type = ''tournament_registration_closing_soon'' AND user_id = %L)',
         CASE WHEN wanted THEN '' ELSE 'NOT' END, pg_temp.person(name)))
  FROM (VALUES ('captain', false), ('partner', false), ('alone', false), ('organizer', false), ('left_captain', false),
               ('left_partner', true), ('outsider', true)) v(name, wanted);
SELECT pg_temp.works('no one gets it twice', 'server',
  'INSERT INTO public.tournament_closing_fanout_job (tournament_id) VALUES (''00000000-0000-4000-8000-0000000000f2'') ON CONFLICT DO NOTHING; SELECT public.process_tournament_closing_soon_fanout()',
  format('(SELECT count(*) = 1 FROM public.notification WHERE type = ''tournament_registration_closing_soon'' AND user_id = %L)', pg_temp.person('outsider')));
SELECT pg_temp.refused(who || ' starts the sending', who, 'SELECT public.process_tournament_closing_soon_fanout()',
  'has_function_privilege(' || quote_literal(CASE who WHEN 'guest' THEN 'anon' ELSE 'authenticated' END) || ', ''public.process_tournament_closing_soon_fanout(int)'', ''EXECUTE'')')
  FROM unnest(ARRAY['guest','outsider']) who;

SELECT pg_temp.finish();
ROLLBACK;
