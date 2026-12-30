-- Feedback, court contacts, outside booking systems, reports, referrals, old lists, accounts: who can read or change what.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['owner','other','friend','newcomer','moderator','support','boss','manager']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
SET LOCAL session_replication_role = replica;
INSERT INTO admin (id, role) VALUES (pg_temp.person('moderator'), 'moderator'), (pg_temp.person('support'), 'support'), (pg_temp.person('boss'), 'super_admin');
INSERT INTO organization (id, name, slug, nature) VALUES ('e7000000-0000-4000-8000-000000000001', 'Club', 'club-e7', 'private');
INSERT INTO organization_member (organization_id, user_id, role) VALUES ('e7000000-0000-4000-8000-000000000001', pg_temp.person('manager'), 'admin');
INSERT INTO facility (id, organization_id, name, slug) VALUES ('e7000000-0000-4000-8000-000000000002', 'e7000000-0000-4000-8000-000000000001', 'Court', 'court-e7');
SET LOCAL session_replication_role = origin;

-- Feedback board ------------------------------------------------------------------------------
-- As the installed app does: the row comes back to the person who sent it.
CREATE FUNCTION pg_temp.send_feedback(p_id text, p_category text, p_player text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT format('INSERT INTO feedback (id, player_id, category, module, subject, message, app_version, device_info, status) VALUES (%L, %L, %L, ''other'', ''s'', ''m'', ''9.9.9'', ''{"deviceModel":"X"}'', ''new'') RETURNING *',
    p_id, pg_temp.person(p_player), p_category) $$;
SELECT pg_temp.works('a player sends a ' || c, 'owner', pg_temp.send_feedback('e7000000-0000-4000-8000-0000000000a9', c, 'owner'),
  'EXISTS (SELECT 1 FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a9'')') FROM unnest(ARRAY['bug','other']) c;
SELECT set_config('request.jwt.claims', json_build_object('sub', pg_temp.person('owner'), 'role', 'authenticated')::text, true) \g /dev/null
SET LOCAL ROLE authenticated;
INSERT INTO feedback (id, player_id, category, module, subject, message, app_version, device_info, status) VALUES
  ('e7000000-0000-4000-8000-0000000000a1', pg_temp.person('owner'), 'bug', 'other', 'public one', 'm', '9.9.9', '{"deviceModel":"X"}', 'new'),
  ('e7000000-0000-4000-8000-0000000000a2', pg_temp.person('owner'), 'other', 'other', 'private one', 'm', '9.9.9', '{"deviceModel":"X"}', 'new');
RESET ROLE;
SELECT set_config('request.jwt.claims', '', true) \g /dev/null
SELECT pg_temp.reads('the board shows the message', who, 'SELECT id, player_id, category, module, subject, message, metadata, status, admin_notes, screenshot_urls, upvote_count, created_at FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a1''', 1)
  FROM unnest(ARRAY['owner','other']) who;
SELECT pg_temp.reads(who || ' reads who wrote it, or on which phone', who, 'SELECT 1 FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a1'' AND (player_id IS NOT NULL OR app_version IS NOT NULL OR device_info IS NOT NULL)', 0)
  FROM unnest(ARRAY['other','guest','support']) who;
SELECT pg_temp.reads(who || ' reads a private message', who, 'SELECT 1 FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a2''', n) FROM (VALUES ('owner',1),('other',0),('guest',0)) c(who, n);
SELECT pg_temp.refused(who || ' reads the senders', who, 'SELECT set_config(''test.rows'', (SELECT count(*) FROM feedback_sender)::text, true)', 'COALESCE(NULLIF(current_setting(''test.rows'', true), ''''), ''0'')::int > 0')
  FROM unnest(ARRAY['owner','other','guest']) who;
SELECT pg_temp.reads('the admin pages keep the sender', 'server', format('SELECT 1 FROM feedback_sender WHERE player_id = %L AND app_version = ''9.9.9'' AND device_info->>''deviceModel'' = ''X''', pg_temp.person('owner')), 2);
SELECT pg_temp.refused('a player posts with an answer of the team and votes', 'owner',
  format('INSERT INTO feedback (id, player_id, category, module, subject, message, status, admin_notes, upvote_count) VALUES (''e7000000-0000-4000-8000-0000000000a9'', %L, ''bug'', ''other'', ''s'', ''m'', ''resolved'', ''from the team'', 500)', pg_temp.person('owner')),
  'EXISTS (SELECT 1 FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a9'' AND (admin_notes IS NOT NULL OR upvote_count > 0 OR status <> ''new''))');
SELECT pg_temp.works('an open message still pauses the review prompt', 'owner', 'SELECT set_config(''test.reason'', review_prompt_eligibility()->>''reason'', true)', 'current_setting(''test.reason'') = ''open_feedback''',
  format('SET LOCAL session_replication_role = replica; INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up) SELECT gen_random_uuid(), %L, %L, true FROM generate_series(1,3); SET LOCAL session_replication_role = origin', pg_temp.person('owner'), pg_temp.person('other')));

-- Votes
INSERT INTO feedback_vote (feedback_id, player_id) VALUES ('e7000000-0000-4000-8000-0000000000a1', pg_temp.person('friend'));
SELECT pg_temp.reads(who || ' reads who voted', who, 'SELECT 1 FROM feedback_vote WHERE feedback_id = ''e7000000-0000-4000-8000-0000000000a1''', n) FROM (VALUES ('friend',1),('other',0),('owner',0),('guest',0)) c(who, n);
SELECT pg_temp.works('a vote counts', 'other', format('INSERT INTO feedback_vote (feedback_id, player_id) VALUES (''e7000000-0000-4000-8000-0000000000a1'', %L)', pg_temp.person('other')),
  '(SELECT upvote_count = 2 FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a1'')');
SELECT pg_temp.works('a vote is taken back', 'friend', format('DELETE FROM feedback_vote WHERE feedback_id = ''e7000000-0000-4000-8000-0000000000a1'' AND player_id = %L', pg_temp.person('friend')),
  '(SELECT upvote_count = 0 FROM feedback WHERE id = ''e7000000-0000-4000-8000-0000000000a1'')');

-- Court contacts ------------------------------------------------------------------------------
INSERT INTO facility_contact (facility_id, contact_type, phone, notes)
SELECT 'e7000000-0000-4000-8000-000000000002', t::facility_contact_type_enum, '5145550100', 'a private note' FROM unnest(ARRAY['general','reservation','maintenance','other']) t;
SELECT pg_temp.reads(who || ' reads the contacts', who, 'SELECT * FROM facility_contact WHERE facility_id = ''e7000000-0000-4000-8000-000000000002''', n)
  FROM (VALUES ('guest',2),('other',2),('support',2),('manager',4),('boss',4)) c(who, n);
SELECT pg_temp.reads(who || ' reads the notes of a contact', who, 'SELECT 1 FROM facility_contact WHERE facility_id = ''e7000000-0000-4000-8000-000000000002'' AND notes IS NOT NULL', 0) FROM unnest(ARRAY['guest','other','support']) who;
SELECT pg_temp.refused(who || ' reads the private notes', who, 'SELECT set_config(''test.rows'', (SELECT count(*) FROM facility_contact_note)::text, true)', 'COALESCE(NULLIF(current_setting(''test.rows'', true), ''''), ''0'')::int > 0')
  FROM unnest(ARRAY['guest','other','support']) who;
SELECT pg_temp.reads(who || ' reads the private notes', who, 'SELECT 1 FROM facility_contact_note WHERE notes = ''a private note''', 4) FROM unnest(ARRAY['manager','boss']) who;
SELECT pg_temp.works('the club clears a note', 'manager',
  'DELETE FROM facility_contact_note WHERE contact_id IN (SELECT id FROM facility_contact WHERE contact_type = ''maintenance'' AND facility_id = ''e7000000-0000-4000-8000-000000000002'')',
  '(SELECT count(*) = 3 FROM facility_contact_note n JOIN facility_contact c ON c.id = n.contact_id WHERE c.facility_id = ''e7000000-0000-4000-8000-000000000002'')');
SELECT pg_temp.works('the club changes a note', 'manager',
  'INSERT INTO facility_contact_note (contact_id, notes) SELECT id, ''changed'' FROM facility_contact WHERE contact_type = ''general'' AND facility_id = ''e7000000-0000-4000-8000-000000000002'' ON CONFLICT (contact_id) DO UPDATE SET notes = EXCLUDED.notes',
  'EXISTS (SELECT 1 FROM facility_contact_note WHERE notes = ''changed'')');
SELECT pg_temp.works('the club adds a contact', 'manager',
  'INSERT INTO facility_contact (facility_id, contact_type, phone, notes) VALUES (''e7000000-0000-4000-8000-000000000002'', ''other'', ''5145550199'', ''new note'')',
  'EXISTS (SELECT 1 FROM facility_contact_note n JOIN facility_contact c ON c.id = n.contact_id WHERE c.phone = ''5145550199'' AND n.notes = ''new note'')');
SELECT pg_temp.refused(who || ' writes a note', who,
  'INSERT INTO facility_contact_note (contact_id, notes) SELECT id, ''taken'' FROM facility_contact WHERE facility_id = ''e7000000-0000-4000-8000-000000000002'' ON CONFLICT (contact_id) DO UPDATE SET notes = EXCLUDED.notes',
  'EXISTS (SELECT 1 FROM facility_contact_note WHERE notes = ''taken'')') FROM unnest(ARRAY['guest','other','support']) who;

-- Outside booking systems ---------------------------------------------------------------------
SELECT pg_temp.works('the app reads what it needs to show times', who, 'SELECT set_config(''test.rows'', (SELECT count(*) FROM data_provider WHERE is_active AND api_base_url IS NOT NULL)::text, true)', 'current_setting(''test.rows'')::int > 0') FROM unnest(ARRAY['guest','other']) who;
SELECT pg_temp.refused('a key is stored where everyone reads', 'server', format('INSERT INTO data_provider (name, provider_type, api_base_url, api_config) VALUES (''key test'', ''x'', ''http://x'', %L)', cfg),
  'EXISTS (SELECT 1 FROM data_provider WHERE name = ''key test'')') FROM unnest(ARRAY['{"apiKey":"x"}','{"auth":{"client_secret":"x"}}','{"headers":[{"Authorization":"x"}]}','{"access_token":"x"}','{"Password":"x"}']) cfg;
SELECT pg_temp.works('ordinary settings are accepted', 'server', 'INSERT INTO data_provider (name, provider_type, api_base_url, api_config) VALUES (''key test'', ''x'', ''http://x'', ''{"orgId":"1","reservationGroupId":2,"searchPath":"/public/search"}'')',
  'EXISTS (SELECT 1 FROM data_provider WHERE name = ''key test'')');

-- Reports -------------------------------------------------------------------------------------
INSERT INTO player_report (id, reporter_id, reported_player_id, report_type, description, status, admin_notes, action_taken, reviewed_by)
VALUES ('e7000000-0000-4000-8000-0000000000b1', pg_temp.person('owner'), pg_temp.person('other'), 'spam', 'd', 'pending', 'a private note', 'warned', pg_temp.person('moderator'));
INSERT INTO facility_report (id, reporter_id, facility_id, reason, description, status, admin_notes, reviewed_by)
VALUES ('e7000000-0000-4000-8000-0000000000b2', pg_temp.person('owner'), 'e7000000-0000-4000-8000-000000000002', 'other', 'd', 'pending', 'a private note', pg_temp.person('moderator'));
INSERT INTO report (id, reporter_id, reported_id, reason, resolution_notes)
VALUES ('e7000000-0000-4000-8000-0000000000b3', pg_temp.person('owner'), pg_temp.person('other'), (enum_range(NULL::report_reason))[1], 'a private note');
SELECT pg_temp.reads('the reporter reads ' || c || ' of ' || t, 'owner', format('SELECT 1 FROM %I WHERE reporter_id = %L AND %I IS NOT NULL', t, pg_temp.person('owner'), c), 0)
  FROM (VALUES ('player_report','admin_notes'),('player_report','action_taken'),('player_report','reviewed_by'),('facility_report','admin_notes'),('facility_report','reviewed_by'),('report','resolution_notes')) x(t, c);
SELECT pg_temp.reads('the reporter keeps their history', 'owner', 'SELECT id, reported_player_id, report_type, description, status, created_at FROM player_report', 1);
SELECT pg_temp.reads('the check for a report sent twice', 'owner', q, 1) FROM unnest(ARRAY[
  format('SELECT id FROM player_report WHERE reporter_id = %L AND reported_player_id = %L AND report_type = ''spam'' AND created_at >= now() - interval ''1 day''', pg_temp.person('owner'), pg_temp.person('other')),
  format('SELECT id FROM facility_report WHERE reporter_id = %L AND facility_id = ''e7000000-0000-4000-8000-000000000002'' AND reason = ''other'' AND created_at >= now() - interval ''1 day''', pg_temp.person('owner'))]) q;
SELECT pg_temp.works('a player reports a player as the app does', 'other',
  format('INSERT INTO player_report (reporter_id, reported_player_id, report_type, description, related_match_id, status, priority, evidence_urls) VALUES (%L, %L, ''spam'', ''sent'', NULL, ''pending'', ''low'', ''{}'')', pg_temp.person('other'), pg_temp.person('owner')),
  'EXISTS (SELECT 1 FROM player_report WHERE description = ''sent'')');
SELECT pg_temp.works('a player reports a court as the app does', 'other',
  format('INSERT INTO facility_report (reporter_id, facility_id, reason, description, status, priority) VALUES (%L, ''e7000000-0000-4000-8000-000000000002'', ''other'', ''sent'', ''pending'', ''low'')', pg_temp.person('other')),
  'EXISTS (SELECT 1 FROM facility_report WHERE description = ''sent'')');
SELECT pg_temp.reads('the moderator reads the reports with their notes', 'moderator', 'SELECT 1 FROM get_player_reports(50, 0) r WHERE to_jsonb(r)::text LIKE ''%a private note%''', 1);

-- Referrals -----------------------------------------------------------------------------------
UPDATE profile SET referral_code = 'E7FRIEND' WHERE id = pg_temp.person('friend');
INSERT INTO referral_link_click (referral_code, device_fingerprint, ip_address, user_agent, referrer_host) VALUES ('E7FRIEND', 'f', '203.0.113.9', 'agent', 'example.test');
SELECT pg_temp.reads(who || ' reads who opened the link', who, 'SELECT 1 FROM referral_link_click WHERE referral_code = ''E7FRIEND''', 0) FROM unnest(ARRAY['friend','other','guest']) who;
SELECT pg_temp.works('the count of openings stays', 'friend', format('SELECT set_config(''test.n'', get_player_referral_stats(%L)->>''total_clicked'', true)', pg_temp.person('friend')), 'current_setting(''test.n'') = ''1''');
SELECT pg_temp.works('a new player gets their inviter', 'newcomer', format('SELECT attribute_referral(''E7FRIEND'', %L)', pg_temp.person('newcomer')),
  format('(SELECT referred_by = %L FROM profile WHERE id = %L)', pg_temp.person('friend'), pg_temp.person('newcomer')));
SELECT pg_temp.refused('an old account is given an inviter', 'owner', format('SELECT attribute_referral(''E7FRIEND'', %L)', pg_temp.person('owner')),
  format('(SELECT referred_by IS NOT NULL FROM profile WHERE id = %L)', pg_temp.person('owner')), format('UPDATE profile SET created_at = now() - interval ''31 days'' WHERE id = %L', pg_temp.person('owner')));
SELECT pg_temp.refused('an old account is given a channel', 'owner', format('SELECT attribute_referral(''X'', %L, NULL, ''poster'')', pg_temp.person('owner')),
  format('(SELECT referral_invitation_type = ''poster'' FROM profile WHERE id = %L)', pg_temp.person('owner')), format('UPDATE profile SET created_at = now() - interval ''31 days'' WHERE id = %L', pg_temp.person('owner')));

SELECT pg_temp.refused('a player makes their account look new', 'owner', format('UPDATE profile SET created_at = now() + interval ''1 year'' WHERE id = %L', pg_temp.person('owner')),
  format('(SELECT created_at > now() + interval ''1 day'' FROM profile WHERE id = %L)', pg_temp.person('owner')));

-- Old sign-up lists ---------------------------------------------------------------------------
SELECT pg_temp.refused(who || ' adds a line to ' || t, who, format('INSERT INTO %I (%s) VALUES (%s)', t, cols, vals), format('EXISTS (SELECT 1 FROM %I WHERE email = ''old@example.test'')', t))
  FROM (VALUES ('beta_signup', 'full_name, city, email, phone, plays_tennis, tennis_level', '''a'', ''b'', ''old@example.test'', ''1'', true, ''beginner'''), ('waitlist_signup', 'email, name, phone', '''old@example.test'', ''a'', ''1'''),
               ('player_interest', 'first_name, last_name, email, postal_code, plays_tennis, tennis_rating_score_id, favorite_tennis_facility_custom', '''a'', ''b'', ''old@example.test'', ''H2X1Y4'', true, (SELECT id FROM rating_score LIMIT 1), ''x''')) x(t, cols, vals) CROSS JOIN unnest(ARRAY['guest','owner']) who;

-- Accounts ------------------------------------------------------------------------------------
SELECT pg_temp.refused('a player erases their ' || t || ' by a direct request', 'other', format('DELETE FROM %I WHERE id = %L', t, pg_temp.person('other')), format('NOT EXISTS (SELECT 1 FROM %I WHERE id = %L)', t, pg_temp.person('other')))
  FROM unnest(ARRAY['profile','player']) t;
UPDATE player SET postal_code = 'H2X 1Y4', latitude = 45.5, longitude = -73.5 WHERE id = pg_temp.person('newcomer');
SET LOCAL session_replication_role = replica;
INSERT INTO player_sport (player_id, sport_id, is_primary, active_rating_score_id) SELECT pg_temp.person('newcomer'), :'sport', true, (SELECT id FROM player_rating_score LIMIT 1);
INSERT INTO player_favorite_facility (player_id, sport_id, facility_id) SELECT pg_temp.person('newcomer'), :'sport', id FROM (SELECT id FROM facility LIMIT 2) f;
SET LOCAL session_replication_role = origin;
INSERT INTO player_availability (player_id, day, hour_of_day) VALUES (pg_temp.person('newcomer'), 'monday', 18);
SELECT pg_temp.works('a finished account is accepted', who, format('SELECT complete_onboarding(%L)', pg_temp.person('newcomer')), format('(SELECT onboarding_completed FROM profile WHERE id = %L)', pg_temp.person('newcomer'))) FROM unnest(ARRAY['newcomer','server']) who;
SELECT pg_temp.refused('an account without ' || what || ' is accepted', 'newcomer', format('SELECT complete_onboarding(%L)', pg_temp.person('newcomer')), format('(SELECT onboarding_completed FROM profile WHERE id = %L)', pg_temp.person('newcomer')), format(setup, pg_temp.person('newcomer')))
  FROM (VALUES ('a name', 'UPDATE profile SET first_name = '' '' WHERE id = %L'), ('a gender', 'UPDATE player SET gender = NULL WHERE id = %L'), ('hours', 'DELETE FROM player_availability WHERE player_id = %L')) x(what, setup);
-- The website's join and booking pages do not ask for hours.
SELECT pg_temp.works('the website finishes an account without hours', 'server', format('SELECT complete_onboarding(%L)', pg_temp.person('newcomer')), format('(SELECT onboarding_completed FROM profile WHERE id = %L)', pg_temp.person('newcomer')), format('DELETE FROM player_availability WHERE player_id = %L', pg_temp.person('newcomer')));
SELECT pg_temp.works('an existing player is not asked again', 'newcomer', 'SELECT set_config(''test.n'', cardinality(get_onboarding_gaps())::text, true)', 'current_setting(''test.n'') = ''0''', format('DELETE FROM player_availability WHERE player_id = %L', pg_temp.person('newcomer')));

SELECT pg_temp.finish();
ROLLBACK;
