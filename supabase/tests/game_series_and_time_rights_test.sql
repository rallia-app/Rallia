-- A weekly series repeats a game of its owner, a proposed time stays with its game,
-- and a place stays in its game.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','mate','third','invited','asked','refused','kicked','gone','outsider']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set game b1000000-0000-4000-8000-000000000001
\set other b1000000-0000-4000-8000-000000000002
\set mine b1000000-0000-4000-8000-000000000003
\set fresh b1000000-0000-4000-8000-000000000004
\set series b2000000-0000-4000-8000-000000000001
\set myseries b2000000-0000-4000-8000-000000000002
\set idea b3000000-0000-4000-8000-000000000001

INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type)
SELECT g.id::uuid, :'sport', (now() + interval '3 days')::date, '10:00', '11:00', 'UTC', pg_temp.person(g.who), 'public', 'direct', g.f::match_format_enum, 'tbd'
  FROM (VALUES (:'game', 'host', 'doubles'), (:'other', 'outsider', 'singles'), (:'mine', 'mate', 'singles')) g(id, who, f);
INSERT INTO match_participant (match_id, player_id, status) VALUES
  (:'game', pg_temp.person('mate'), 'joined'), (:'game', pg_temp.person('third'), 'joined'), (:'game', pg_temp.person('invited'), 'pending'), (:'game', pg_temp.person('asked'), 'requested'),
  (:'game', pg_temp.person('refused'), 'refused'), (:'game', pg_temp.person('kicked'), 'kicked'), (:'game', pg_temp.person('gone'), 'left'),
  (:'other', pg_temp.person('host'), 'joined');
INSERT INTO match_recurrence (id, created_by, template_match_id) VALUES (:'series', pg_temp.person('host'), :'game'), (:'myseries', pg_temp.person('mate'), :'mine');
UPDATE match SET recurrence_id = :'series' WHERE id = :'game';
UPDATE match SET recurrence_id = :'myseries' WHERE id = :'mine';

-- Series --------------------------------------------------------------------------
SELECT pg_temp.refused('a player points their series at a game of someone else', 'mate',
  format('UPDATE match_recurrence SET template_match_id = %L WHERE id = %L', :'other', :'myseries'),
  format('EXISTS (SELECT 1 FROM match_recurrence WHERE id = %L AND template_match_id = %L)', :'myseries', :'other'));
SELECT pg_temp.refused('a player opens a series on a game of someone else', 'mate',
  format('INSERT INTO match_recurrence (created_by, template_match_id) VALUES (%L, %L)', pg_temp.person('mate'), :'other'),
  format('EXISTS (SELECT 1 FROM match_recurrence WHERE template_match_id = %L)', :'other'));
SELECT pg_temp.refused('a series never repeats a game of someone who does not own it', 'server', 'SELECT generate_recurring_matches()',
  format('EXISTS (SELECT 1 FROM match WHERE created_by = %L AND id <> %L)', pg_temp.person('outsider'), :'other'),
  format('UPDATE match SET match_date = (now() - interval ''2 days'')::date WHERE id = %L; UPDATE match_recurrence SET template_match_id = %L WHERE id = %L', :'mine', :'other', :'myseries'));
CREATE FUNCTION pg_temp.new_game(p_who text, p_series text, p_extra text DEFAULT '', p_vals text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, format, location_type, recurrence_id%s) SELECT ''b1000000-0000-4000-8000-000000000004'', id, (now() + interval ''300 days'')::date, ''10:00'', ''11:00'', ''UTC'', %L, ''singles'', ''tbd'', %L%s FROM sport WHERE name = ''tennis''',
                p_extra, pg_temp.person(p_who), p_series, p_vals) $$;
SELECT pg_temp.refused('a player puts a new game in the series of someone else', 'mate', pg_temp.new_game('mate', :'series'),
  format('EXISTS (SELECT 1 FROM match WHERE id = %L AND recurrence_id = %L)', :'fresh', :'series'));
SELECT pg_temp.refused('a player moves their game to the series of someone else', 'mate', format('UPDATE match SET recurrence_id = %L WHERE id = %L', :'series', :'mine'),
  format('EXISTS (SELECT 1 FROM match WHERE id = %L AND recurrence_id = %L)', :'mine', :'series'));
SELECT pg_temp.refused('a player gives their series to someone else', 'mate', format('UPDATE match_recurrence SET created_by = %L WHERE id = %L', pg_temp.person('host'), :'myseries'),
  format('(SELECT created_by = %L FROM match_recurrence WHERE id = %L)', pg_temp.person('host'), :'myseries'));
SELECT pg_temp.works('a player opens a series on their game and attaches it', 'mate',
  format('INSERT INTO match_recurrence (id, created_by, template_match_id) VALUES (''b2000000-0000-4000-8000-000000000003'', %L, %L); UPDATE match SET recurrence_id = ''b2000000-0000-4000-8000-000000000003'' WHERE id = %L', pg_temp.person('mate'), :'mine', :'mine'),
  format('EXISTS (SELECT 1 FROM match WHERE id = %L AND recurrence_id = ''b2000000-0000-4000-8000-000000000003'')', :'mine'),
  format('DELETE FROM match_recurrence WHERE id = %L', :'myseries'));
SELECT pg_temp.works('a player stops their series', 'mate',
  format('UPDATE match_recurrence SET stopped_at = now(), stopped_by = %L WHERE id = %L AND stopped_at IS NULL', pg_temp.person('mate'), :'myseries'),
  format('(SELECT stopped_at IS NOT NULL FROM match_recurrence WHERE id = %L)', :'myseries'));
SELECT pg_temp.works('a player creates a game without a series', 'mate', pg_temp.new_game('mate', NULL), format('EXISTS (SELECT 1 FROM match WHERE id = %L)', :'fresh'));
SELECT pg_temp.works('a series creates its next game', 'server', 'SELECT generate_recurring_matches()',
  format('(SELECT count(*) = 2 FROM match WHERE recurrence_id = %L AND created_by = %L)', :'myseries', pg_temp.person('mate')),
  format('UPDATE match SET match_date = (now() - interval ''2 days'')::date WHERE id = %L', :'mine'));

-- Proposed times --------------------------------------------------------------------
CREATE FUNCTION pg_temp.propose(p_who text, p_game text, p_status text DEFAULT 'pending') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_time_suggestion (id, match_id, suggester_id, suggested_start_time, status) VALUES (''b3000000-0000-4000-8000-000000000001'', %L, %L, ''15:00'', %L)', p_game, pg_temp.person(p_who), p_status) $$;
CREATE FUNCTION pg_temp.idea(p_cond text DEFAULT 'true') RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM match_time_suggestion WHERE id = ''b3000000-0000-4000-8000-000000000001'' AND %s)', p_cond) $$;
SELECT pg_temp.refused('a proposed time is moved to another game', 'mate', format('UPDATE match_time_suggestion SET match_id = %L WHERE id = %L', :'other', :'idea'),
  pg_temp.idea(format('match_id = %L', :'other')), pg_temp.propose('mate', :'game'));
SELECT pg_temp.refused('the host moves a proposed time to another game or person', 'host', format('UPDATE match_time_suggestion SET suggester_id = %L WHERE id = %L', pg_temp.person('host'), :'idea'),
  pg_temp.idea(format('suggester_id = %L', pg_temp.person('host'))), pg_temp.propose('mate', :'game'));
SELECT pg_temp.refused(who || ' proposes a time', who, pg_temp.propose(who, :'game'), pg_temp.idea()) FROM unnest(ARRAY['refused','kicked','gone','outsider','host']) who;
SELECT pg_temp.refused('a player proposes a time already accepted', 'mate', pg_temp.propose('mate', :'game', 'accepted'), pg_temp.idea('status <> ''pending'''));
SELECT pg_temp.refused('a player accepts their own proposed time', 'mate', format('UPDATE match_time_suggestion SET status = ''accepted'' WHERE id = %L', :'idea'),
  pg_temp.idea('status = ''accepted'''), pg_temp.propose('mate', :'game'));
SELECT pg_temp.works(who || ' proposes a time', who, pg_temp.propose(who, :'game'), pg_temp.idea()) FROM unnest(ARRAY['mate','invited','asked']) who;
SELECT pg_temp.works('the host accepts a proposed time', 'host', format('SELECT accept_match_time_suggestion(%L)', :'idea'),
  format('(SELECT start_time = ''15:00'' FROM match WHERE id = %L)', :'game'), pg_temp.propose('mate', :'game'));
SELECT pg_temp.works('the host declines a proposed time', 'host', format('UPDATE match_time_suggestion SET status = ''declined'', resolved_at = now(), resolved_by = %L WHERE id = %L', pg_temp.person('host'), :'idea'),
  pg_temp.idea('status = ''declined'''), pg_temp.propose('mate', :'game'));
SELECT pg_temp.works('a player withdraws their proposed time', 'mate', format('SELECT withdraw_match_time_suggestion(%L)', :'idea'), pg_temp.idea('status = ''withdrawn'''), pg_temp.propose('mate', :'game'));

-- A place in a game --------------------------------------------------------------------
SELECT pg_temp.refused('a confirmed player moves their place to a full game', 'third', format('UPDATE match_participant SET match_id = %L WHERE match_id = %L AND player_id = %L', :'other', :'game', pg_temp.person('third')),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L)', :'other', pg_temp.person('third')));

SELECT pg_temp.finish();
ROLLBACK;
