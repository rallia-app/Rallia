-- Someone you blocked, or who blocked you, cannot follow your private games
-- through a community or a group you are both in, nor bring you into one.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','blocked','blocker','member','newcomer','avoided']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set club c1000000-0000-4000-8000-000000000001
\set crew c1000000-0000-4000-8000-000000000002
\set mine c1000000-0000-4000-8000-000000000003
\set clubchat c2000000-0000-4000-8000-000000000001
\set crewchat c2000000-0000-4000-8000-000000000002
\set game c3000000-0000-4000-8000-000000000001
\set open c3000000-0000-4000-8000-000000000002
INSERT INTO player_block (player_id, blocked_player_id)
VALUES (pg_temp.person('host'), pg_temp.person('blocked')), (pg_temp.person('blocker'), pg_temp.person('host')),
       (pg_temp.person('avoided'), pg_temp.person('blocked'));
INSERT INTO conversation (id, conversation_type, created_by, title)
VALUES (:'clubchat', 'group', pg_temp.person('blocked'), 'Club'), (:'crewchat', 'group', pg_temp.person('blocked'), 'Crew');
-- "mine" is a private community the blocked person starts alone.
INSERT INTO network (id, name, network_type_id, created_by, is_private, sport_id, conversation_id)
SELECT v.id::uuid, v.name, nt.id, pg_temp.person('blocked'), true, :'sport', v.chat::uuid
  FROM (VALUES (:'club', 'Club', 'community', :'clubchat'), (:'crew', 'Crew', 'player_group', :'crewchat'), (:'mine', 'Mine', 'community', NULL)) v(id, name, type, chat)
  JOIN network_type nt ON nt.name = v.type;
INSERT INTO network_member (network_id, player_id, status, role)
SELECT n.id, p.id, 'active', CASE WHEN p.name = 'blocked' THEN 'moderator' ELSE 'member' END::network_member_role_enum
  FROM network n, person p WHERE (n.id IN (:'club', :'crew') AND p.name IN ('host','blocked','blocker','member')) OR (n.id = :'mine' AND p.name = 'blocked')
ON CONFLICT (network_id, player_id) DO NOTHING;

-- Bringing someone in --------------------------------------------------------------------------
CREATE FUNCTION pg_temp.add(p_net text, p_by text, p_who text, p_how text) RETURNS text LANGUAGE sql AS $$
  SELECT CASE p_how
    WHEN 'refer' THEN format('SELECT refer_player_to_community(%L, %L, %L)', p_net, pg_temp.person(p_who), pg_temp.person(p_by))
    WHEN 'again' THEN format('UPDATE network_member SET status = ''active'', role = ''member'', joined_at = now(), added_by = %L, request_type = ''direct_add'' WHERE network_id = %L AND player_id = %L', pg_temp.person(p_by), p_net, pg_temp.person(p_who))
    ELSE format('INSERT INTO network_member (network_id, player_id, role, added_by, status, joined_at) VALUES (%L, %L, ''member'', %L, ''active'', now())
                 ON CONFLICT (network_id, player_id) DO UPDATE SET role = EXCLUDED.role, added_by = EXCLUDED.added_by, status = EXCLUDED.status, joined_at = EXCLUDED.joined_at', p_net, pg_temp.person(p_who), pg_temp.person(p_by)) END $$;
CREATE FUNCTION pg_temp.row_as(p_net text, p_who text, p_status text, p_type text DEFAULT 'direct_add') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO network_member (network_id, player_id, status, request_type) VALUES (%L, %L, %L, %L) ON CONFLICT (network_id, player_id) DO UPDATE SET status = EXCLUDED.status, request_type = EXCLUDED.request_type', p_net, pg_temp.person(p_who), p_status, p_type) $$;
CREATE FUNCTION pg_temp.in_net(p_net text, p_who text, p_status text DEFAULT 'active') RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM network_member WHERE network_id = %L AND player_id = %L AND status::text = %L)', p_net, pg_temp.person(p_who), p_status) $$;

SELECT pg_temp.refused('someone adds ' || w || ' to their private community', 'blocked', pg_temp.add(:'mine', 'blocked', w, 'add'), pg_temp.in_net(:'mine', w)) FROM unnest(ARRAY['host','avoided']) w;
SELECT pg_temp.refused('someone brings back a person who had left and blocked them', 'blocked', pg_temp.add(:'mine', 'blocked', 'host', h), pg_temp.in_net(:'mine', 'host'), pg_temp.row_as(:'mine', 'host', 'removed')) FROM unnest(ARRAY['again','add']) h;
SELECT pg_temp.refused('someone suggests a person who blocked them', 'blocked', pg_temp.add(:'mine', 'blocked', 'host', 'refer'), pg_temp.in_net(:'mine', 'host', 'pending'));
SELECT pg_temp.refused('someone accepts the suggestion of a person who blocked them', 'blocked', pg_temp.add(:'mine', 'blocked', 'host', 'again'), pg_temp.in_net(:'mine', 'host'), pg_temp.row_as(:'mine', 'host', 'pending', 'member_referral'));
SELECT pg_temp.refused('someone adds to a group a person who blocked them', 'member', pg_temp.add(:'crew', 'member', 'avoided', 'add'), pg_temp.in_net(:'crew', 'avoided'),
  format('INSERT INTO player_block (player_id, blocked_player_id) VALUES (%L, %L)', pg_temp.person('avoided'), pg_temp.person('member')));
SELECT pg_temp.works('someone adds a player to their community', 'blocked', pg_temp.add(:'mine', 'blocked', 'newcomer', 'add'), pg_temp.in_net(:'mine', 'newcomer'));
SELECT pg_temp.works('someone brings a player back', 'blocked', pg_temp.add(:'mine', 'blocked', 'newcomer', h), pg_temp.in_net(:'mine', 'newcomer'), pg_temp.row_as(:'mine', 'newcomer', 'removed')) FROM unnest(ARRAY['again','add']) h;
SELECT pg_temp.works('someone suggests a player', 'blocked', pg_temp.add(:'mine', 'blocked', 'newcomer', 'refer'), pg_temp.in_net(:'mine', 'newcomer', 'pending'));
SELECT pg_temp.works('someone accepts a player who asked to join', 'blocked', pg_temp.add(:'mine', 'blocked', w, 'again'), pg_temp.in_net(:'mine', w), pg_temp.row_as(:'mine', w, 'pending', 'join_request')) FROM unnest(ARRAY['newcomer','host']) w;
SELECT pg_temp.works('a group member adds a player', 'member', pg_temp.add(:'crew', 'member', 'newcomer', 'add'), pg_temp.in_net(:'crew', 'newcomer'));
SELECT pg_temp.works('someone leaves a community of a person they blocked', 'host', format('UPDATE network_member SET status = ''removed'' WHERE network_id = %L AND player_id = %L', :'club', pg_temp.person('host')), pg_temp.in_net(:'club', 'host', 'removed'));

-- Both already in the same community and group -----------------------------------------------------
INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type, location_name)
VALUES (:'game', :'sport', current_date + 3, '18:00', '19:00', 'America/Toronto', pg_temp.person('host'), 'private', 'direct', 'singles', 'custom', 'Quiet court');
CREATE FUNCTION pg_temp.card(p_game text, p_chat text) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM message WHERE conversation_id = %L AND message_type = ''match_share'' AND metadata ->> ''match_id'' = %L', p_chat, p_game) $$;

SELECT pg_temp.reads(who || ' reads the private game', who, format('SELECT 1 FROM match WHERE id = %L', :'game'), 0) FROM unnest(ARRAY['blocked','blocker','newcomer','guest']) who;
SELECT pg_temp.reads(who || ' reads who plays in the private game', who, format('SELECT 1 FROM match_participant WHERE match_id = %L', :'game'), 0) FROM unnest(ARRAY['blocked','blocker','newcomer','guest']) who;
SELECT pg_temp.reads(who || ' reads the card of the private game in the ' || c.name || ' chat', who, pg_temp.card(:'game', c.id), 0) FROM unnest(ARRAY['blocked','blocker']) who, (VALUES ('community', :'clubchat'), ('group', :'crewchat')) c(name, id);
SELECT pg_temp.reads(who || ' reads the card in the list of chats', who, format('SELECT 1 FROM %s WHERE last_message_content LIKE ''%%Quiet court%%''', f), 0)
  FROM unnest(ARRAY['blocked','blocker']) who, LATERAL (VALUES (format('get_player_conversations_optimized(%L)', pg_temp.person(who))), (format('get_player_conversations_filtered(%L)', pg_temp.person(who)))) l(f);
SELECT pg_temp.reads(who || ' still has both chats in the list', who, format('SELECT 1 FROM %s WHERE id IN (%L, %L) AND unread_count = 0', f, :'clubchat', :'crewchat'), 2)
  FROM unnest(ARRAY['blocked','blocker']) who, LATERAL (VALUES (format('get_player_conversations_optimized(%L)', pg_temp.person(who))), (format('get_player_conversations_filtered(%L)', pg_temp.person(who)))) l(f);
SELECT pg_temp.reads(who || ' gets an unread count for a card they cannot open', who, format('SELECT 1 WHERE get_total_unread_count(%1$L) + get_unread_conversations_count(%1$L) > 0', pg_temp.person(who)), 0) FROM unnest(ARRAY['blocked','blocker']) who;
CREATE FUNCTION pg_temp.badge(p_who text, p_sport text, p_want int) RETURNS text LANGUAGE sql AS $$ SELECT format(
  'SELECT 1 WHERE get_unread_conversations_count_for_sport(%1$L, %2$L) = %3$L AND (SELECT count(*) FROM get_player_conversations_filtered(%1$L, ''unread'', '''', 500, 0, %2$L)) = %3$L', pg_temp.person(p_who), p_sport, p_want) $$;
SELECT pg_temp.reads('the chat badge and the Unread filter both skip the card for ' || who || ', ' || s.name, who, pg_temp.badge(who, s.id, 0), 1) FROM unnest(ARRAY['blocked','blocker']) who, (VALUES ('tennis', :'sport'), ('every sport', NULL)) s(name, id);
SELECT pg_temp.reads('the chat badge and the Unread filter both count the card for the other members, ' || s.name, 'member', pg_temp.badge('member', s.id, 2), 1) FROM (VALUES ('tennis', :'sport'), ('every sport', NULL)) s(name, id);
CREATE FUNCTION pg_temp.new_game(p_visibility text) RETURNS text LANGUAGE sql AS $$ SELECT format(
  'INSERT INTO match (sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type, location_name)
   SELECT id, current_date + 4, ''18:00'', ''19:00'', ''America/Toronto'', %L, %L, ''direct'', ''singles'', ''custom'', ''Live court'' FROM sport WHERE name = ''tennis''', pg_temp.person('host'), p_visibility) $$;
\set live 'EXISTS (SELECT 1 FROM realtime.messages WHERE payload::text LIKE ''%Live court%'')'
SELECT pg_temp.refused('the card of a private game is sent live to a chat with someone blocked', 'host', pg_temp.new_game('private'), :'live');

SELECT pg_temp.works('the card of a private game is sent live when nobody in the chat is blocked', 'host', pg_temp.new_game('private'), :'live', 'DELETE FROM player_block');
SELECT pg_temp.works('the card of a public game is sent live', 'host', pg_temp.new_game('public'), :'live');
SELECT pg_temp.reads('the other members read the private game', 'member', format('SELECT 1 FROM match WHERE id = %L', :'game'), 1);
SELECT pg_temp.reads('the other members read who plays', 'member', format('SELECT 1 FROM match_participant WHERE match_id = %L', :'game'), 1);
SELECT pg_temp.reads(who || ' reads the card in the ' || c.name || ' chat', who, pg_temp.card(:'game', c.id), 1) FROM unnest(ARRAY['host','member']) who, (VALUES ('community', :'clubchat'), ('group', :'crewchat')) c(name, id);
SELECT pg_temp.reads('the other members see the card in the list of chats', 'member', format('SELECT 1 FROM get_player_conversations_optimized(%L) WHERE last_message_content LIKE ''%%Quiet court%%'' AND unread_count = 1', pg_temp.person('member')), 2);
SELECT pg_temp.reads('someone reads the card once the game is public', 'blocked', pg_temp.card(:'game', :'clubchat'), 1, format('UPDATE match SET visibility = ''public'' WHERE id = %L', :'game'));
SELECT pg_temp.reads('two people already in the same private game both keep it', 'blocked', format('SELECT 1 FROM match WHERE id = %L', :'game'), 1,
  format('DELETE FROM player_block; INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''joined''); INSERT INTO player_block (player_id, blocked_player_id) VALUES (%L, %2$L)', :'game', pg_temp.person('blocked'), pg_temp.person('host')));
SELECT pg_temp.reads('a chat stays readable when a card carries a wrong game number', 'member', format('SELECT 1 FROM message WHERE conversation_id = %L', :'clubchat'), 2,
  format('INSERT INTO message (conversation_id, sender_id, content, message_type, metadata) VALUES (%L, %L, ''x'', ''match_share'', ''{"kind":"match_share","match_id":"nope"}'')', :'clubchat', pg_temp.person('member')));

SELECT pg_temp.finish();
ROLLBACK;
