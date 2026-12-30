-- A chat message says who wrote it and when, a place stays in its chat, and
-- only Rallia opens a community that receives new players.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','mate','outsider','newcomer']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
SELECT id AS community FROM network_type WHERE name = 'community' \gset
\set team a1000000-0000-4000-8000-000000000001
\set secret a1000000-0000-4000-8000-000000000002
\set msg a2000000-0000-4000-8000-000000000001
\set game a3000000-0000-4000-8000-000000000001
\set club a4000000-0000-4000-8000-000000000001

INSERT INTO conversation (id, conversation_type, created_by, title) VALUES
  (:'team', 'group', pg_temp.person('host'), 'Team'), (:'secret', 'group', pg_temp.person('outsider'), 'Secret');
INSERT INTO conversation_participant (conversation_id, player_id)
SELECT :'team'::uuid, pg_temp.person(w) FROM unnest(ARRAY['host','mate']) w
UNION ALL SELECT :'secret'::uuid, pg_temp.person('outsider');
INSERT INTO message (conversation_id, sender_id, content) VALUES (:'secret', pg_temp.person('outsider'), 'private');

-- Messages that look like Rallia's -------------------------------------------------
CREATE FUNCTION pg_temp.send(p_type text, p_meta jsonb, p_extra text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO message (id, conversation_id, sender_id, content, message_type, metadata) VALUES (''a2000000-0000-4000-8000-000000000001'', ''a1000000-0000-4000-8000-000000000001'', %L, ''hello'', %L, %L)%s',
                pg_temp.person('mate'), p_type, p_meta, p_extra) $$;
CREATE FUNCTION pg_temp.sent(p_cond text DEFAULT 'true') RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM message WHERE id = ''a2000000-0000-4000-8000-000000000001'' AND %s)', p_cond) $$;
SELECT pg_temp.refused('a player posts ' || label, 'mate', pg_temp.send(kind, meta), pg_temp.sent())
  FROM (VALUES ('a false court booking', 'court_booked', '{"court_label":"Court 1"}'::jsonb),
               ('a false booking prompt', 'court_booking_prompt', '{}'),
               ('a false pool welcome', 'pool_room_welcome', '{}'),
               ('a false game announcement', 'match_share', '{"kind":"match_share"}'),
               ('an unknown kind of message', 'something_new', NULL),
               ('a false availability notice', 'user', '{"system_note":"availability_updated","actor_name":"Someone"}'),
               ('a false new time notice', 'user', '{"system_note":"custom_option_added","actor_name":"Someone"}'),
               ('a card with a false notice', 'match_organizer', '{"kind":"match_organizer","options":[],"system_note":"availability_updated"}')) x(label, kind, meta);
SELECT pg_temp.refused('a player sends a message without anyone being notified', 'mate', pg_temp.send('user', '{"silent":true}'), pg_temp.sent());
SELECT pg_temp.refused('a player turns their message into a false booking', 'mate',
  format('UPDATE message SET message_type = ''court_booked'' WHERE id = %L', :'msg'), pg_temp.sent('message_type = ''court_booked'''),
  format('INSERT INTO message (id, conversation_id, sender_id, content) VALUES (%L, %L, %L, ''hello'')', :'msg', :'team', pg_temp.person('mate')));
SELECT pg_temp.works('a player sends a message', 'mate',
  format('INSERT INTO message (id, conversation_id, sender_id, content, status) VALUES (%L, %L, %L, ''hello'', ''sent'')', :'msg', :'team', pg_temp.person('mate')), pg_temp.sent());
SELECT pg_temp.works('a player posts their suggested times', 'mate',
  pg_temp.send('match_organizer', jsonb_build_object('kind','match_organizer','sport_id',:'sport','sport_name','tennis','format','singles',
    'participant_ids', jsonb_build_array(pg_temp.person('host'), pg_temp.person('mate')), 'organizer_id', pg_temp.person('mate'),
    'posted_by','player','options','[]'::jsonb,'created_match_id',NULL,'confirmed_option_index',NULL)), pg_temp.sent('message_type = ''match_organizer'''));
SELECT pg_temp.works('the server posts a court booking', 'server', pg_temp.send('court_booked', '{"court_label":"Court 1"}'), pg_temp.sent());
SELECT pg_temp.works('the server posts a notice', 'server', pg_temp.send('user', '{"system_note":"availability_updated","silent":true}'), pg_temp.sent());

-- The date of a message -----------------------------------------------------------
SELECT pg_temp.refused('a player sends a message dated in the ' || label, 'mate',
  format('INSERT INTO message (id, conversation_id, sender_id, content, created_at) VALUES (%L, %L, %L, ''hello'', now() + %L::interval)', :'msg', :'team', pg_temp.person('mate'), gap),
  pg_temp.sent('created_at NOT BETWEEN now() AND clock_timestamp()'))
  FROM (VALUES ('past', '-30 days'), ('future', '30 days')) x(label, gap);
SELECT pg_temp.refused('a player moves the date of their message', 'mate',
  format('UPDATE message SET created_at = now() - interval ''30 days'' WHERE id = %L', :'msg'), pg_temp.sent('created_at < now() - interval ''1 day'''),
  format('INSERT INTO message (id, conversation_id, sender_id, content) VALUES (%L, %L, %L, ''hello'')', :'msg', :'team', pg_temp.person('mate')));

INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type)
VALUES (:'game', :'sport', (now() + interval '3 days')::date, '10:00', '11:00', 'UTC', pg_temp.person('host'), 'public', 'direct', 'doubles', 'tbd');
INSERT INTO match_participant (match_id, player_id, status) VALUES (:'game', pg_temp.person('mate'), 'joined'), (:'game', pg_temp.person('newcomer'), 'joined');
UPDATE conversation SET created_at = now() - interval '10 days' WHERE match_id = :'game';
UPDATE conversation_participant SET joined_at = now() - interval '10 days' WHERE player_id = pg_temp.person('mate') AND conversation_id = (SELECT id FROM conversation WHERE match_id = :'game');
INSERT INTO message (conversation_id, sender_id, content, created_at)
SELECT id, pg_temp.person('mate'), 'said before they came', now() - interval '5 days' FROM conversation WHERE match_id = :'game';
SELECT id AS game_chat FROM conversation WHERE match_id = :'game' \gset
SELECT pg_temp.reads('a newcomer does not see what was said before', 'newcomer', format('SELECT 1 FROM message WHERE conversation_id = %L AND content LIKE ''said before%%''', :'game_chat'), 0);
SELECT pg_temp.refused('a newcomer reads older messages by leaving a dated message, then coming back', 'newcomer',
  format($q$INSERT INTO message (conversation_id, sender_id, content, created_at) VALUES (%1$L, %2$L, 'old', now() - interval '20 days');
    DELETE FROM conversation_participant WHERE conversation_id = %1$L AND player_id = %2$L;
    INSERT INTO conversation_participant (conversation_id, player_id) VALUES (%1$L, %2$L);
    SELECT set_config('test.rows', (SELECT count(*) FROM message WHERE conversation_id = %1$L AND content LIKE 'said before%%')::text, true)$q$, :'game_chat', pg_temp.person('newcomer')),
  'COALESCE(NULLIF(current_setting(''test.rows'', true), ''''), ''0'')::int > 0', 'SELECT set_config(''test.rows'', ''0'', true)');

-- A place in a chat ----------------------------------------------------------------
SELECT pg_temp.refused('a player moves their place to another chat', 'mate',
  format('UPDATE conversation_participant SET conversation_id = %L WHERE conversation_id = %L AND player_id = %L', :'secret', :'team', pg_temp.person('mate')),
  format('EXISTS (SELECT 1 FROM conversation_participant WHERE conversation_id = %L AND player_id = %L)', :'secret', pg_temp.person('mate')));
SELECT pg_temp.works('a player mutes their chat', 'mate',
  format('UPDATE conversation_participant SET is_muted = true WHERE conversation_id = %L AND player_id = %L', :'team', pg_temp.person('mate')),
  format('(SELECT is_muted FROM conversation_participant WHERE conversation_id = %L AND player_id = %L)', :'team', pg_temp.person('mate')));

-- Communities ------------------------------------------------------------------------
CREATE FUNCTION pg_temp.create_community(p_cols text, p_vals text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO network (id, network_type_id, name, created_by, sport_id%s) SELECT ''a4000000-0000-4000-8000-000000000001'', t.id, ''Club'', %L, s.id%s FROM network_type t, sport s WHERE t.name = ''community'' AND s.name = ''tennis''',
                p_cols, pg_temp.person('mate'), p_vals) $$;
SELECT pg_temp.refused('a player creates a community on a chat they are not in', 'mate', pg_temp.create_community(', conversation_id', format(', %L', :'secret')),
  format('EXISTS (SELECT 1 FROM network WHERE conversation_id = %1$L) OR EXISTS (SELECT 1 FROM conversation_participant WHERE conversation_id = %1$L AND player_id = %2$L)', :'secret', pg_temp.person('mate')));
SELECT pg_temp.refused('a player links their community to another chat afterwards', 'mate', format('UPDATE network SET conversation_id = %L WHERE id = %L', :'secret', :'club'),
  format('EXISTS (SELECT 1 FROM network WHERE conversation_id = %L)', :'secret'), pg_temp.create_community('', ''));
SELECT zone AS zone FROM (VALUES ('centre')) z(zone) \gset
\set free_zone 'UPDATE network SET archived_at = now() WHERE zone = ''centre'''
SELECT pg_temp.refused('a player creates the community of an area' || label, 'mate', pg_temp.create_community(', zone' || cols, ', ''centre''' || vals),
  format('EXISTS (SELECT 1 FROM network WHERE id = %L AND zone IS NOT NULL)', :'club'), :'free_zone')
  FROM (VALUES ('', '', ''), (' for one level', ', skill_level', ', ''beginner''::skill_level')) x(label, cols, vals);
SELECT pg_temp.refused('a player gives their community an area afterwards', 'mate', format('UPDATE network SET zone = ''centre'' WHERE id = %L', :'club'),
  format('EXISTS (SELECT 1 FROM network WHERE id = %L AND zone IS NOT NULL)', :'club'), :'free_zone' || ';' || pg_temp.create_community('', ''));
SELECT pg_temp.works('a player creates a community with its own chat', 'mate', pg_temp.create_community('', ''),
  format('EXISTS (SELECT 1 FROM network n JOIN conversation c ON c.id = n.conversation_id AND c.conversation_type = ''community'' WHERE n.id = %L AND n.zone IS NULL)', :'club'));
SELECT pg_temp.works('the server creates the community of an area', 'server', pg_temp.create_community(', zone', ', ''centre'''),
  format('EXISTS (SELECT 1 FROM network WHERE id = %L AND zone = ''centre'')', :'club'), :'free_zone');

-- Whose communities ---------------------------------------------------------------------
\set in_club 'INSERT INTO network (id, network_type_id, name, created_by, sport_id, is_private) SELECT ''a4000000-0000-4000-8000-000000000001'', t.id, ''Private'', pg_temp.person(''host''), s.id, true FROM network_type t, sport s WHERE t.name = ''community'' AND s.name = ''tennis'''
SELECT pg_temp.reads(who || ' lists the communities of someone else', who, format('SELECT * FROM get_player_communities(%L)', pg_temp.person('host')), 0, :'in_club')
  FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.reads(who || ' asks whether someone else is in a community', who, format('SELECT * FROM check_community_access(%L, %L)', :'club', pg_temp.person('host')), 0, :'in_club')
  FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.reads('a player lists their own communities', 'host', format('SELECT * FROM get_player_communities(%L) WHERE id = %L', pg_temp.person('host'), :'club'), 1, :'in_club');

SELECT pg_temp.finish();
ROLLBACK;
