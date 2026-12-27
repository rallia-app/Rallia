-- Whether someone is in a game is not told to people who only have its link.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','mate','invited','gone','outsider']) n;
CREATE TEMP TABLE game (id uuid DEFAULT gen_random_uuid());
INSERT INTO game DEFAULT VALUES;
GRANT SELECT ON game TO authenticated, anon, service_role;
INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, visible_in_groups, visible_in_communities, join_mode, format, location_type)
SELECT game.id, sport.id, current_date + 5, '10:00', '11:00', 'UTC', pg_temp.person('host'), 'private', false, false, 'direct', 'doubles', 'tbd'
  FROM game, sport WHERE sport.name = 'tennis';
INSERT INTO match_participant (match_id, player_id, status)
SELECT game.id, pg_temp.person(who), st::match_participant_status_enum
  FROM game, (VALUES ('mate','joined'), ('invited','pending'), ('gone','left')) v(who, st);

CREATE FUNCTION pg_temp.asks(p_fn text, p_about text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT 1 WHERE public.%I((SELECT id FROM game), %L)', p_fn, pg_temp.person(p_about)) $$;

SELECT pg_temp.reads(who || ' learns who hosts a private game', who, pg_temp.asks('is_match_creator', 'host'), 0) FROM unnest(ARRAY['guest','outsider','gone']) who;
SELECT pg_temp.reads(who || ' learns that ' || about || ' is in a private game', who, pg_temp.asks('is_match_participant', about), 0)
  FROM unnest(ARRAY['guest','outsider','gone']) who CROSS JOIN unnest(ARRAY['host','mate','invited']) about;

SELECT pg_temp.reads('the host is known as the host', 'host', pg_temp.asks('is_match_creator', 'host'), 1);
SELECT pg_temp.reads(who || ' is known as part of the game', who, pg_temp.asks('is_match_participant', who), 1) FROM unnest(ARRAY['host','mate','invited']) who;
SELECT pg_temp.reads('the server asks about anyone', 'server', pg_temp.asks(fn, about), 1)
  FROM (VALUES ('is_match_creator','host'), ('is_match_participant','mate')) c(fn, about);
SELECT pg_temp.reads(who || ' opens the game', who, 'SELECT 1 FROM match WHERE id = (SELECT id FROM game)', n)
  FROM (VALUES ('host',1),('mate',1),('invited',1),('gone',0),('outsider',0),('guest',0)) c(who, n);

SELECT pg_temp.refused(who || ' takes a place in a private game with its id', who,
  format('INSERT INTO match_participant (match_id, player_id, status) VALUES ((SELECT id FROM game), %L, %L)', pg_temp.person(who), st),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = (SELECT id FROM game) AND player_id = %L)', pg_temp.person(who)))
  FROM (VALUES ('outsider','joined'), ('outsider','requested'), ('outsider','waitlisted')) c(who, st);

SELECT pg_temp.finish();
ROLLBACK;
