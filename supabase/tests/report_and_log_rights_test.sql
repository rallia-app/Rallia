-- Reports: what the server decides. Reports about an admin: not theirs to handle. Activity log: not written by hand.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

DELETE FROM player_report;
DELETE FROM facility_report;
DELETE FROM proof_report;
DELETE FROM admin_audit_log;

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['super','other_super','moderator','support','analyst','player','bad']) n;
INSERT INTO admin (id, role) SELECT pg_temp.person(n), r::admin_role_enum
  FROM (VALUES ('super','super_admin'),('other_super','super_admin'),('moderator','moderator'),('support','support'),('analyst','analyst')) v(n, r);
SET LOCAL session_replication_role = replica;
INSERT INTO facility (id, organization_id, name, slug, address, city) VALUES ('d2000000-0000-4000-8000-000000000031', gen_random_uuid(), 'P', 'report-place', '1', 'M');
INSERT INTO rating_proof (id, player_rating_score_id, proof_type, title) VALUES ('d2000000-0000-4000-8000-000000000032', gen_random_uuid(), 'external_link', 't');
SET LOCAL session_replication_role = origin;

CREATE TEMP TABLE kind (t text, about text, about_id uuid, reason_col text, reason text, other_reason text, priority text);
INSERT INTO kind VALUES ('player_report', 'reported_player_id', pg_temp.person('bad'), 'report_type', 'spam', 'cheating', 'low'),
  ('facility_report', 'facility_id', 'd2000000-0000-4000-8000-000000000031', 'reason', 'wrong_amenities', 'other', 'low'),
  ('proof_report', 'proof_id', 'd2000000-0000-4000-8000-000000000032', 'reason', 'outdated', 'misleading', 'low');
CREATE FUNCTION pg_temp.send(k kind, p_reason text, p_cols text DEFAULT '', p_vals text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO %I (reporter_id, %I, %I%s) VALUES (%L, %L, %L%s)', k.t, k.about, k.reason_col, p_cols, pg_temp.person('player'), k.about_id, p_reason, p_vals) $$;
CREATE FUNCTION pg_temp.n(k kind, p_cond text) RETURNS text LANGUAGE sql AS $$ SELECT format('(SELECT count(*) FROM %I WHERE %s)', k.t, p_cond) $$;

SELECT pg_temp.refused(format('a player marks a %s as pressing', k.t), 'player', pg_temp.send(k, k.reason, ', priority', ', ''high'''), pg_temp.n(k, format('priority <> %L', k.priority)) || ' > 0') FROM kind k;
SELECT pg_temp.refused(format('a player sends a %s already handled', k.t), 'player',
  pg_temp.send(k, k.reason, ', status, reviewed_by, reviewed_at, admin_notes', format(', ''dismissed'', %L, now(), ''fake''', pg_temp.person('super'))),
  pg_temp.n(k, 'status <> ''pending'' OR reviewed_by IS NOT NULL OR reviewed_at IS NOT NULL OR admin_notes IS NOT NULL') || ' > 0') FROM kind k;
SELECT pg_temp.refused(format('a player gives a %s another date', k.t), 'player', pg_temp.send(k, k.reason, ', created_at', ', now() - interval ''5 days'''), pg_temp.n(k, 'created_at < now()') || ' > 0') FROM kind k;
SELECT pg_temp.refused(format('a player sends the same %s twice in a day', k.t), 'player', pg_temp.send(k, k.reason), pg_temp.n(k, 'true') || ' > 1', pg_temp.send(k, k.reason)) FROM kind k;
SELECT pg_temp.refused('a player reports themselves', 'player', format('INSERT INTO player_report (reporter_id, reported_player_id, report_type) VALUES (%1$L, %1$L, ''spam'')', pg_temp.person('player')), 'EXISTS (SELECT 1 FROM player_report)');
SELECT pg_temp.refused('a player uses the old report table', 'player', format('INSERT INTO report (reporter_id, reported_id, reason) VALUES (%L, %L, ''other'')', pg_temp.person('player'), pg_temp.person('bad')), 'EXISTS (SELECT 1 FROM report)');
SELECT pg_temp.works(format('a player sends a %s as the app does', k.t), 'player', pg_temp.send(k, k.reason, ', status, priority', ', ''pending'', ''normal'''),
  pg_temp.n(k, format('status = ''pending'' AND created_at = now() AND priority = %L', k.priority)) || ' = 1') FROM kind k;
SELECT pg_temp.works(format('a player sends a %s for another reason', k.t), 'player', pg_temp.send(k, k.other_reason), pg_temp.n(k, 'true') || ' = 2', pg_temp.send(k, k.reason)) FROM kind k;
SELECT pg_temp.works(format('a player sends the same %s two days later', k.t), 'player', pg_temp.send(k, k.reason), pg_temp.n(k, 'true') || ' = 2',
  pg_temp.send(k, k.reason, ', created_at', ', now() - interval ''2 days''')) FROM kind k;

-- A report about an admin -----------------------------------------------------------------
INSERT INTO player_report (id, reporter_id, reported_player_id, report_type, description, priority)
VALUES ('d1000000-0000-4000-8000-000000000031', pg_temp.person('player'), pg_temp.person('super'), 'harassment', 'about super', 'high'),
       ('d1000000-0000-4000-8000-000000000032', pg_temp.person('player'), pg_temp.person('moderator'), 'cheating', 'about moderator', 'normal'),
       ('d1000000-0000-4000-8000-000000000033', pg_temp.person('player'), pg_temp.person('bad'), 'cheating', 'about bad', 'normal');
CREATE TEMP TABLE about (who text, id uuid);
INSERT INTO about VALUES ('super', 'd1000000-0000-4000-8000-000000000031'), ('moderator', 'd1000000-0000-4000-8000-000000000032');
SELECT pg_temp.reads(format('%s reads a report about themselves in %s', who, src), who, format('SELECT 1 FROM %s r WHERE r.id = %L', src, id), 0)
  FROM about, unnest(ARRAY['player_report', 'get_player_reports(50)']) src;
SELECT pg_temp.refused(format('%s %s a report about themselves', who, act), who, format(q, id, pg_temp.person(who)), format('EXISTS (SELECT 1 FROM player_report WHERE id = %L AND status = ''dismissed'')', id))
  FROM about, (VALUES ('reviews', 'SELECT review_player_report(%1$L, %2$L, ''dismissed'')'), ('changes', 'UPDATE player_report SET status = ''dismissed'' WHERE id = %1$L')) x(act, q);
SELECT pg_temp.reads(format('%s reads the reports about others', who), who, 'SELECT 1 FROM get_player_reports(50)', 2) FROM about;
SELECT pg_temp.reads('an admin counts the reports they can handle', 'super', 'SELECT 1 FROM get_pending_reports_count() WHERE total = 2 AND high_priority = 0', 1);
SELECT pg_temp.reads('another super admin reads every report', 'other_super', 'SELECT 1 FROM get_player_reports(50)', 3);
SELECT pg_temp.works(format('%s dismisses the report about %s', x.who, about.who), x.who, format('SELECT review_player_report(%L, %L, ''dismissed'')', id, pg_temp.person(x.who)),
  format('EXISTS (SELECT 1 FROM player_report WHERE id = %L AND status = ''dismissed'')', id))
  FROM about JOIN (VALUES ('moderator', 'super'), ('other_super', 'super'), ('super', 'moderator')) x(who, target) ON x.target = about.who;

-- The activity log ---------------------------------------------------------------------------
CREATE FUNCTION pg_temp.log(p_who text, p_name text, p_action text, p_entity text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT log_admin_action(p_admin_id => %L, p_action_type => %L, p_entity_type => %L)', pg_temp.person(p_name), p_action, p_entity) $$;
\set logged 'EXISTS (SELECT 1 FROM admin_audit_log)'
SELECT pg_temp.refused(format('%s writes a line in the activity log', who), who, format('INSERT INTO admin_audit_log (admin_id, action_type, entity_type) VALUES (%L, ''delete'', ''player'')', pg_temp.person(who)), :'logged')
  FROM unnest(ARRAY['super','moderator','support','analyst','player']) who;
SELECT pg_temp.refused(format('%s records a %s of a %s that did not happen', who, act, ent), who, pg_temp.log(who, who, act, ent), :'logged')
  FROM unnest(ARRAY['super','support','analyst']) who, (VALUES ('ban','player'), ('delete','player'), ('settings_change','system'), ('update','profile')) x(act, ent);
SELECT pg_temp.refused('an admin records an export under another name', 'support', pg_temp.log('support', 'super', 'export', 'system'), :'logged');
SELECT pg_temp.refused('a player records an export', 'player', pg_temp.log('player', 'player', 'export', 'system'), :'logged');
SELECT pg_temp.works(format('%s records the export they make in the app', who), who, pg_temp.log(who, who, 'export', 'system'), :'logged') FROM unnest(ARRAY['super','moderator']) who;
SELECT pg_temp.works('the server records an action', 'server', pg_temp.log('server', 'super', 'delete', 'player'), :'logged');
SELECT pg_temp.works('a suspension leaves its line', 'super',
  format('INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type) VALUES (%L, %L, ''r'', ''permanent'')', pg_temp.person('bad'), pg_temp.person('super')),
  'EXISTS (SELECT 1 FROM admin_audit_log WHERE action_type = ''ban'')');

-- Someone suspended does not read the private notes ----------------------------------------------
SELECT pg_temp.reads('a suspended player reads their suspension', 'bad', 'SELECT 1 FROM player_ban', 0,
  format('INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type, notes) VALUES (%L, %L, ''r'', ''permanent'', ''private'')', pg_temp.person('bad'), pg_temp.person('super')));

SELECT pg_temp.finish();
ROLLBACK;
