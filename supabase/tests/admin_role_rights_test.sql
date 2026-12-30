-- What each admin role may read and do by a direct request, compared with the
-- rights the screens show, and that the server and the normal paths still work.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY[
  'super','super2','moderator','moderator2','support','analyst','player','other','club_owner']) n;
INSERT INTO admin (id, role) SELECT id, (CASE WHEN name LIKE 'super%' THEN 'super_admin' ELSE rtrim(name, '2') END)::admin_role_enum
  FROM person WHERE name IN ('super','super2','moderator','moderator2','support','analyst');

\set club c1000000-0000-4000-8000-000000000001
\set facility c2000000-0000-4000-8000-000000000001
\set court c3000000-0000-4000-8000-000000000001
INSERT INTO organization (id, owner_id, name, nature, slug) VALUES (:'club', pg_temp.person('club_owner'), 'Club A', 'private', 'club-a-test');
INSERT INTO organization_member (organization_id, user_id, role) VALUES (:'club', pg_temp.person('club_owner'), 'owner');
INSERT INTO organization (id, name, nature, slug) VALUES ('c1000000-0000-4000-8000-000000000002', 'Club without courts', 'private', 'club-empty-test');
INSERT INTO facility (id, organization_id, name, slug, address, city)
VALUES (:'facility', :'club', 'Club A courts', 'club-a-courts-test', '1 rue Test', 'Montreal');
INSERT INTO court (id, facility_id, name, court_number) VALUES (:'court', :'facility', 'Court 1', 1);
INSERT INTO facility_contact (id, facility_id, contact_type, email) VALUES ('c5000000-0000-4000-8000-000000000001', :'facility', 'general', 'desk@example.test');
INSERT INTO player_report (id, reporter_id, reported_player_id, report_type, description)
VALUES ('d1000000-0000-4000-8000-000000000001', pg_temp.person('other'), pg_temp.person('player'), 'spam', 'test');
INSERT INTO facility_report (id, reporter_id, facility_id, reason)
VALUES ('d2000000-0000-4000-8000-000000000001', pg_temp.person('other'), :'facility', 'wrong_address');
INSERT INTO network (id, network_type_id, name, created_by)
SELECT 'd3000000-0000-4000-8000-000000000001', id, 'Test community', pg_temp.person('other') FROM network_type WHERE name = 'community';
INSERT INTO analytics_snapshot (id, snapshot_date, metric_type, metric_name, metric_value)
VALUES ('d4000000-0000-4000-8000-000000000001', '2020-01-01', 'test', 'test', 1);
INSERT INTO admin_audit_log (admin_id, action_type, entity_type) VALUES (pg_temp.person('super'), 'update', 'player');
INSERT INTO player_ban (id, player_id, banned_by_admin_id, reason, ban_type)
VALUES ('d5000000-0000-4000-8000-000000000001', pg_temp.person('other'), pg_temp.person('super'), 'test', 'permanent');
INSERT INTO player_rating_score (id, player_id, rating_score_id)
SELECT 'd6000000-0000-4000-8000-000000000001', pg_temp.person('player'), id FROM rating_score ORDER BY id LIMIT 1;
UPDATE player_rating_score SET is_certified = false, badge_status = 'self_declared', certified_via = NULL, certified_at = NULL
 WHERE id = 'd6000000-0000-4000-8000-000000000001';
INSERT INTO rating_proof (id, player_rating_score_id, proof_type, title, external_url)
VALUES ('d7000000-0000-4000-8000-000000000001', 'd6000000-0000-4000-8000-000000000001', 'external_link', 'test', 'https://example.test');
INSERT INTO admin_alert (id, alert_type, title, message, target_roles)
VALUES ('d8000000-0000-4000-8000-000000000001', 'system', 't', 'm', '{super_admin}');
INSERT INTO play_style (id, sport_id, name) SELECT 'd9000000-0000-4000-8000-000000000001', id, 'test style' FROM sport LIMIT 1;

-- Counts the rows a query gives back; :ran = it was allowed, :saw = it gave rows.
CREATE FUNCTION pg_temp.reads(p_query text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT set_config(''t.got'', (SELECT count(q::text) FROM (%s) q)::text, true)', p_query) $$;
\set ran 'COALESCE(current_setting(''t.got'', true), '''') <> '''''
\set saw 'COALESCE(NULLIF(current_setting(''t.got'', true), ''''), ''0'')::int > 0'

-- Reads and actions, with the roles that hold them ----------------------------
CREATE TEMP TABLE rights_case (name text, roles text[], sql text, state text);
INSERT INTO rights_case VALUES
 -- People
 ('takes every player''s private details at once', '{super}', pg_temp.reads('SELECT * FROM admin_profiles()'), :'saw'),
 ('reads a page of players', '{super,moderator,support}', pg_temp.reads('SELECT * FROM admin_players()'), :'saw'),
 ('corrects a level record', '{super,moderator}', 'UPDATE player_rating_score SET peer_evaluation_count = 7 WHERE id = ''d6000000-0000-4000-8000-000000000001''',
   '(SELECT peer_evaluation_count = 7 FROM player_rating_score WHERE id = ''d6000000-0000-4000-8000-000000000001'')'),
 ('approves a level proof', '{super,moderator}', 'UPDATE rating_proof SET status = ''approved'' WHERE id = ''d7000000-0000-4000-8000-000000000001''',
   '(SELECT status = ''approved'' FROM rating_proof WHERE id = ''d7000000-0000-4000-8000-000000000001'')'),
 -- Reports and bans
 ('lists player reports', '{super,moderator}', pg_temp.reads('SELECT * FROM get_player_reports()'), :'saw'),
 ('reads the player report table', '{super,moderator}', pg_temp.reads('SELECT id FROM player_report'), :'saw'),
 ('closes a player report in the table', '{super,moderator}', 'UPDATE player_report SET status = ''dismissed'' WHERE id = ''d1000000-0000-4000-8000-000000000001''',
   '(SELECT status = ''dismissed'' FROM player_report WHERE id = ''d1000000-0000-4000-8000-000000000001'')'),
 ('reads court reports', '{super,moderator}', pg_temp.reads('SELECT id FROM facility_report'), :'saw'),
 ('closes a court report', '{super,moderator}', 'UPDATE facility_report SET status = ''dismissed'' WHERE id = ''d2000000-0000-4000-8000-000000000001''',
   '(SELECT status = ''dismissed'' FROM facility_report WHERE id = ''d2000000-0000-4000-8000-000000000001'')'),
 ('reads bans', '{super,moderator,support}', pg_temp.reads('SELECT * FROM player_ban'), :'saw'),
 -- Communities
 ('lists communities', '{super,moderator}', pg_temp.reads('SELECT * FROM get_admin_networks()'), :'saw'),
 ('opens a community', '{super,moderator}', pg_temp.reads('SELECT get_admin_network_detail(''d3000000-0000-4000-8000-000000000001'')'), :'saw'),
 ('certifies a community', '{super,moderator}', 'SELECT admin_certify_network(''d3000000-0000-4000-8000-000000000001'', true)',
   '(SELECT is_certified FROM network WHERE id = ''d3000000-0000-4000-8000-000000000001'')'),
 ('deletes a community', '{super,moderator}', 'SELECT admin_delete_network(''d3000000-0000-4000-8000-000000000001'')',
   'NOT EXISTS (SELECT 1 FROM network WHERE id = ''d3000000-0000-4000-8000-000000000001'')'),
 -- Activity log
 ('reads the activity log', '{super,moderator}', pg_temp.reads('SELECT * FROM get_admin_audit_log()'), :'saw'),
 ('reads the activity log table', '{super,moderator}', pg_temp.reads('SELECT * FROM admin_audit_log'), :'saw'),
 ('reads the activity log statistics', '{super,moderator}', pg_temp.reads('SELECT * FROM get_audit_log_stats()'), :'ran'),
 -- Messages to players
 ('posts an announcement', '{super}', 'SELECT post_global_announcement(''Test'')',
   'EXISTS (SELECT 1 FROM message WHERE content = ''Test'' AND message_type = ''announcement'')'),
 ('counts an announcement''s audience', '{super}', pg_temp.reads('SELECT count_announcement_audience()'), :'ran'),
 ('lists e-mail recipients', '{super}', pg_temp.reads('SELECT * FROM get_broadcast_recipients()'), :'ran'),
 -- Campaigns and acquisition numbers
 ('creates a campaign', '{super,analyst}', 'SELECT create_utm_campaign(''test_campaign'', ''Test'')', 'EXISTS (SELECT 1 FROM utm_campaign WHERE slug = ''test_campaign'')'),
 ('reads sign-up sources', '{super,analyst}', pg_temp.reads('SELECT * FROM get_utm_signup_stats(30)'), :'ran'),
 ('reads invitation statistics', '{super,analyst}', pg_temp.reads('SELECT * FROM get_invitation_stats(30)'), :'ran'),
 ('reads game fill numbers', '{super,analyst}', pg_temp.reads('SELECT * FROM get_match_fill_analytics(current_date - 7, current_date)'), :'ran'),
 ('reads player demographics', '{super,analyst}', pg_temp.reads('SELECT * FROM get_user_demographics()'), :'ran'),
 -- Clubs and courts
 ('renames a court place', '{super}', 'UPDATE facility SET name = ''X'' WHERE id = ''c2000000-0000-4000-8000-000000000001''',
   '(SELECT name = ''X'' FROM facility WHERE id = ''c2000000-0000-4000-8000-000000000001'')'),
 ('deletes a court', '{super}', 'DELETE FROM court WHERE id = ''c3000000-0000-4000-8000-000000000001''',
   'NOT EXISTS (SELECT 1 FROM court WHERE id = ''c3000000-0000-4000-8000-000000000001'')'),
 ('adds a court', '{super}', 'INSERT INTO court (facility_id, name) VALUES (''c2000000-0000-4000-8000-000000000001'', ''New'')',
   'EXISTS (SELECT 1 FROM court WHERE facility_id = ''c2000000-0000-4000-8000-000000000001'' AND name = ''New'')'),
 ('changes a court contact', '{super}', 'UPDATE facility_contact SET email = ''x@example.test'' WHERE facility_id = ''c2000000-0000-4000-8000-000000000001''',
   '(SELECT email = ''x@example.test'' FROM facility_contact WHERE id = ''c5000000-0000-4000-8000-000000000001'')'),
 ('adds a court photo', '{super}', 'INSERT INTO facility_image (facility_id, storage_key, url) VALUES (''c2000000-0000-4000-8000-000000000001'', ''k'', ''u'')',
   'EXISTS (SELECT 1 FROM facility_image WHERE facility_id = ''c2000000-0000-4000-8000-000000000001'')'),
 ('creates a club for someone', '{super}', 'INSERT INTO organization (name, nature, slug) VALUES (''Club Z'', ''private'', ''club-z-test'')',
   'EXISTS (SELECT 1 FROM organization WHERE slug = ''club-z-test'')'),
 ('deletes a club', '{super}', 'DELETE FROM organization WHERE id = ''c1000000-0000-4000-8000-000000000002''',
   'NOT EXISTS (SELECT 1 FROM organization WHERE id = ''c1000000-0000-4000-8000-000000000002'')'),
 -- Lists of sports, levels and playing styles
 ('changes a sport', '{super}', 'UPDATE sport SET description = ''X''', '(SELECT bool_and(description = ''X'') FROM sport)'),
 ('changes a level', '{super}', 'UPDATE rating_score SET description = ''X''', '(SELECT bool_and(description = ''X'') FROM rating_score)'),
 ('changes a level system', '{super}', 'UPDATE rating_system SET description = ''X''', '(SELECT bool_and(description = ''X'') FROM rating_system)'),
 ('changes a community type', '{super}', 'UPDATE network_type SET description = ''X''', '(SELECT bool_and(description = ''X'') FROM network_type)'),
 ('changes a playing style', '{super}', 'UPDATE play_style SET name = ''X'' WHERE id = ''d9000000-0000-4000-8000-000000000001''',
   '(SELECT name = ''X'' FROM play_style WHERE id = ''d9000000-0000-4000-8000-000000000001'')'),
 ('adds a playing quality', '{super}', 'INSERT INTO play_attribute (name) VALUES (''test quality'')', 'EXISTS (SELECT 1 FROM play_attribute WHERE name = ''test quality'')'),
 -- Alerts and numbers
 ('hides an alert meant for super admins', '{super}', NULL, '(SELECT is_dismissed FROM admin_alert WHERE id = ''d8000000-0000-4000-8000-000000000001'')'),
 ('reads the daily numbers table', '{super,moderator,support,analyst}', pg_temp.reads('SELECT * FROM analytics_snapshot'), :'saw'),
 ('reads the numbers of the app''s dashboard', '{super,moderator,support,analyst}', pg_temp.reads('SELECT * FROM get_realtime_user_count()'), :'ran'),
 ('reads the games numbers of the app''s dashboard', '{super,moderator,support,analyst}', pg_temp.reads('SELECT * FROM get_match_statistics()'), :'ran'),
 ('reads a number over time', '{super,moderator,support,analyst}', pg_temp.reads('SELECT * FROM get_metric_trend(''test'', ''test'', 9999)'), :'ran'),
 ('reads the growth numbers of the app', '{super,moderator,support,analyst}', pg_temp.reads('SELECT * FROM get_user_growth_trend(current_date - 7, current_date)'), :'ran'),
 ('counts waiting reports', '{super,moderator,support,analyst}', pg_temp.reads('SELECT * FROM get_pending_reports_count()'), :'ran');

SELECT CASE WHEN r = ANY (c.roles) THEN pg_temp.works(r || ' ' || c.name, r, s.q, c.state)
            ELSE pg_temp.refused(r || ' ' || c.name, r, s.q, c.state) END
FROM rights_case c
CROSS JOIN unnest(ARRAY['super','moderator','support','analyst','player','guest']) r
CROSS JOIN LATERAL (SELECT COALESCE(c.sql, format('SELECT dismiss_alert(''d8000000-0000-4000-8000-000000000001'', %L)', pg_temp.person(r))) q) s;

SELECT CASE WHEN r IN ('super','moderator') THEN
  pg_temp.works(r || ' reviews a player report', r, q, st) ELSE pg_temp.refused(r || ' reviews a player report', r, q, st) END
FROM unnest(ARRAY['super','moderator','support','analyst','player']) r
CROSS JOIN LATERAL (SELECT format('SELECT review_player_report(''d1000000-0000-4000-8000-000000000001'', %L, ''dismissed'')', pg_temp.person(r)) q,
  '(SELECT status = ''dismissed'' FROM player_report WHERE id = ''d1000000-0000-4000-8000-000000000001'')' st) s;

-- Stops at "no active rating" once the role is accepted.
DO $$
DECLARE r text; v_msg text;
BEGIN
  FOREACH r IN ARRAY ARRAY['super','moderator','support','analyst'] LOOP
    BEGIN
      PERFORM pg_temp.act_as(r);
      PERFORM public.admin_clear_rating_ceiling(pg_temp.person('player'), gen_random_uuid(), 'r');
      v_msg := 'none';
    EXCEPTION WHEN OTHERS THEN v_msg := SQLERRM;
    END;
    RESET ROLE;
    INSERT INTO access_result (ok, line) VALUES (
      (v_msg = 'NO_ACTIVE_RATING') = (r IN ('super','moderator')), r || ' clears a level ceiling [' || v_msg || ']');
  END LOOP;
END $$;

-- Numbers written by anyone ---------------------------------------------------
SELECT pg_temp.refused(r || ' writes a daily number', r,
  'INSERT INTO analytics_snapshot (snapshot_date, metric_type, metric_name, metric_value) VALUES (''2020-01-02'', ''x'', ''x'', 9)',
  'EXISTS (SELECT 1 FROM analytics_snapshot WHERE metric_type = ''x'')')
FROM unnest(ARRAY['guest','player','analyst','super']) r;
SELECT pg_temp.refused(r || ' changes a daily number', r,
  'UPDATE analytics_snapshot SET metric_value = 9 WHERE id = ''d4000000-0000-4000-8000-000000000001''',
  '(SELECT metric_value = 9 FROM analytics_snapshot WHERE id = ''d4000000-0000-4000-8000-000000000001'')')
FROM unnest(ARRAY['guest','player','analyst','super']) r;
SELECT pg_temp.works('the server writes a daily number', 'server',
  'INSERT INTO analytics_snapshot (snapshot_date, metric_type, metric_name, metric_value) VALUES (''2020-01-02'', ''x'', ''x'', 9)',
  'EXISTS (SELECT 1 FROM analytics_snapshot WHERE metric_type = ''x'')');

-- Activity log ----------------------------------------------------------------
SELECT pg_temp.refused('an admin writes the activity log in someone else''s name', 'support',
  format('INSERT INTO admin_audit_log (admin_id, action_type, entity_type) VALUES (%L, ''delete'', ''match'')', pg_temp.person('super')),
  'EXISTS (SELECT 1 FROM admin_audit_log WHERE entity_type = ''match'' AND action_type = ''delete'')');
SELECT pg_temp.refused(r || ' writes the activity log by hand', r,
  format('INSERT INTO admin_audit_log (admin_id, action_type, entity_type) VALUES (%L, ''update'', ''match'')', pg_temp.person(r)),
  'EXISTS (SELECT 1 FROM admin_audit_log WHERE entity_type = ''match'')')
FROM unnest(ARRAY['super','moderator','support','analyst']) r;

-- Admins acting on admins -----------------------------------------------------
CREATE FUNCTION pg_temp.ban(p_by text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type) VALUES (%L, %L, ''test ban'', ''permanent'')',
    pg_temp.person(p_who), pg_temp.person(p_by)) $$;
CREATE FUNCTION pg_temp.banned(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM player_ban WHERE player_id = %L AND reason = ''test ban'')', pg_temp.person(p_who)) $$;
SELECT pg_temp.refused(a || ' bans ' || b, a, pg_temp.ban(a, b), pg_temp.banned(b))
FROM (VALUES ('moderator','super'), ('moderator','moderator2'), ('moderator','moderator'), ('super','super'), ('super','support'), ('support','player'), ('analyst','player')) x(a, b);
SELECT pg_temp.works(a || ' bans ' || b, a, pg_temp.ban(a, b), pg_temp.banned(b))
FROM (VALUES ('moderator','player'), ('super','player')) x(a, b);
SELECT pg_temp.refused('a super admin lowers their own role', 'super',
  format('UPDATE admin SET role = ''support'' WHERE id = %L', pg_temp.person('super')),
  format('(SELECT role = ''support'' FROM admin WHERE id = %L)', pg_temp.person('super')));
SELECT pg_temp.refused('a super admin removes themselves', 'super',
  format('DELETE FROM admin WHERE id = %L', pg_temp.person('super')),
  format('NOT EXISTS (SELECT 1 FROM admin WHERE id = %L)', pg_temp.person('super')));
SELECT pg_temp.works('a super admin lowers another admin', 'super',
  format('UPDATE admin SET role = ''support'' WHERE id = %L', pg_temp.person('moderator')),
  format('(SELECT role = ''support'' FROM admin WHERE id = %L)', pg_temp.person('moderator')));

-- Alerts on phones ------------------------------------------------------------
CREATE FUNCTION pg_temp.device(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO admin_device (admin_id, push_token, platform) VALUES (%L, ''tok-test'', ''ios'')', pg_temp.person(p_who)) $$;
SELECT pg_temp.works('losing the admin role removes the phone', 'super',
  format('DELETE FROM admin WHERE id = %L', pg_temp.person('support')),
  'NOT EXISTS (SELECT 1 FROM admin_device WHERE push_token = ''tok-test'')', pg_temp.device('support'));
SELECT pg_temp.works('a player who takes over a phone stops the admin alerts on it', 'player',
  format('UPDATE player SET expo_push_token = ''tok-test'' WHERE id = %L', pg_temp.person('player')),
  'NOT EXISTS (SELECT 1 FROM admin_device WHERE push_token = ''tok-test'' AND is_active)', pg_temp.device('support'));
SELECT pg_temp.works('signing out clears the phone for admin alerts', 'support',
  format('UPDATE player SET expo_push_token = NULL WHERE id = %L', pg_temp.person('support')),
  'NOT EXISTS (SELECT 1 FROM admin_device WHERE push_token = ''tok-test'' AND is_active)',
  format('UPDATE player SET expo_push_token = ''tok-test'' WHERE id = %L; %s', pg_temp.person('support'), pg_temp.device('support')));
SELECT pg_temp.works('an admin registers their phone again', 'support',
  format('SELECT register_admin_device(%L, ''tok-test'', ''ios'')', pg_temp.person('support')),
  'EXISTS (SELECT 1 FROM admin_device WHERE push_token = ''tok-test'' AND is_active)', pg_temp.device('support') || '; UPDATE admin_device SET is_active = false');

SELECT pg_temp.finish();
ROLLBACK;
