-- Every report about a player reaches the team: admin list, e-mail, photos. Whatever form it came from.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

DELETE FROM player_report;
DELETE FROM admin_alert;
DELETE FROM net.http_request_queue;
SELECT pg_temp.add_person(n) FROM unnest(ARRAY['super','moderator','support','analyst','player','bad','third']) n;
INSERT INTO admin (id, role) SELECT pg_temp.person(n), r::admin_role_enum
  FROM (VALUES ('super','super_admin'),('moderator','moderator'),('support','support'),('analyst','analyst')) v(n, r);
SELECT vault.create_secret('http://127.0.0.1:9', 'supabase_functions_url') WHERE NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'supabase_functions_url');
SELECT vault.create_secret('test', 'service_role_key') WHERE NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'service_role_key');

\set game e8000000-0000-4000-8000-000000000001
SELECT gen_random_uuid() AS sport \gset
SET LOCAL session_replication_role = replica;
INSERT INTO sport (id, name, slug, display_name) VALUES (:'sport', 'report-sport', 'report-sport', 'Report');
INSERT INTO match (id, sport_id, created_by, match_date, start_time, end_time, format, visibility)
VALUES (:'game', :'sport', pg_temp.person('player'), current_date - 1, '10:00', '11:00', 'singles', 'public');
INSERT INTO match_participant (match_id, player_id, status) SELECT :'game', pg_temp.person(n), 'joined' FROM unnest(ARRAY['player','bad','super']) n;
SET LOCAL session_replication_role = origin;

-- What the app sends from the feedback form, then from the chat and profile form.
CREATE FUNCTION pg_temp.after_game(p_reason text DEFAULT 'harassment', p_details text DEFAULT 'what happened', p_about text DEFAULT 'bad') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_report (match_id, reporter_id, reported_id, reason, details, priority, status) VALUES (%L, %L, %L, %L, %L, ''low'', ''pending'') RETURNING id',
                'e8000000-0000-4000-8000-000000000001', pg_temp.person('player'), pg_temp.person(p_about), p_reason, p_details) $$;
CREATE FUNCTION pg_temp.from_chat(p_reason text DEFAULT 'harassment', p_about text DEFAULT 'bad', p_photos text DEFAULT '{}') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO player_report (reporter_id, reported_player_id, report_type, description, status, priority, evidence_urls) VALUES (%L, %L, %L, ''from the chat'', ''pending'', ''normal'', %L)',
                pg_temp.person('player'), pg_temp.person(p_about), p_reason, p_photos) $$;
CREATE FUNCTION pg_temp.emails() RETURNS TABLE (body jsonb) LANGUAGE sql AS $$
  SELECT convert_from(q.body, 'UTF8')::jsonb FROM net.http_request_queue q WHERE q.url LIKE '%/send-report-notification' $$;
CREATE FUNCTION pg_temp.listed(p_cond text DEFAULT 'true') RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM get_player_reports(50) WHERE %s', p_cond) $$;

-- The admin list ------------------------------------------------------------------------------------
SELECT pg_temp.reads(format('%s finds a report made after a game', who), who, pg_temp.listed(format('reporter_id = %L AND reported_player_id = %L AND status = ''pending''', pg_temp.person('player'), pg_temp.person('bad'))), 1, pg_temp.after_game())
  FROM unnest(ARRAY['super','moderator']) who;
SELECT pg_temp.reads(format('%s reads a report made after a game', who), who, pg_temp.listed(), 0, pg_temp.after_game()) FROM unnest(ARRAY['support','analyst','bad','player','guest']) who;
SELECT pg_temp.reads('the whole text is there', 'moderator', pg_temp.listed(format('description = %L', repeat('word ', 99) || 'end')), 1, pg_temp.after_game('safety', repeat('word ', 99) || 'end'));
SELECT pg_temp.reads(format('%s after a game shows as %s, %s', reason, type, priority), 'moderator', pg_temp.listed(format('report_type::text = %L AND priority = %L AND related_match_id = %L', type, priority, :'game')), 1, pg_temp.after_game(reason))
  FROM (VALUES ('harassment','harassment','high'),('safety','safety','high'),('unsportsmanlike','unsportsmanlike','normal'),
               ('inappropriate','inappropriate_content','normal'),('misrepresented_level','misrepresented_level','low')) c(reason, type, priority);
SELECT pg_temp.reads('it is counted as waiting', 'moderator', 'SELECT 1 FROM get_pending_reports_count() WHERE pending = 1 AND high_priority = 1', 1, pg_temp.after_game());
SELECT pg_temp.works('the team handles it', 'moderator', format('SELECT review_player_report((SELECT id FROM get_player_reports(1)), %L, ''dismissed'', ''done'')', pg_temp.person('moderator')),
  'EXISTS (SELECT 1 FROM player_report WHERE status = ''dismissed'')', pg_temp.after_game());
SELECT pg_temp.reads('an admin reads the report made about them after a game', 'super', pg_temp.listed(), 0, pg_temp.after_game(p_about => 'super'));
SELECT pg_temp.works('a report about an admin after a game alerts the others', 'player', pg_temp.after_game(p_about => 'super'),
  format('EXISTS (SELECT 1 FROM admin_alert WHERE source_type = ''player_report'' AND hidden_from = %L)', pg_temp.person('super')));
SELECT pg_temp.works('it stays when the game is deleted', 'server', format('DELETE FROM match WHERE id = %L', :'game'), '(SELECT count(*) = 1 FROM player_report WHERE description = ''what happened'')', pg_temp.after_game());

-- The e-mail ------------------------------------------------------------------------------------------
SELECT pg_temp.works(format('%s after a game sends one e-mail', reason), 'player', pg_temp.after_game(reason), '(SELECT count(*) = 1 FROM pg_temp.emails())')
  FROM unnest(ARRAY['harassment','safety','unsportsmanlike','inappropriate','misrepresented_level']) reason;
SELECT pg_temp.works(format('%s from the chat sends one e-mail', reason), 'player', pg_temp.from_chat(reason), '(SELECT count(*) = 1 FROM pg_temp.emails())')
  FROM unnest(ARRAY['harassment','inappropriate_content','spam','cheating','other']) reason;
SELECT pg_temp.works('the e-mail says the reason, the form and how many photos', 'player', pg_temp.from_chat('harassment', p_photos => '{a,b}'),
  '(SELECT bool_and(body @> ''{"reportType": "harassment", "priority": "high", "afterGame": false, "photoCount": 2}'') FROM pg_temp.emails())');
SELECT pg_temp.works('the e-mail says it comes from a game', 'player', pg_temp.after_game('safety'),
  '(SELECT bool_and(body @> ''{"reportType": "safety", "priority": "high", "afterGame": true, "photoCount": 0}'') FROM pg_temp.emails())');
SELECT pg_temp.works('the e-mail names nobody and leaves the text out', 'player', format('DO $x$ BEGIN PERFORM 1; %s; %s; END $x$', replace(pg_temp.after_game(), ' RETURNING id', ''), pg_temp.from_chat('spam')),
  format('(SELECT count(*) = 2 AND bool_and(body::text !~* ''what happened|from the chat|test|@'' AND position(%L IN body::text) = 0 AND position(%L IN body::text) = 0) FROM pg_temp.emails())', pg_temp.person('player'), pg_temp.person('bad')));
SELECT pg_temp.works('about a player, the team address gets it', 'player', pg_temp.from_chat(), '(SELECT count(*) = 1 AND bool_and(NOT body ? ''adminIds'') FROM pg_temp.emails())');
SELECT pg_temp.works(format('about an admin, only the others who handle reports get it (%s)', how), 'player', sql,
  format('(SELECT count(*) = 1 AND bool_and(body -> ''adminIds'' @> to_jsonb(%1$L::text) AND NOT body -> ''adminIds'' @> to_jsonb(%2$L::text) AND NOT body -> ''adminIds'' @> to_jsonb(%3$L::text)) FROM pg_temp.emails())',
         pg_temp.person('moderator'), pg_temp.person('super'), pg_temp.person('support')))
  FROM (VALUES ('chat', pg_temp.from_chat(p_about => 'super')), ('after a game', pg_temp.after_game(p_about => 'super'))) c(how, sql);
SELECT pg_temp.works('about the only admin, nobody is written to', 'player', pg_temp.from_chat(p_about => 'super'), 'EXISTS (SELECT 1 FROM player_report) AND NOT EXISTS (SELECT 1 FROM pg_temp.emails())',
  format('DELETE FROM admin WHERE id <> %L', pg_temp.person('super')));
SELECT pg_temp.works('handling a report sends nothing', 'moderator', format('SELECT review_player_report((SELECT id FROM get_player_reports(1)), %L, ''dismissed'')', pg_temp.person('moderator')),
  'NOT EXISTS (SELECT 1 FROM pg_temp.emails())', pg_temp.from_chat() || '; DELETE FROM net.http_request_queue');
SELECT pg_temp.works(format('a report is kept when %s', what), 'player', pg_temp.after_game(p_about => 'super'), 'EXISTS (SELECT 1 FROM player_report) AND NOT EXISTS (SELECT 1 FROM pg_temp.emails())', setup)
  FROM (VALUES ('its e-mail fails', 'ALTER TABLE private.admin_right RENAME TO gone'), ('the e-mail is not set up', 'DELETE FROM vault.secrets')) c(what, setup);
SELECT pg_temp.works('one person cannot fill the mailbox, their reports are still listed', 'player', pg_temp.from_chat(), '(SELECT count(*) = 21 FROM player_report) AND NOT EXISTS (SELECT 1 FROM pg_temp.emails())',
  format('INSERT INTO player_report (reporter_id, reported_player_id, report_type) SELECT %L, %L, ''spam'' FROM generate_series(1, 20); DELETE FROM net.http_request_queue', pg_temp.person('player'), pg_temp.person('third')));

-- The two forms stay independent -----------------------------------------------------------------------
SELECT pg_temp.works('after a report from a game, the chat form still takes one with photos', 'player', pg_temp.from_chat(p_photos => '{a}'), '(SELECT count(*) = 2 FROM player_report)', pg_temp.after_game());
SELECT pg_temp.reads('the chat form of an installed app sees its own reports only', 'player', 'SELECT 1 FROM player_report', 1,
  replace(pg_temp.after_game(), ' RETURNING id', '') || '; ' || pg_temp.from_chat());
SELECT pg_temp.refused('the same report twice from the chat', 'player', pg_temp.from_chat(), '(SELECT count(*) > 1 FROM player_report)', pg_temp.from_chat());
SELECT pg_temp.refused(format('a player chooses the %s of a report after a game', col), 'player', replace(replace(pg_temp.after_game(), ', status)', ', status, created_at)'), '''pending'')', val || ')'), 'EXISTS (SELECT 1 FROM player_report WHERE status <> ''pending'' OR created_at <> now())')
  FROM (VALUES ('status', '''dismissed'', now()'), ('date', '''pending'', now() - interval ''9 days''')) c(col, val);
SELECT pg_temp.refused('a player passes a chat report off as one from a game', 'player', replace(replace(pg_temp.from_chat(), 'evidence_urls)', 'evidence_urls, match_report_id)'), '''{}'')', '''{}'', gen_random_uuid())'), 'EXISTS (SELECT 1 FROM player_report WHERE match_report_id IS NOT NULL)');
SELECT pg_temp.refused('the same game reported twice', 'player', pg_temp.after_game('safety'), '(SELECT count(*) > 1 FROM player_report)', pg_temp.after_game());

-- The photos ----------------------------------------------------------------------------------------------
SET LOCAL session_replication_role = replica;
INSERT INTO storage.objects (bucket_id, name, owner_id) SELECT 'report-evidence', pg_temp.person('player') || '/' || f, pg_temp.person('player')::text FROM unnest(ARRAY['bad.jpg','super.jpg']) f;
SET LOCAL session_replication_role = origin;
CREATE FUNCTION pg_temp.photo(f text) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM storage.objects WHERE bucket_id = ''report-evidence'' AND name = %L', pg_temp.person('player') || '/' || f) $$;
CREATE FUNCTION pg_temp.link(f text) RETURNS text LANGUAGE sql AS $$ SELECT format('{https://x.supabase.co/storage/v1/object/public/report-evidence/%s/%s}', pg_temp.person('player'), f) $$;
SELECT format('%s; %s', pg_temp.from_chat(p_photos => pg_temp.link('bad.jpg')), pg_temp.from_chat(p_about => 'super', p_photos => pg_temp.link('super.jpg'))) AS sent \gset
SELECT pg_temp.reads(format('%s opens %s', who, f), who, pg_temp.photo(f), n, :'sent')
  FROM (VALUES ('moderator','bad.jpg',1),('super','bad.jpg',1),('moderator','super.jpg',1),('player','bad.jpg',1),
               ('super','super.jpg',0),('support','bad.jpg',0),('analyst','bad.jpg',0),('bad','bad.jpg',0),('third','bad.jpg',0),('guest','bad.jpg',0)) c(who, f, n);

SELECT pg_temp.finish();
ROLLBACK;
