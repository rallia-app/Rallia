-- The activity log records what staff do to players, whichever screen or direct
-- request it comes from, and only super admins take a list of players out.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

-- Rolled back at the end: the checks count lines from an empty log.
DELETE FROM admin_alert;
DELETE FROM admin_audit_log;

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['super','moderator','support','analyst','player','other']) n;
INSERT INTO admin (id, role) SELECT id, (CASE WHEN name = 'super' THEN 'super_admin' ELSE name END)::admin_role_enum
  FROM person WHERE name IN ('super','moderator','support','analyst');
INSERT INTO player_rating_score (id, player_id, rating_score_id)
SELECT 'd6000000-0000-4000-8000-000000000001', pg_temp.person('player'), id FROM rating_score ORDER BY id LIMIT 1;
UPDATE player_rating_score SET is_certified = false, badge_status = 'self_declared', certified_via = NULL, certified_at = NULL
 WHERE id = 'd6000000-0000-4000-8000-000000000001';
INSERT INTO player_rating_score (id, player_id, rating_score_id)
SELECT 'd6000000-0000-4000-8000-000000000002', pg_temp.person('moderator'), id FROM rating_score ORDER BY id LIMIT 1;
INSERT INTO rating_proof (id, player_rating_score_id, proof_type, title, external_url)
VALUES ('d7000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 'external_link', 'test', 'https://example.test');

CREATE FUNCTION pg_temp.logged(p_by text, p_action text, p_entity text, p_about text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('(SELECT count(*) = 1 FROM admin_audit_log WHERE admin_id = %L AND action_type::text = %L AND entity_type::text = %L%s)',
    pg_temp.person(p_by), p_action, p_entity, CASE WHEN p_about IS NULL THEN '' ELSE format(' AND entity_id = %L', pg_temp.person(p_about)) END) $$;

-- The website's calls -----------------------------------------------------------
SELECT pg_temp.works('the website records a player deletion', 'server',
  format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''delete'', p_entity_type => ''player'', p_entity_id => %L, p_entity_name => NULL, p_old_data => NULL, p_new_data => NULL, p_metadata => ''{}'', p_severity => ''warning'')',
    pg_temp.person('super'), pg_temp.person('player')),
  pg_temp.logged('super', 'delete', 'player', 'player'));
SELECT pg_temp.works('the website records a mass e-mail', 'server',
  format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''send'', p_entity_type => ''email_broadcast'', p_entity_id => gen_random_uuid(), p_new_data => ''{}'')', pg_temp.person('super')),
  pg_temp.logged('super', 'send', 'email_broadcast'));
SELECT pg_temp.works('the website records a contest change', 'server',
  format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''update'', p_entity_type => ''referral_contest'', p_new_data => ''{}'')', pg_temp.person('super')),
  pg_temp.logged('super', 'update', 'referral_contest'));
SELECT pg_temp.works('the app records an export of the activity log', 'moderator',
  format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''export'', p_entity_type => ''system'', p_entity_name => ''activity_log'')', pg_temp.person('moderator')),
  pg_temp.logged('moderator', 'export', 'system'));
SELECT pg_temp.refused(r || ' records an action in someone else''s name', r,
  format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''export'', p_entity_type => ''system'', p_entity_name => ''x'')', pg_temp.person('super')),
  pg_temp.logged('super', 'export', 'system'))
FROM unnest(ARRAY['guest','player','moderator']) r;

-- Alerts: on screen only, one for a series, nothing for phones --------------------
CREATE FUNCTION pg_temp.log_deletions(p_n int) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''delete'', p_entity_type => ''player'', p_entity_id => gen_random_uuid(), p_entity_name => NULL, p_severity => ''warning'') FROM generate_series(1, %s)',
    pg_temp.person('super'), p_n) $$;
SELECT pg_temp.works('a deletion shows one alert to super admins, not for phones', 'server', pg_temp.log_deletions(1),
  '(SELECT count(*) = 1 AND bool_and(severity = ''info'' AND target_roles = ''{super_admin}'') FROM admin_alert)');
SELECT pg_temp.works('twenty deletions in a row are twenty lines but one alert', 'server', pg_temp.log_deletions(20),
  '(SELECT count(*) = 1 AND bool_and((metadata->>''count'')::int = 20) FROM admin_alert) AND (SELECT count(*) = 20 FROM admin_audit_log)');
SELECT pg_temp.works('a mass e-mail makes no alert', 'server',
  format('SELECT log_admin_action(p_admin_id => %L, p_action_type => ''send'', p_entity_type => ''email_broadcast'')', pg_temp.person('super')),
  'NOT EXISTS (SELECT 1 FROM admin_alert)');

-- Suspensions -------------------------------------------------------------------
SELECT pg_temp.works('a suspension is recorded', 'moderator',
  format('SELECT admin_suspend_players(ARRAY[%L]::uuid[], ''spam'')', pg_temp.person('player')),
  pg_temp.logged('moderator', 'ban', 'player', 'player'));
SELECT pg_temp.works('a ban written directly is recorded', 'moderator',
  format('INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type) VALUES (%L, %L, ''x'', ''permanent'')', pg_temp.person('player'), pg_temp.person('moderator')),
  pg_temp.logged('moderator', 'ban', 'player', 'player'));
SELECT pg_temp.works('a ban lifted directly is recorded', 'moderator',
  format('UPDATE player_ban SET is_active = false WHERE player_id = %L', pg_temp.person('player')),
  pg_temp.logged('moderator', 'unban', 'player', 'player'),
  format('INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type) VALUES (%L, %L, ''x'', ''permanent'')', pg_temp.person('player'), pg_temp.person('moderator')));

-- Edits of a player's data --------------------------------------------------------
SELECT pg_temp.works('correcting a level is recorded, with only what changed', 'moderator',
  'UPDATE player_rating_score SET peer_evaluation_count = 7 WHERE id = ''d6000000-0000-4000-8000-000000000001''',
  format('(SELECT count(*) = 1 AND bool_and(new_data = ''{"peer_evaluation_count": 7}'' AND old_data = ''{"peer_evaluation_count": 0}'')
             FROM admin_audit_log WHERE action_type = ''update'' AND entity_id = %L)', pg_temp.person('player')));
SELECT pg_temp.works('refusing a proof is recorded', 'moderator',
  'UPDATE rating_proof SET status = ''rejected'' WHERE id = ''d7000000-0000-4000-8000-000000000001''',
  pg_temp.logged('moderator', 'update', 'player', 'player'));
SELECT pg_temp.works('a staff member''s own level is not an admin action', 'moderator',
  'UPDATE player_rating_score SET peer_evaluation_count = 3 WHERE id = ''d6000000-0000-4000-8000-000000000002''',
  'NOT EXISTS (SELECT 1 FROM admin_audit_log)');
SELECT pg_temp.works('a player''s own change is not an admin action', 'player',
  'UPDATE rating_proof SET title = ''mine'' WHERE id = ''d7000000-0000-4000-8000-000000000001''',
  'EXISTS (SELECT 1 FROM rating_proof WHERE title = ''mine'') AND NOT EXISTS (SELECT 1 FROM admin_audit_log)');
SELECT pg_temp.works('clearing a level ceiling is recorded', 'moderator',
  format('SELECT admin_clear_rating_ceiling(%L, (SELECT sport_id FROM player_sport WHERE player_id = %1$L), ''checked'')', pg_temp.person('player')),
  pg_temp.logged('moderator', 'update', 'player', 'player'),
  format('INSERT INTO player_sport (player_id, sport_id, active_rating_score_id)
          SELECT %L, rsy.sport_id, prs.id FROM player_rating_score prs JOIN rating_score rs ON rs.id = prs.rating_score_id
            JOIN rating_system rsy ON rsy.id = rs.rating_system_id WHERE prs.id = ''d6000000-0000-4000-8000-000000000001''', pg_temp.person('player')));

-- The log itself -------------------------------------------------------------------
SELECT pg_temp.refused(r || ' may not empty the activity log', r, 'TRUNCATE admin_audit_log', 'NOT EXISTS (SELECT 1 FROM admin_audit_log)',
  format('INSERT INTO admin_audit_log (admin_id, action_type, entity_type) VALUES (%L, ''view'', ''system'')', pg_temp.person('super')))
FROM unnest(ARRAY['guest','player','super']) r;

-- Taking players out ----------------------------------------------------------------
SELECT pg_temp.works('a super admin exports players, and it is recorded', 'super',
  format('SELECT set_config(''test.rows'', (SELECT count(email) FROM admin_export_players(ARRAY[%L,%L]::uuid[], ''csv''))::text, true)', pg_temp.person('player'), pg_temp.person('other')),
  format('current_setting(''test.rows'') = ''2'' AND %s AND (SELECT metadata->>''count'' = ''2'' AND metadata->>''format'' = ''csv'' FROM admin_audit_log)',
    pg_temp.logged('super', 'export', 'player')));
SELECT pg_temp.reads(r || ' exports players', r, format('SELECT * FROM admin_export_players(ARRAY[%L]::uuid[], ''csv'')', pg_temp.person('player')), 0)
FROM unnest(ARRAY['moderator','support','analyst','player','guest']) r;
SELECT pg_temp.reads(r || ' takes every profile in one request', r, 'SELECT * FROM admin_profiles()', 0)
FROM unnest(ARRAY['moderator','support','analyst','player','guest']) r;
SELECT pg_temp.works('a super admin''s installed app still lists profiles', 'super',
  'SELECT set_config(''test.rows'', (SELECT count(*) FROM admin_profiles())::text, true)', 'current_setting(''test.rows'')::int >= 6');

-- The people list, page by page
SELECT pg_temp.reads(r || ' opens one player', r, format('SELECT * FROM admin_players(p_player_id => %L)', pg_temp.person('player')), 1)
FROM unnest(ARRAY['super','moderator','support']) r;
SELECT pg_temp.reads(r || ' opens one player', r, format('SELECT * FROM admin_players(p_player_id => %L)', pg_temp.person('player')), 0)
FROM unnest(ARRAY['analyst','player','guest']) r;
SELECT pg_temp.reads('a list page never holds more than 50 players', 'support', 'SELECT * FROM admin_players(p_limit => 100000)', 50,
  'SELECT pg_temp.add_person(''extra'' || i) FROM generate_series(1, 60) i');
SELECT pg_temp.reads('the list is searched by name', 'support', 'SELECT * FROM admin_players(p_search => ''OTHER'')', 1);
SELECT pg_temp.reads('a search sign is only a character', 'support', 'SELECT * FROM admin_players(p_search => ''%'')', 0);
SELECT pg_temp.works('the list says how many players there are', 'support',
  'SELECT set_config(''test.rows'', (SELECT max(total_count) FROM admin_players(p_limit => 2))::text, true)',
  'current_setting(''test.rows'')::int = (SELECT count(*) FROM profile WHERE NOT is_demo)');
SELECT pg_temp.works('the list leaves demo accounts out', 'support',
  'SELECT set_config(''test.rows'', (SELECT count(*) FROM admin_players(p_search => ''other''))::text, true)', 'current_setting(''test.rows'') = ''0''',
  format('UPDATE profile SET is_demo = true WHERE id = %L', pg_temp.person('other')));

-- One list of rights ------------------------------------------------------------------
CREATE FUNCTION pg_temp.can(p_as text, p_right text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.works(p_as || ' has ' || p_right, p_as, format('SELECT set_config(''test.can'', private.admin_can(%L)::text, true)', p_right), 'current_setting(''test.can'') = ''true''') $$;
CREATE FUNCTION pg_temp.cannot(p_as text, p_right text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.works(p_as || ' does not have ' || p_right, p_as, format('SELECT set_config(''test.can'', private.admin_can(%L)::text, true)', p_right), 'current_setting(''test.can'') = ''false''') $$;
SELECT pg_temp.can('super', x), pg_temp.cannot('moderator', x), pg_temp.cannot('support', x), pg_temp.cannot('analyst', x)
FROM unnest(ARRAY['map.read','people.export']) x;
SELECT pg_temp.cannot('support', 'communities.read'), pg_temp.can('moderator', 'communities.read');

SELECT pg_temp.finish();
ROLLBACK;
