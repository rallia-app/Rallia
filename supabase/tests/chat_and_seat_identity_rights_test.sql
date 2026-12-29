-- A sent message stays in its chat, only the server opens an official, game or
-- pool chat, and only the players of a game answer about it.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','mate','late','asker','outsider','organizer']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set team f1000000-0000-4000-8000-000000000001
\set pool f1000000-0000-4000-8000-000000000002
\set fresh f1000000-0000-4000-8000-000000000003
\set cup f4000000-0000-4000-8000-000000000001
\set msg f5000000-0000-4000-8000-000000000001
\set soon f3000000-0000-4000-8000-000000000001
\set played f3000000-0000-4000-8000-000000000002

DELETE FROM conversation WHERE conversation_type = 'announcement';
INSERT INTO conversation (id, conversation_type, created_by, title, sport_id)
VALUES ('f1000000-0000-4000-8000-000000000004', 'announcement', pg_temp.person('organizer'), 'Rallia', :'sport');
\set official f1000000-0000-4000-8000-000000000004
INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, scheduling_funnel_enabled)
VALUES (:'cup', 'Pool Cup', :'sport', 8, now() + interval '20 days', now() + interval '30 days', pg_temp.person('organizer'), true);
INSERT INTO conversation (id, conversation_type, created_by, title) VALUES (:'team', 'group', pg_temp.person('mate'), 'Team');
INSERT INTO conversation (id, conversation_type, created_by, tournament_id, tournament_pool_number)
VALUES (:'pool', 'tournament', pg_temp.person('organizer'), :'cup', 1);
INSERT INTO conversation_participant (conversation_id, player_id)
SELECT c::uuid, pg_temp.person('mate') FROM unnest(ARRAY[:'official', :'team', :'pool']) c ON CONFLICT DO NOTHING;
INSERT INTO message (id, conversation_id, sender_id, content) VALUES (:'msg', :'team', pg_temp.person('mate'), 'hello');

INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type)
SELECT g.id::uuid, :'sport', (g.s AT TIME ZONE 'UTC')::date, (g.s AT TIME ZONE 'UTC')::time, ((g.s + interval '1 hour') AT TIME ZONE 'UTC')::time,
       'UTC', pg_temp.person('host'), 'public', g.mode::match_join_mode_enum, 'doubles', 'tbd'
  FROM (VALUES (:'soon', now() + interval '10 minutes', 'direct'), (:'played', now() - interval '5 hours', 'request')) g(id, s, mode);
INSERT INTO match_participant (match_id, player_id, status) VALUES
  (:'soon', pg_temp.person('mate'), 'joined'), (:'played', pg_temp.person('mate'), 'joined'), (:'played', pg_temp.person('asker'), 'requested');

-- Moving a message ------------------------------------------------------------
CREATE FUNCTION pg_temp.move_to(p_chat text) RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE message SET conversation_id = %L WHERE id = ''f5000000-0000-4000-8000-000000000001''', p_chat) $$;
CREATE FUNCTION pg_temp.msg_in(p_chat text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM message WHERE id = ''f5000000-0000-4000-8000-000000000001'' AND conversation_id = %L)', p_chat) $$;
SELECT pg_temp.refused('a player moves their message into ' || label, 'mate', pg_temp.move_to(chat), pg_temp.msg_in(chat))
  FROM (VALUES ('the official channel', :'official'), ('a pool chat still locked for them', :'pool')) c(label, chat);
SELECT pg_temp.refused('a player writes directly in ' || label, 'mate',
  format('INSERT INTO message (conversation_id, sender_id, content) VALUES (%L, %L, ''hi'')', chat, pg_temp.person('mate')),
  format('EXISTS (SELECT 1 FROM message WHERE conversation_id = %L AND content = ''hi'')', chat))
  FROM (VALUES ('the official channel', :'official'), ('a pool chat still locked for them', :'pool')) c(label, chat);
SELECT pg_temp.works('a player edits their message where it is', 'mate',
  format('UPDATE message SET content = ''hello again'', is_edited = true, edited_at = now() WHERE id = %L', :'msg'),
  format('(SELECT content = ''hello again'' FROM message WHERE id = %L)', :'msg'));
SELECT pg_temp.works('the server writes in ' || label, 'server',
  format('INSERT INTO message (conversation_id, sender_id, content) VALUES (%L, %L, ''hi'')', chat, pg_temp.person('organizer')),
  format('EXISTS (SELECT 1 FROM message WHERE conversation_id = %L AND content = ''hi'')', chat))
  FROM (VALUES ('the official channel', :'official'), ('a pool chat', :'pool')) c(label, chat);

-- Opening a chat ----------------------------------------------------------------
CREATE FUNCTION pg_temp.open_chat(p_type text, p_cols text, p_vals text, p_by text DEFAULT 'outsider') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO conversation (id, conversation_type, created_by%s) VALUES (''f1000000-0000-4000-8000-000000000003'', %L, %L%s)', p_cols, p_type, pg_temp.person(p_by), p_vals) $$;
\set opened '''EXISTS (SELECT 1 FROM conversation WHERE id = ''''f1000000-0000-4000-8000-000000000003'''')'''
\set no_game_chat 'format(''DELETE FROM conversation WHERE match_id = %L'', ' :'soon' ')'
SELECT pg_temp.refused('someone opens the chat of a game, as a ' || kind || ' chat', who, pg_temp.open_chat(kind, ', match_id', format(', %L', :'soon'), who), :opened, :no_game_chat)
  FROM unnest(ARRAY['match','group','direct']) kind, unnest(ARRAY['outsider','host']) who;
SELECT pg_temp.refused('someone opens the chat of a pool not drawn yet, as a ' || kind || ' chat', who, pg_temp.open_chat(kind, ', tournament_id, tournament_pool_number', format(', %L, 2', :'cup'), who), :opened)
  FROM unnest(ARRAY['tournament','group']) kind, unnest(ARRAY['outsider','organizer']) who;
SELECT pg_temp.refused('someone opens an official channel', 'outsider', pg_temp.open_chat('announcement', ', sport_id', format(', (SELECT id FROM sport WHERE id <> %L LIMIT 1)', :'sport')), :opened);
SELECT pg_temp.refused('someone turns their group chat into ' || label, 'mate', format('UPDATE conversation SET %s WHERE id = %L', change, :'team'),
  format('EXISTS (SELECT 1 FROM conversation WHERE id = %L AND %s)', :'team', check_), before)
  FROM (VALUES ('an official channel', 'conversation_type = ''announcement''', 'conversation_type = ''announcement''', NULL),
               ('the chat of a game', format('match_id = %L', :'soon'), 'match_id IS NOT NULL', format('DELETE FROM conversation WHERE match_id = %L', :'soon')),
               ('the chat of a pool', format('tournament_id = %L, tournament_pool_number = 2', :'cup'), 'tournament_id IS NOT NULL', NULL)) c(label, change, check_, before);
SELECT pg_temp.works('someone opens a ' || kind || ' chat', 'outsider', pg_temp.open_chat(kind, '', ''), :opened) FROM unnest(ARRAY['direct','group']) kind;
SELECT pg_temp.works('the server opens the chat of a pool', 'server', pg_temp.open_chat('tournament', ', tournament_id, tournament_pool_number', format(', %L, 2', :'cup'), 'organizer'), :opened);

-- Checked in ---------------------------------------------------------------------
CREATE FUNCTION pg_temp.checked_in(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = ''f3000000-0000-4000-8000-000000000001'' AND player_id = %L AND (checked_in_at IS NOT NULL OR check_in_verified))', pg_temp.person(p_who)) $$;
CREATE FUNCTION pg_temp.come_back(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_participant (match_id, player_id, status, checked_in_at, check_in_verified) VALUES (''f3000000-0000-4000-8000-000000000001'', %L, ''joined'', now(), true)', pg_temp.person(p_who)) $$;
SELECT pg_temp.refused('a player erases their place and comes back checked in', 'mate',
  format('DELETE FROM match_participant WHERE match_id = %L AND player_id = %L;', :'soon', pg_temp.person('mate')) || pg_temp.come_back('mate'), pg_temp.checked_in('mate'));
SELECT pg_temp.refused('a player joins already checked in', 'late', pg_temp.come_back('late'), pg_temp.checked_in('late'));
SELECT pg_temp.refused('a player marks themselves checked in', 'mate',
  format('UPDATE match_participant SET checked_in_at = now(), check_in_verified = true WHERE match_id = %L AND player_id = %L', :'soon', pg_temp.person('mate')), pg_temp.checked_in('mate'));
SELECT pg_temp.works('a player joins the game', 'late',
  format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''joined'')', :'soon', pg_temp.person('late')),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND status = ''joined'')', :'soon', pg_temp.person('late')));

-- Answers about a played game ----------------------------------------------------
CREATE FUNCTION pg_temp.answer(p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, was_late, star_rating) VALUES (''f3000000-0000-4000-8000-000000000002'', %L, %L, false, NULL, NULL)', pg_temp.person(p_who), pg_temp.person('host')) $$;
\set answered '''EXISTS (SELECT 1 FROM match_feedback WHERE match_id = ''''f3000000-0000-4000-8000-000000000002'''')'''
SELECT pg_temp.refused('someone asks to join a finished game', 'outsider',
  format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''requested'')', :'played', pg_temp.person('outsider')),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L)', :'played', pg_temp.person('outsider')));
SELECT pg_temp.refused('someone asks to join a finished game, then answers about its host', 'outsider',
  format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''requested'');', :'played', pg_temp.person('outsider')) || pg_temp.answer('outsider'), :answered);
SELECT pg_temp.refused('someone never accepted in a game answers about its host', 'asker', pg_temp.answer('asker'), :answered);
SELECT pg_temp.works('a player of the game answers about its host', 'mate', pg_temp.answer('mate'), :answered);

SELECT pg_temp.finish();
ROLLBACK;
