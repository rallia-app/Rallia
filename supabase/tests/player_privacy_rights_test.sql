-- What a stranger, or anyone signed in, can work out about a player: home, free hours, chats.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['near','far','friend','stranger']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set court b1000000-0000-4000-8000-000000000001
\set chat b2000000-0000-4000-8000-000000000001
\set channel b2000000-0000-4000-8000-000000000002
-- near and far live 500 m apart, at the same rounded point; the others live next to the court.
UPDATE player SET max_travel_distance = 25, latitude = v.lat, longitude = v.lng
  FROM (VALUES ('near', 45.5251, -73.5549), ('far', 45.5299, -73.5549), ('friend', 45.4900, -73.5500), ('stranger', 45.4900, -73.5500)) v(who, lat, lng)
 WHERE player.id = pg_temp.person(v.who);
INSERT INTO player_sport (player_id, sport_id, is_active, preferred_match_type, preferred_match_duration)
SELECT id, :'sport', true, 'casual', '60' FROM person
ON CONFLICT (player_id, sport_id) DO UPDATE SET preferred_match_type = 'casual', preferred_match_duration = '60';
INSERT INTO player_availability (player_id, day, hour_of_day) SELECT id, d, 18 FROM person, unnest(enum_range(NULL::day_enum)) d ON CONFLICT DO NOTHING;
INSERT INTO organization (id, owner_id, name, nature, slug, email)
VALUES ('b3000000-0000-4000-8000-000000000001', pg_temp.person('friend'), 'Privacy club', 'private', 'privacy-club-test', 'a@example.test');
INSERT INTO facility (id, organization_id, name, slug, address, city, latitude, longitude, is_active, timezone)
VALUES (:'court', 'b3000000-0000-4000-8000-000000000001', 'Privacy court', 'privacy-court-test', '1 rue Test', 'Montreal', 45.4900, -73.5500, true, 'America/Toronto');
UPDATE facility SET location = extensions.ST_SetSRID(extensions.ST_MakePoint(-73.55, 45.49), 4326)::extensions.geography WHERE id = :'court';
INSERT INTO player_favorite_facility (player_id, facility_id, sport_id) SELECT id, :'court', :'sport' FROM person;
INSERT INTO conversation (id, conversation_type, created_by) VALUES (:'chat', 'group', pg_temp.person('friend')), (:'channel', 'announcement', pg_temp.person('friend'));
INSERT INTO conversation_participant (conversation_id, player_id)
SELECT :'chat'::uuid, pg_temp.person(w) FROM unnest(ARRAY['near','far','friend']) w UNION ALL SELECT :'channel'::uuid, id FROM person ON CONFLICT DO NOTHING;
CREATE FUNCTION pg_temp.both() RETURNS text LANGUAGE sql AS $$ SELECT format('(%L, %L)', pg_temp.person('near'), pg_temp.person('far')) $$;

-- Same answer for the two homes: count how many different answers come back.
CREATE FUNCTION pg_temp.answers(p_query text) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT set_config(''test.n'', (SELECT count(*) || ''/'' || count(DISTINCT v) FROM (%s) q(v))::text, true)', p_query) $$;
\set differs 'current_setting(''test.n'', true) IS DISTINCT FROM ''2/1'''
SELECT pg_temp.refused('suggested opponents tell two homes of the same area apart', 'stranger', pg_temp.answers(
  format('SELECT facility_affinity FROM get_match_suggestions_scored(%L, %L) WHERE opponent_id IN %s', pg_temp.person('stranger'), :'sport', pg_temp.both())), :'differs');
SELECT pg_temp.refused('the home feed tells two homes of the same area apart', 'stranger', pg_temp.answers(
  format('SELECT facility_affinity FROM get_just_for_you(%L, %L, 45.49, -73.55, 25, NULL, 20, true) WHERE kind = ''suggestion'' AND (suggestion_payload::text ~ %L OR suggestion_payload::text ~ %L)',
         pg_temp.person('stranger'), :'sport', pg_temp.person('near'), pg_temp.person('far'))), :'differs');
SELECT pg_temp.refused('games to join tell two homes of the same area apart', 'stranger', pg_temp.answers(
  format('SELECT s.facility_affinity FROM get_upcoming_matches_scored(%L, %L, 45.49, -73.55, 25) s JOIN match m ON m.id = s.match_id WHERE m.created_by IN %s', pg_temp.person('stranger'), :'sport', pg_temp.both())), :'differs',
  format('INSERT INTO match (sport_id, match_date, start_time, end_time, timezone, created_by, visibility, format, location_type, facility_id)
          SELECT %L, current_date + 3, ''18:00'', ''19:00'', ''America/Toronto'', id, ''public'', ''singles'', ''facility'', %L FROM person WHERE name IN (''near'', ''far'')', :'sport', :'court'));

-- Free hours of named players -------------------------------------------------------------
SELECT pg_temp.reads(who || ' asks for the players free around a point', who, format('SELECT 1 FROM get_match_suggestions_anon(%L, 45.49, -73.55)', :'sport'), 0) FROM unnest(ARRAY['guest','stranger']) who;
SELECT pg_temp.reads('a player with an account still gets suggested opponents', 'stranger', format('SELECT 1 FROM get_match_suggestions_scored(%L, %L) WHERE opponent_id IN %s', pg_temp.person('stranger'), :'sport', pg_temp.both()), 2);

-- Shared times ------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.times(VARIADIC p_who text[]) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT DISTINCT distance_km FROM match_organizer_options(%L::uuid[], (SELECT id FROM sport WHERE name = ''tennis'')) WHERE facility_id = %L', (SELECT array_agg(pg_temp.person(w)) FROM unnest(p_who) w), 'b1000000-0000-4000-8000-000000000001') $$;
SELECT pg_temp.reads(format('%s asks for shared times with %s', who, w), who, pg_temp.times(who, w), 0) FROM (VALUES ('stranger','near'),('stranger','friend')) x(who, w);
SELECT pg_temp.reads('someone asks for the shared times of two others they do not talk to', 'stranger', pg_temp.times('near','far'), 0);
SELECT pg_temp.reads('a guest asks for shared times', 'guest', pg_temp.times('near','far'), 0);
SELECT pg_temp.reads('people of one chat get shared times', 'friend', pg_temp.times('friend', w), 1) FROM unnest(ARRAY['near','far']) w;
SELECT pg_temp.reads('a group of one chat gets shared times', 'near', pg_temp.times('friend','near','far'), 1);
SELECT pg_temp.reads('the server gets shared times', 'server', pg_temp.times('near','stranger'), 1);
SELECT pg_temp.refused('shared times tell two homes of the same area apart', 'friend', pg_temp.answers(pg_temp.times('friend','near') || ' UNION ALL ' || pg_temp.times('friend','far')), :'differs');

-- Chat numbers ------------------------------------------------------------------------------
SELECT pg_temp.reads(who || ' asks for the chats of someone else', who, format('SELECT get_user_conversation_ids(%L)', pg_temp.person('near')), 0) FROM unnest(ARRAY['guest','stranger','friend']) who;
SELECT pg_temp.reads(who || ' asks whether someone is in a chat', who, format('SELECT 1 WHERE is_conversation_participant(%L, %L)', :'chat', pg_temp.person('near')), 0) FROM unnest(ARRAY['guest','stranger']) who;
SELECT pg_temp.reads('a player gets their own chats', 'near', format('SELECT 1 FROM get_user_conversation_ids(%L) c WHERE c = %L', pg_temp.person('near'), :'chat'), 1);
SELECT pg_temp.reads('a player opens their chat and sees who is in it', 'near', format('SELECT 1 FROM conversation c JOIN conversation_participant p ON p.conversation_id = c.id WHERE c.id = %L', :'chat'), 3);
SELECT pg_temp.reads('someone else opens that chat', 'stranger', format('SELECT 1 FROM conversation c JOIN conversation_participant p ON p.conversation_id = c.id WHERE c.id = %L', :'chat'), 0);
SELECT pg_temp.refused('someone adds themselves to that chat', 'stranger', format('INSERT INTO conversation_participant (conversation_id, player_id) VALUES (%L, %L)', :'chat', pg_temp.person('stranger')),
  format('EXISTS (SELECT 1 FROM conversation_participant WHERE conversation_id = %L AND player_id = %L)', :'chat', pg_temp.person('stranger')));

SELECT pg_temp.finish();
ROLLBACK;
