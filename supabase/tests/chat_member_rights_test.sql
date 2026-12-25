-- Who may put someone in a chat, and what a sent message may still change.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['ann','bob','carl','dina','eve','organizer']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set direct f1000000-0000-4000-8000-000000000001
\set team f1000000-0000-4000-8000-000000000002
\set fresh f1000000-0000-4000-8000-000000000003
\set game f3000000-0000-4000-8000-000000000001
\set cup f4000000-0000-4000-8000-000000000001
\set msg f5000000-0000-4000-8000-000000000001

-- Ann and Bob talk in private; Ann, Bob and Carl share a group chat.
INSERT INTO conversation (id, conversation_type, created_by, title) VALUES
  (:'direct', 'direct', pg_temp.person('ann'), NULL), (:'team', 'group', pg_temp.person('ann'), 'Team');
INSERT INTO conversation_participant (conversation_id, player_id)
SELECT c.id::uuid, p.id FROM person p, (VALUES (:'direct', 'ann,bob'), (:'team', 'ann,bob,carl')) c(id, names)
 WHERE p.name = ANY (string_to_array(c.names, ','));
INSERT INTO message (id, conversation_id, sender_id, content) VALUES (:'msg', :'direct', pg_temp.person('ann'), 'hello');
INSERT INTO match (id, sport_id, match_date, start_time, end_time, created_by, visibility, join_mode, format, location_type)
VALUES (:'game', :'sport', current_date + 5, '10:00', '11:00', pg_temp.person('ann'), 'public', 'direct', 'doubles', 'tbd');
INSERT INTO match_participant (match_id, player_id, status) VALUES (:'game', pg_temp.person('bob'), 'joined');
INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id)
VALUES (:'cup', 'Chat Cup', :'sport', 8, now() + interval '20 days', now() + interval '30 days', pg_temp.person('organizer'));
INSERT INTO network (id, name, network_type_id, created_by, is_private)
SELECT ('f2000000-0000-4000-8000-00000000000' || row_number() OVER (ORDER BY nt.name))::uuid, 'Net ' || nt.name, nt.id, pg_temp.person('ann'), true
  FROM network_type nt WHERE nt.name IN ('player_group', 'community');

CREATE FUNCTION pg_temp.add(p_conversation text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO conversation_participant (conversation_id, player_id) VALUES (%L, %L)', p_conversation, pg_temp.person(p_who)) $$;
CREATE FUNCTION pg_temp.inside(p_conversation text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM conversation_participant WHERE conversation_id = %L AND player_id = %L)', p_conversation, pg_temp.person(p_who)) $$;
CREATE TEMP TABLE chat AS
  SELECT 'a private chat' AS kind, :'direct'::uuid AS id UNION ALL SELECT 'a group chat', :'team'
  UNION ALL SELECT 'a game chat', id FROM conversation WHERE match_id = :'game'
  UNION ALL SELECT 'a tournament chat', id FROM conversation WHERE tournament_id = :'cup'
  UNION ALL SELECT 'a ' || replace(nt.name, 'player_', '') || ' space chat', n.conversation_id FROM network n JOIN network_type nt ON nt.id = n.network_type_id WHERE n.name LIKE 'Net %';
DO $$ BEGIN ASSERT (SELECT count(*) = 6 AND bool_and(id IS NOT NULL) FROM chat), 'test chats missing'; END $$;

-- Getting in ------------------------------------------------------------------
SELECT pg_temp.refused('someone adds themselves to ' || kind, 'eve', pg_temp.add(id::text, 'eve'), pg_temp.inside(id::text, 'eve')) FROM chat ORDER BY kind;
SELECT pg_temp.refused('an outsider adds someone else to ' || kind, 'eve', pg_temp.add(id::text, 'dina'), pg_temp.inside(id::text, 'dina')) FROM chat ORDER BY kind;
SELECT pg_temp.refused(who || ' adds a third person to a private chat', who, pg_temp.add(:'direct', 'eve'), pg_temp.inside(:'direct', 'eve')) FROM unnest(ARRAY['ann','bob']) who;
SELECT pg_temp.refused('a player adds a friend to the game chat', 'bob', pg_temp.add(id::text, 'eve'), pg_temp.inside(id::text, 'eve')) FROM chat WHERE kind = 'a game chat';
SELECT pg_temp.works('someone in the game comes back to its chat', 'bob', pg_temp.add(id::text, 'bob'), pg_temp.inside(id::text, 'bob'),
  format('DELETE FROM conversation_participant WHERE conversation_id = %L AND player_id = %L', id, pg_temp.person('bob'))) FROM chat WHERE kind = 'a game chat';
SELECT pg_temp.refused('the host adds a non-player to the game chat', 'ann', pg_temp.add(id::text, 'eve'), pg_temp.inside(id::text, 'eve')) FROM chat WHERE kind = 'a game chat';
SELECT pg_temp.refused('an entrant adds a friend to the tournament chat', 'bob', pg_temp.add(id::text, 'eve'), pg_temp.inside(id::text, 'eve'), pg_temp.add(id::text, 'bob')) FROM chat WHERE kind = 'a tournament chat';
SELECT pg_temp.refused('a member moves their seat into another chat', 'carl',
  format('UPDATE conversation_participant SET conversation_id = %L WHERE player_id = %L AND conversation_id = %L', :'direct', pg_temp.person('carl'), :'team'), pg_temp.inside(:'direct', 'carl'));
SELECT pg_temp.refused('someone uses the add-members screen on a chat turned into a group', 'bob',
  format('UPDATE conversation SET conversation_type = ''group'' WHERE id = %L', :'direct'),
  format('(SELECT conversation_type = ''group'' FROM conversation WHERE id = %L)', :'direct'));
SELECT pg_temp.refused('the creator turns a private chat into a group chat', 'ann',
  format('UPDATE conversation SET conversation_type = ''group'' WHERE id = %L', :'direct'),
  format('(SELECT conversation_type = ''group'' FROM conversation WHERE id = %L)', :'direct'));
SELECT pg_temp.refused('the creator attaches a chat to a game', 'ann',
  format('UPDATE conversation SET match_id = %L WHERE id = %L', :'game', :'team'),
  format('(SELECT match_id IS NOT NULL FROM conversation WHERE id = %L)', :'team'),
  format('DELETE FROM conversation WHERE match_id = %L', :'game'));

-- Creating a chat -------------------------------------------------------------
CREATE FUNCTION pg_temp.open_chat(p_by text, p_type text, p_cols text DEFAULT '', p_vals text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO conversation (id, conversation_type, created_by%s) VALUES (''f1000000-0000-4000-8000-000000000003'', %L, %L%s)', p_cols, p_type, pg_temp.person(p_by), p_vals) $$;
\set exists '''EXISTS (SELECT 1 FROM conversation WHERE id = ''''f1000000-0000-4000-8000-000000000003'''')'''
SELECT pg_temp.refused('someone opens a chat in another person''s name', 'eve', pg_temp.open_chat('ann', 'direct'), :exists);
SELECT pg_temp.refused('someone opens an official ' || kind || ' chat', 'eve', pg_temp.open_chat('eve', kind), :exists)
  FROM unnest(ARRAY['announcement','tournament','community','match','player_group']) kind;
SELECT pg_temp.refused('someone takes the chat of a game', 'eve', pg_temp.open_chat('eve', 'match', ', match_id', format(', %L', :'game')), :exists,
  format('DELETE FROM conversation WHERE match_id = %L', :'game'));
SELECT pg_temp.refused('someone attaches their group chat to a tournament', 'eve', pg_temp.open_chat('eve', 'group', ', tournament_id', format(', %L', :'cup')), :exists,
  format('DELETE FROM conversation WHERE tournament_id = %L', :'cup'));
SELECT pg_temp.works('a direct chat starts with both people', 'eve',
  pg_temp.open_chat('eve', 'direct') || format('; INSERT INTO conversation_participant (conversation_id, player_id) VALUES (%1$L, %2$L), (%1$L, %3$L)', :'fresh', pg_temp.person('eve'), pg_temp.person('dina')),
  pg_temp.inside(:'fresh', 'eve') || ' AND ' || pg_temp.inside(:'fresh', 'dina'));
SELECT pg_temp.refused('a new direct chat takes three people', 'eve',
  pg_temp.open_chat('eve', 'direct') || format('; INSERT INTO conversation_participant (conversation_id, player_id) VALUES (%1$L, %2$L), (%1$L, %3$L), (%1$L, %4$L)', :'fresh', pg_temp.person('eve'), pg_temp.person('dina'), pg_temp.person('carl')),
  format('(SELECT count(*) > 2 FROM conversation_participant WHERE conversation_id = %L)', :'fresh'));
SELECT pg_temp.works('a group chat starts with its members', 'eve',
  concat_ws(';', pg_temp.open_chat('eve', 'group', ', title', ', ''Friends'''), pg_temp.add(:'fresh', 'eve'), pg_temp.add(:'fresh', 'dina'), pg_temp.add(:'fresh', 'carl')),
  format('(SELECT count(*) = 3 FROM conversation_participant WHERE conversation_id = %L)', :'fresh'));
SELECT pg_temp.works('a member adds someone to a group chat', 'carl', pg_temp.add(:'team', 'dina'), pg_temp.inside(:'team', 'dina'));

-- Living in it ----------------------------------------------------------------
SELECT pg_temp.works('a member mutes, pins, archives and reads', 'carl',
  format('UPDATE conversation_participant SET is_muted = true, is_pinned = true, pinned_at = now(), is_archived = true, archived_at = now(), last_read_at = now() WHERE conversation_id = %L AND player_id = %L', :'team', pg_temp.person('carl')),
  format('(SELECT is_muted AND is_pinned AND is_archived AND last_read_at IS NOT NULL FROM conversation_participant WHERE conversation_id = %L AND player_id = %L)', :'team', pg_temp.person('carl')));
SELECT pg_temp.works('a member leaves', 'carl',
  format('DELETE FROM conversation_participant WHERE conversation_id = %L AND player_id = %L', :'team', pg_temp.person('carl')), 'NOT ' || pg_temp.inside(:'team', 'carl'));
SELECT pg_temp.refused('someone who left comes back alone', 'carl', pg_temp.add(:'team', 'carl'), pg_temp.inside(:'team', 'carl'),
  format('DELETE FROM conversation_participant WHERE conversation_id = %L AND player_id = %L', :'team', pg_temp.person('carl')));
SELECT pg_temp.works('the creator renames a group chat', 'ann',
  format('UPDATE conversation SET title = ''New name'', picture_url = ''https://example.test/p.png'' WHERE id = %L', :'team'),
  format('(SELECT title = ''New name'' FROM conversation WHERE id = %L)', :'team'));
SELECT pg_temp.works('joining a game opens its chat', 'carl',
  format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''joined'')', :'game', pg_temp.person('carl')), pg_temp.inside(id::text, 'carl')) FROM chat WHERE kind = 'a game chat';
SELECT pg_temp.works('an added community member gets its chat', 'ann',
  format('INSERT INTO network_member (network_id, player_id, status, role) VALUES (%L, %L, ''active'', ''member'')', (SELECT id FROM network WHERE conversation_id = chat.id), pg_temp.person('dina')), pg_temp.inside(id::text, 'dina'))
  FROM chat WHERE kind LIKE '% space chat' ORDER BY kind;
-- The members screen adds to the chat first, then to the group.
SELECT pg_temp.works('a moderator adds someone to the group chat of their group', 'ann', pg_temp.add(id::text, 'dina'), pg_temp.inside(id::text, 'dina')) FROM chat WHERE kind LIKE '% space chat' ORDER BY kind;
SELECT pg_temp.refused('a plain member adds an outsider to the chat of a group', 'bob', pg_temp.add(id::text, 'eve'), pg_temp.inside(id::text, 'eve'),
  format('INSERT INTO network_member (network_id, player_id, status, role) VALUES (%L, %L, ''active'', ''member'')', (SELECT id FROM network WHERE conversation_id = chat.id), pg_temp.person('bob')))
  FROM chat WHERE kind LIKE '% space chat' ORDER BY kind;
SELECT pg_temp.works('the server adds someone', 'server', pg_temp.add(id::text, 'eve'), pg_temp.inside(id::text, 'eve')) FROM chat WHERE kind = 'a tournament chat';

-- Messages --------------------------------------------------------------------
SELECT pg_temp.refused('a sender moves their message into another chat', 'ann',
  format('UPDATE message SET conversation_id = %L WHERE id = %L', id, :'msg'), format('(SELECT conversation_id = %L FROM message WHERE id = %L)', id, :'msg'))
  FROM chat WHERE kind IN ('a group chat', 'a tournament chat') ORDER BY kind;
SELECT pg_temp.refused('a sender signs their message as someone else', 'ann',
  format('UPDATE message SET sender_id = %L WHERE id = %L', pg_temp.person('bob'), :'msg'), format('(SELECT sender_id <> %L FROM message WHERE id = %L)', pg_temp.person('ann'), :'msg'));
SELECT pg_temp.refused('a sender backdates their message', 'ann',
  format('UPDATE message SET created_at = now() - interval ''1 year'' WHERE id = %L', :'msg'), format('(SELECT created_at < now() - interval ''1 day'' FROM message WHERE id = %L)', :'msg'));
SELECT pg_temp.works('a sender edits their message', 'ann',
  format('UPDATE message SET content = ''hello again'', is_edited = true, edited_at = now() WHERE id = %L', :'msg'), format('(SELECT content = ''hello again'' AND is_edited FROM message WHERE id = %L)', :'msg'));
SELECT pg_temp.works('a sender deletes their message', 'ann',
  format('UPDATE message SET deleted_at = now(), content = '''' WHERE id = %L', :'msg'), format('(SELECT deleted_at IS NOT NULL FROM message WHERE id = %L)', :'msg'));

SELECT pg_temp.finish();
ROLLBACK;
