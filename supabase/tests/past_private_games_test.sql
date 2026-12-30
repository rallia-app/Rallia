-- A finished private game is shown only to the people who played it.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','mate','third','fourth','gone','invited','outsider','organizer','staff','neighbour']) n;
INSERT INTO admin (id, role) SELECT pg_temp.person('staff'), 'super_admin';

-- Fixtures are written without the game notifications and event propagation.
SET LOCAL session_replication_role = replica;

CREATE TEMP TABLE game (key text PRIMARY KEY, id uuid NOT NULL DEFAULT gen_random_uuid(), result_id uuid NOT NULL DEFAULT gen_random_uuid(),
                        day date NOT NULL, visibility text, format text NOT NULL DEFAULT 'singles');
-- Newest first: private and public games alternate, then the event games.
INSERT INTO game (key, day, visibility, format)
SELECT k, date '2036-03-05' - 3 * (ord::int - 1), v, f
  FROM (VALUES (1,'private 1','private','singles'), (2,'public 1','public','singles'), (3,'private 2','private','doubles'),
               (4,'private 3','private','singles'), (5,'public 2','public','doubles'), (6,'private 4','private','singles'),
               (7,'public 3','public','singles'), (8,'unset','','singles'),
               (9,'public tournament','private','singles'), (10,'private tournament','private','singles'),
               (11,'community tournament','private','singles'),
               (12,'public league','private','singles'), (13,'private league','private','singles')) g(ord, k, v, f);

INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, visible_in_groups, visible_in_communities,
                   format, location_type, location_name, duration)
SELECT g.id, s.id, g.day, '10:00', '11:30', 'UTC', pg_temp.person('mate'), NULLIF(g.visibility, '')::match_visibility_enum, false, false,
       g.format::match_format_enum, 'custom', 'Secret court ' || g.key, '90'
  FROM game g, sport s WHERE s.name = 'tennis';
INSERT INTO match_participant (match_id, player_id, status, team_number, is_host)
SELECT g.id, pg_temp.person(w.who), 'joined', w.team, w.who = 'mate'
  FROM game g JOIN (VALUES ('host',1,'singles'), ('mate',2,'singles'), ('host',1,'doubles'), ('third',1,'doubles'), ('mate',2,'doubles'), ('fourth',2,'doubles')) w(who, team, f)
    ON w.f = g.format;
INSERT INTO match_participant (match_id, player_id, status)
SELECT g.id, pg_temp.person(w.who), w.st::match_participant_status_enum
  FROM game g, (VALUES ('gone','left'), ('invited','pending')) w(who, st) WHERE g.key = 'private 1';
INSERT INTO match_result (id, match_id, winning_team, team1_score, team2_score, is_verified, disputed)
SELECT result_id, id, 1, 2, 0, true, false FROM game;
INSERT INTO match_set (match_result_id, set_number, team1_score, team2_score)
SELECT result_id, n, 6, n FROM game, generate_series(1, 2) n;

-- 'private 4' is offered to the communities of its organizer, and 'neighbour' is in one.
UPDATE match SET visible_in_communities = true WHERE id = (SELECT id FROM game WHERE key = 'private 4');
CREATE TEMP TABLE club AS SELECT gen_random_uuid() AS id;
INSERT INTO network (id, name, network_type_id, created_by)
SELECT club.id, 'Community', t.id, pg_temp.person('mate') FROM club, network_type t WHERE t.name = 'community';
INSERT INTO network_member (network_id, player_id, status) SELECT club.id, pg_temp.person(who), 'active' FROM club, unnest(ARRAY['mate','neighbour']) who;

CREATE TEMP TABLE event (key text PRIMARY KEY, id uuid NOT NULL DEFAULT gen_random_uuid(), visibility text NOT NULL);
INSERT INTO event (key, visibility) VALUES ('public tournament','public'), ('private tournament','private'), ('community tournament','community'),
                                           ('public league','public'), ('private league','private');
INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, visibility)
SELECT e.id, e.key, s.id, 8, now(), now() + interval '30 days', pg_temp.person('organizer'), e.visibility::tournament_visibility
  FROM event e, sport s WHERE s.name = 'tennis' AND e.key LIKE '%tournament';
INSERT INTO tournament_matches (tournament_id, round_number, match_position, match_id)
SELECT e.id, 1, 1, g.id FROM event e JOIN game g USING (key) WHERE e.key LIKE '%tournament';
INSERT INTO leagues (id, name, sport_id, organizer_id, visibility)
SELECT e.id, e.key, s.id, pg_temp.person('organizer'), e.visibility::tournament_visibility
  FROM event e, sport s WHERE s.name = 'tennis' AND e.key LIKE '%league';
INSERT INTO seasons (id, league_id, name, start_date, end_date)
SELECT e.id, e.id, 'Season', current_date, current_date + 60 FROM event e WHERE e.key LIKE '%league';
INSERT INTO sessions (id, season_id, name, scheduled_at, timezone)
SELECT e.id, e.id, 'Week 1', now(), 'UTC' FROM event e WHERE e.key LIKE '%league';
INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, match_id)
SELECT e.id, ARRAY[pg_temp.person('host')], ARRAY[pg_temp.person('mate')], g.id FROM event e JOIN game g USING (key) WHERE e.key LIKE '%league';
SET LOCAL session_replication_role = origin;
GRANT SELECT ON game TO anon, authenticated, service_role;

-- What a person gets back, as one text.
CREATE FUNCTION pg_temp.gets(p_name text, p_as text, p_query text, p_expected text) RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.run_check(true, p_name, p_as,
    format('SELECT set_config(''test.got'', COALESCE((%s)::text, ''nothing''), true)', p_query),
    format('current_setting(''test.got'', true) = %L', p_expected), NULL) $$;
CREATE FUNCTION pg_temp.history(p_about text, p_limit int DEFAULT 50, p_offset int DEFAULT 0) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT string_agg(g.key, '', '' ORDER BY h.ord) FROM public.get_player_match_history(%L::uuid, NULL, %s, %s) WITH ORDINALITY
                 h(match_id, d, t, si, sn, su, f, pe, ln, tt, ri, wt, s1, s2, iv, cb, ps, st, ord) LEFT JOIN game g ON g.id = h.match_id',
                pg_temp.person(p_about), p_limit, p_offset) $$;

\set everything '''private 1, public 1, private 2, private 3, public 2, private 4, public 3, unset, public tournament, private tournament, community tournament, public league, private league'''
\set open_games '''public 1, public 2, public 3, public tournament, public league'''

-- The past games on a profile ------------------------------------------------
SELECT pg_temp.gets(who || ' opens the past games of ' || about, who, pg_temp.history(about), :everything)
  FROM (VALUES ('host','host'), ('mate','mate'), ('host','mate'), ('mate','host')) c(who, about);
SELECT pg_temp.gets(who || ' opens the past games of the host', who, pg_temp.history('host'), :open_games)
  FROM unnest(ARRAY['outsider','gone','invited','organizer','staff','neighbour','server']) who;
SELECT pg_temp.gets(who || ' opens the past games of the host, and sees the one they shared', who, pg_temp.history('host'),
                    'public 1, private 2, public 2, public 3, public tournament, public league')
  FROM unnest(ARRAY['third','fourth']) who;
SELECT pg_temp.refused('a guest opens the past games of the host', 'guest',
  format('SELECT set_config(''test.got'', count(*)::text, true) FROM public.get_player_match_history(%L::uuid)', pg_temp.person('host')),
  'COALESCE(NULLIF(current_setting(''test.got'', true), ''''), ''0'')::int > 0');

-- Pages stay full ------------------------------------------------------------
SELECT pg_temp.gets('outsider page at ' || o, 'outsider', pg_temp.history('host', 2, o), expected)
  FROM (VALUES (0, 'public 1, public 2'), (2, 'public 3, public tournament'), (4, 'public league'), (5, 'nothing')) p(o, expected);

-- A public game keeps its full card for an outsider --------------------------
SELECT pg_temp.gets(k || ' keeps its place, score, players and sets', 'outsider',
  format('SELECT concat_ws(''|'', location_name, team1_score, team2_score, winning_team, target_team_number, match_date, jsonb_array_length(participants), jsonb_array_length(sets))
            FROM public.get_player_match_history(%L::uuid, NULL, 50) WHERE match_id = %L', pg_temp.person('host'), (SELECT id FROM game WHERE key = k)),
  (SELECT concat_ws('|', 'Secret court ' || k, 2, 0, 1, 1, day, CASE WHEN format = 'doubles' THEN 4 ELSE 2 END, 2) FROM game WHERE key = k))
  FROM unnest(ARRAY['public 1','public 2','public tournament','public league']) k;

-- Direct reads of the same games ---------------------------------------------
SELECT pg_temp.gets(who || ' reads ' || what, who, q, '0')
  FROM unnest(ARRAY['outsider','guest']) who,
       (VALUES ('the set scores of private games', 'SELECT count(*) FROM match_set WHERE match_result_id IN (SELECT result_id FROM game WHERE visibility = ''private'')'),
               ('the results of private games', 'SELECT count(*) FROM match_result WHERE match_id IN (SELECT id FROM game WHERE visibility = ''private'')'),
               ('private games', 'SELECT count(*) FROM match WHERE id IN (SELECT id FROM game WHERE visibility = ''private'')'),
               ('the players of private games', 'SELECT count(*) FROM match_participant WHERE match_id IN (SELECT id FROM game WHERE visibility = ''private'')')) t(what, q);
SELECT pg_temp.gets(who || ' reads the set scores of a game they played', who,
  'SELECT count(*) FROM match_set WHERE match_result_id = (SELECT result_id FROM game WHERE key = ''private 2'')', '2')
  FROM unnest(ARRAY['host','mate','third','fourth','server']) who;

-- The played games behind the profile totals ---------------------------------
-- Finished a few weeks ago, on a Thursday, so the exact day and the week differ.
SET LOCAL session_replication_role = replica;
UPDATE match SET match_date = date_trunc('week', now())::date - 18 WHERE id IN (SELECT id FROM game);
SET LOCAL session_replication_role = origin;

-- Shared with a community or a group ------------------------------------------
-- Its members see the game until it ends, then only the people who played it do.
SET LOCAL session_replication_role = replica;
UPDATE match m SET visible_in_communities = g.key <> 'private 3', visible_in_groups = g.key = 'private 3'
  FROM game g WHERE g.id = m.id AND g.key IN ('private 3','private 4','public tournament','private tournament','community tournament','public league','private league');
INSERT INTO network (id, name, network_type_id, created_by)
SELECT gen_random_uuid(), 'Group ' || pg_temp.person('mate'), t.id, pg_temp.person('mate') FROM network_type t WHERE t.name = 'player_group';
INSERT INTO network_member (network_id, player_id, status)
SELECT n.id, pg_temp.person(who), 'active' FROM network n, unnest(ARRAY['mate','neighbour']) who WHERE n.name = 'Group ' || pg_temp.person('mate');
SET LOCAL session_replication_role = origin;

CREATE FUNCTION pg_temp.shared(p_table text, p_column text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT string_agg(g.key, '', '' ORDER BY g.day DESC) FROM game g
                  WHERE g.visibility = ''private'' AND EXISTS (SELECT 1 FROM %I x WHERE x.%I = g.id)', p_table, p_column) $$;
CREATE FUNCTION pg_temp.move_games(p_days int) RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE match SET match_date = (now() AT TIME ZONE ''UTC'')::date + %s WHERE id IN (SELECT id FROM game)', p_days) $$;

SELECT pg_temp.gets('neighbour reads the finished shared games, ' || t, 'neighbour', pg_temp.shared(t, c), 'public tournament, public league')
  FROM (VALUES ('match','id'), ('match_participant','match_id')) x(t, c);
SELECT pg_temp.gets(who || ' still reads the finished games they played, ' || t, who, pg_temp.shared(t, c), expected)
  FROM (VALUES ('match','id'), ('match_participant','match_id')) x(t, c),
       (VALUES ('mate', 'private 1, private 2, private 3, private 4, public tournament, private tournament, community tournament, public league, private league'),
               ('host', 'private 1, private 2, private 3, private 4, public tournament, private tournament, community tournament, public league, private league'),
               ('third', 'private 2')) p(who, expected);

SET LOCAL session_replication_role = replica;
SELECT pg_temp.move_games(2) AS move \gset
:move;
SET LOCAL session_replication_role = origin;
SELECT pg_temp.gets('neighbour reads the shared games to come, ' || t, 'neighbour', pg_temp.shared(t, c),
                    'private 3, private 4, public tournament, private tournament, community tournament, public league, private league')
  FROM (VALUES ('match','id'), ('match_participant','match_id')) x(t, c);
SET LOCAL session_replication_role = replica;
UPDATE match SET match_date = date_trunc('week', now())::date - 18 WHERE id IN (SELECT id FROM game);
SET LOCAL session_replication_role = origin;

SELECT pg_temp.gets('a game is over at its end time: ' || what, 'outsider',
  format('SELECT private.game_is_over(d::date, d::time, e::time, ''America/Toronto'')
            FROM (SELECT (now() AT TIME ZONE ''America/Toronto'') + interval %L AS d, (now() AT TIME ZONE ''America/Toronto'') + interval %L AS e) x', d, e), expected)
  FROM (VALUES ('being played', '-1 hour', '1 minute', 'false'), ('just finished', '-1 hour', '-1 minute', 'true'),
               ('to come', '1 hour', '2 hours', 'false'), ('finished, past midnight or not', '-14 hours', '-12 hours', 'true')) v(what, d, e, expected);

-- Totals ----------------------------------------------------------------------
CREATE FUNCTION pg_temp.totals(p_about text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT concat_ws(''|'', count(*), sum(duration::text::int), count(*) FILTER (WHERE created_by = %1$L), count(DISTINCT date_trunc(''week'', match_date)), min(date_trunc(''week'', match_date))::date)
                   FROM public.get_player_played_games(%1$L::uuid)', pg_temp.person(p_about)) $$;
SELECT pg_temp.gets(who || ' gets the same totals for ' || about, who, pg_temp.totals(about),
                    concat_ws('|', 13, 13 * 90, CASE about WHEN 'mate' THEN 13 ELSE 0 END, 1, date_trunc('week', now())::date - 21))
  FROM unnest(ARRAY['host','mate','outsider','server']) who, unnest(ARRAY['host','mate']) about;

CREATE FUNCTION pg_temp.exact(p_about text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT concat_ws(''|'', count(*) FILTER (WHERE match_date = date_trunc(''week'', now())::date - 18), count(*) FILTER (WHERE created_by IS DISTINCT FROM %1$L))
                   FROM public.get_player_played_games(%1$L::uuid)', pg_temp.person(p_about)) $$;
SELECT pg_temp.gets(who || ' learns the exact day of a game only if it is open to them', who, pg_temp.exact('mate'), days || '|0')
  FROM (VALUES ('host',13), ('mate',13), ('outsider',5), ('third',6)) c(who, days);
SELECT pg_temp.gets(who || ' learns who organized a game only if it is open to them', who,
  format('SELECT count(*) FROM public.get_player_played_games(%L::uuid) WHERE created_by = %L', pg_temp.person('host'), pg_temp.person('mate')), n::text)
  FROM (VALUES ('host',13), ('mate',13), ('outsider',5), ('third',6)) c(who, n);

SELECT pg_temp.finish();
ROLLBACK;
