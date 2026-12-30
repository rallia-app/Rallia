-- A report about an admin alerts the other admins who handle reports, never the one it is about.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

DELETE FROM admin_alert;
DELETE FROM player_report;
DELETE FROM net.http_request_queue;
SELECT pg_temp.add_person(n) FROM unnest(ARRAY['super','other_super','moderator','support','analyst','player','bad']) n;
INSERT INTO admin (id, role) SELECT pg_temp.person(n), r::admin_role_enum
  FROM (VALUES ('super','super_admin'),('other_super','super_admin'),('moderator','moderator'),('support','support'),('analyst','analyst')) v(n, r);
SELECT vault.create_secret('http://127.0.0.1:9', 'supabase_functions_url') WHERE NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'supabase_functions_url');
SELECT vault.create_secret('test', 'service_role_key') WHERE NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'service_role_key');

CREATE FUNCTION pg_temp.report(p_about text, p_reason text DEFAULT 'harassment') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO player_report (reporter_id, reported_player_id, report_type) VALUES (%L, %L, %L)', pg_temp.person('player'), pg_temp.person(p_about), p_reason) $$;
-- Phones the alert was sent to, by admin.
CREATE FUNCTION pg_temp.phones() RETURNS text[] LANGUAGE sql AS $$
  SELECT array_agg(p.name ORDER BY p.name) FROM net.http_request_queue q, convert_from(q.body, 'UTF8') b, jsonb_array_elements_text(b::jsonb -> 'adminIds') i
    JOIN person p ON p.id = i::uuid WHERE q.url LIKE '%/send-admin-push' $$;
CREATE TEMP TABLE reach (about text, who text, sees boolean);
INSERT INTO reach SELECT a, w, w <> a AND w IN ('super','other_super','moderator')
  FROM unnest(ARRAY['super','moderator','support']) a, unnest(ARRAY['super','other_super','moderator','support']) w;
\set alert e9000000-0000-4000-8000-000000000001

SELECT pg_temp.reads(format('%s %s the alert about %s in %s', who, CASE WHEN sees THEN 'reads' ELSE 'does not read' END, about, src), who,
                     format(q, pg_temp.person(who)), sees::int, pg_temp.report(about))
  FROM reach, (VALUES ('the list', 'SELECT 1 FROM get_admin_alerts(%L) WHERE title = ''Report about an admin'''),
                      ('the count', 'SELECT 1 FROM get_alert_counts(%L) WHERE critical = 1'),
                      ('the table', 'SELECT 1 FROM admin_alert WHERE source_type = ''player_report''')) x(src, q);
SELECT pg_temp.reads(format('%s reads the alert', who), who, 'SELECT 1 FROM admin_alert', 0, pg_temp.report('super')) FROM unnest(ARRAY['analyst','player','guest']) who;

SELECT pg_temp.refused(format('the reported admin %s the alert', act), 'super',
  format('SELECT %I(%L, %L)', fn, :'alert', pg_temp.person('super')), format('EXISTS (SELECT 1 FROM admin_alert WHERE %I)', col), pg_temp.report('super') || format('; UPDATE admin_alert SET id = %L', :'alert'))
  FROM (VALUES ('reads', 'mark_alert_read', 'is_read'), ('hides', 'dismiss_alert', 'is_dismissed')) x(act, fn, col);
SELECT pg_temp.works(format('another admin %s the alert', act), 'moderator',
  format('SELECT %I(%L, %L)', fn, :'alert', pg_temp.person('moderator')), format('EXISTS (SELECT 1 FROM admin_alert WHERE %I)', col), pg_temp.report('super') || format('; UPDATE admin_alert SET id = %L', :'alert'))
  FROM (VALUES ('reads', 'mark_alert_read', 'is_read'), ('hides', 'dismiss_alert', 'is_dismissed')) x(act, fn, col);

SELECT pg_temp.works(format('the phones of the others ring for a report about %s', about), 'player', pg_temp.report(about), format('pg_temp.phones() = %L::text[]', phones))
  FROM (VALUES ('super', '{moderator,other_super}'), ('moderator', '{other_super,super}'), ('support', '{moderator,other_super,super}')) x(about, phones);
SELECT pg_temp.works('several reports about one admin make one alert', 'player', pg_temp.report('super', 'cheating'),
  '(SELECT count(*) = 1 AND bool_and((metadata->>''count'')::int = 2) FROM admin_alert) AND (SELECT count(*) = 2 FROM player_report)', pg_temp.report('super'));
SELECT pg_temp.works('a report after the alert was read makes a new one', 'player', pg_temp.report('super', 'cheating'),
  '(SELECT count(*) = 2 FROM admin_alert)', pg_temp.report('super') || '; UPDATE admin_alert SET is_read = true');
SELECT pg_temp.works('the alert names nobody', 'player', pg_temp.report('super'),
  '(SELECT count(*) = 1 AND bool_and(title || message !~* ''super|test|@'') FROM admin_alert)');
SELECT pg_temp.works('a report about a player alerts nobody', 'player', pg_temp.report('bad'), '(SELECT count(*) = 1 FROM player_report) AND NOT EXISTS (SELECT 1 FROM admin_alert)');

-- Nobody else handles reports: the report and its alert wait for the next super admin -------------
SELECT format('DELETE FROM admin WHERE id <> %L; ', pg_temp.person('super')) AS alone \gset
SELECT format('; INSERT INTO admin (id, role) VALUES (%L, ''super_admin'')', pg_temp.person('other_super')) AS joins \gset
SELECT pg_temp.works('a report about the only admin is kept with its alert, no phone rings', 'player', pg_temp.report('super'),
  '(SELECT count(*) = 1 FROM player_report WHERE status = ''pending'') AND (SELECT count(*) = 1 FROM admin_alert WHERE NOT is_read AND expires_at IS NULL) AND NOT EXISTS (SELECT 1 FROM net.http_request_queue WHERE url LIKE ''%/send-admin-push'')', :'alone');
SELECT pg_temp.reads(format('the only admin finds the report about them in %s', src), 'super', format(q, pg_temp.person('super')), 0, :'alone' || pg_temp.report('super'))
  FROM (VALUES ('the alerts', 'SELECT 1 FROM get_admin_alerts(%L)'), ('the reports', 'SELECT 1 FROM get_player_reports(50)')) x(src, q);
SELECT pg_temp.reads(format('a super admin named later finds it in %s', src), 'other_super', format(q, pg_temp.person('other_super')), 1, :'alone' || pg_temp.report('super') || :'joins')
  FROM (VALUES ('the alerts', 'SELECT 1 FROM get_admin_alerts(%L)'), ('the reports', 'SELECT 1 FROM get_player_reports(50)')) x(src, q);
SELECT pg_temp.works('a report is kept when its alert fails', 'player', pg_temp.report('super'), '(SELECT count(*) = 1 FROM player_report) AND NOT EXISTS (SELECT 1 FROM admin_alert)',
  'ALTER TABLE admin_alert ADD CONSTRAINT no_alert CHECK (false) NOT VALID');

SELECT pg_temp.finish();
ROLLBACK;
