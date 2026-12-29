-- What each person reads of a game and its score, and what they can change, by a direct request.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','mate','third','fourth','asker','invited','waiting','gone','decliner','removed','rejected','uninvited','outsider']) n;
SELECT pg_temp.add_person('woman', 'female');
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
CREATE TEMP TABLE game (kind text PRIMARY KEY, id uuid DEFAULT gen_random_uuid());
INSERT INTO game (kind) VALUES ('private'), ('public'), ('cancelled'), ('running'), ('played'), ('scored'), ('confirmed'), ('played doubles'), ('played not full'), ('solo');
GRANT SELECT ON game TO authenticated, anon, service_role;
INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, visible_in_groups, visible_in_communities,
                   join_mode, format, location_type, cancelled_at)
SELECT g.id, :'sport', (t.s AT TIME ZONE 'UTC')::date, (t.s AT TIME ZONE 'UTC')::time, ((t.s + interval '1 hour') AT TIME ZONE 'UTC')::time, 'UTC', pg_temp.person('host'),
       (CASE WHEN kind IN ('public','cancelled') THEN 'public' ELSE 'private' END)::match_visibility_enum, false, false, 'request',
       (CASE WHEN kind IN ('played','scored','confirmed','running') THEN 'singles' ELSE 'doubles' END)::match_format_enum, 'tbd',
       CASE WHEN kind = 'cancelled' THEN now() END
  FROM game g CROSS JOIN LATERAL (
    SELECT CASE WHEN g.kind LIKE 'played%' OR g.kind IN ('scored','confirmed') THEN now() - interval '5 hours'
                WHEN g.kind = 'running' THEN now() - interval '20 minutes'
                ELSE date_trunc('day', now()) + interval '5 days 10 hours' END AS s) t;
CREATE FUNCTION pg_temp.g(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM game WHERE kind = p_kind $$;
INSERT INTO match_participant (match_id, player_id, status)
SELECT g.id, pg_temp.person(w.who), w.st::match_participant_status_enum
  FROM game g CROSS JOIN (VALUES ('mate','joined'), ('asker','requested'), ('invited','pending'), ('waiting','waitlisted'), ('gone','left'),
                                 ('decliner','declined'), ('removed','kicked'), ('rejected','refused'), ('uninvited','cancelled')) w(who, st)
 WHERE g.kind <> 'solo';
INSERT INTO match_participant (match_id, player_id, status) SELECT pg_temp.g('played doubles'), pg_temp.person(w), 'joined' FROM unnest(ARRAY['third','fourth']) w;
UPDATE match_participant SET team_number = CASE WHEN player_id = pg_temp.person('host') THEN 1 ELSE 2 END
 WHERE match_id IN (pg_temp.g('scored'), pg_temp.g('confirmed')) AND status = 'joined';
INSERT INTO match_result (id, match_id, winning_team, team1_score, team2_score, is_verified, verified_at, submitted_by, confirmation_deadline)
VALUES ('fa000000-0000-4000-8000-000000000001', pg_temp.g('scored'), 1, 1, 0, false, NULL, pg_temp.person('host'), now() + interval '1 day'),
       ('fa000000-0000-4000-8000-000000000002', pg_temp.g('confirmed'), 1, 1, 0, true, now(), pg_temp.person('host'), now() + interval '1 day');
\set scored fa000000-0000-4000-8000-000000000001
\set confirmed fa000000-0000-4000-8000-000000000002
INSERT INTO match_set (match_result_id, set_number, team1_score, team2_score) VALUES (:'scored', 1, 6, 3), (:'confirmed', 1, 6, 4);

CREATE FUNCTION pg_temp.seats(p_kind text) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM match_participant WHERE match_id = %L', pg_temp.g(p_kind)) $$;
CREATE FUNCTION pg_temp.seat(p_kind text, p_who text) RETURNS text LANGUAGE sql AS $$ SELECT pg_temp.seats(p_kind) || format(' AND player_id = %L', pg_temp.person(p_who)) $$;
CREATE FUNCTION pg_temp.move(p_kind text, p_who text, p_set text) RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE match_participant SET %s, updated_at = now() WHERE match_id = %L AND player_id = %L', p_set, pg_temp.g(p_kind), pg_temp.person(p_who)) $$;
CREATE FUNCTION pg_temp.edit(p_kind text, p_set text) RETURNS text LANGUAGE sql AS $$ SELECT format('UPDATE match SET %s WHERE id = %L', p_set, pg_temp.g(p_kind)) $$;
CREATE FUNCTION pg_temp.game_is(p_kind text, p_cond text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM match WHERE id = %L AND %s)', pg_temp.g(p_kind), p_cond) $$;

-- Who sees a private game -----------------------------------------------------------
SELECT pg_temp.reads(who || ' opens a private game', who, format('SELECT 1 FROM match WHERE id = %L', pg_temp.g('private')), n)
  FROM (VALUES ('host',1),('mate',1),('asker',1),('invited',1),('waiting',1),('gone',0),('decliner',0),('removed',0),('rejected',0),('uninvited',0),('outsider',0),('guest',0)) c(who, n);
SELECT pg_temp.reads(who || ' reads the other players of a private game', who, pg_temp.seats('private') || format(' AND player_id <> %L', coalesce(pg_temp.person(who), gen_random_uuid())), n)
  FROM (VALUES ('host',9),('mate',2),('asker',2),('invited',2),('waiting',2),('gone',0),('decliner',0),('removed',0),('rejected',0),('uninvited',0),('outsider',0),('guest',0)) c(who, n);
SELECT pg_temp.reads(who || ' still reads their own place', who, pg_temp.seat('private', who), 1) FROM unnest(ARRAY['mate','asker','invited','waiting','gone','decliner','removed','rejected']) who;

-- Who sees the list of a public game --------------------------------------------------
SELECT pg_temp.reads(who || ' reads who is confirmed in a public game', who, pg_temp.seats('public') || ' AND status = ''joined''', 2) FROM unnest(ARRAY['guest','outsider','asker','gone','mate','host']) who;
SELECT pg_temp.reads(who || ' reads who asked, was refused, removed or left a public game', who, pg_temp.seats('public') || format(' AND status NOT IN (''joined'', ''waitlisted'') AND player_id <> %L', coalesce(pg_temp.person(who), gen_random_uuid())), 0)
  FROM unnest(ARRAY['guest','outsider','asker','gone','mate']) who;
SELECT pg_temp.reads(who || ' reads who waits for a place', who, pg_temp.seats('public') || ' AND status = ''waitlisted''', n) FROM (VALUES ('guest',0),('outsider',0),('mate',1),('host',1)) c(who, n);
SELECT pg_temp.reads('the host reads everyone linked to their game', 'host', pg_temp.seats('public'), 10);
SELECT pg_temp.reads('a guest reads the players of a cancelled game', 'guest', pg_temp.seats('cancelled'), 0);

-- Stars, absence, lateness ------------------------------------------------------------
\set review 'UPDATE match_participant SET showed_up = false, was_late = true, star_rating = 2, aggregated_at = now() WHERE status = ''joined'''
SELECT pg_temp.reads(who || ' reads the absence, lateness and stars of a player', who, pg_temp.seats(kind) || ' AND (showed_up IS NOT NULL OR was_late IS NOT NULL OR star_rating IS NOT NULL OR aggregated_at IS NOT NULL)', 0, :'review')
  FROM (VALUES ('guest','public'),('outsider','public'),('mate','played'),('host','played')) c(who, kind);
SELECT pg_temp.works('the server keeps the absence, lateness and stars', 'server',
  format('UPDATE match_participant SET showed_up = false, was_late = true, star_rating = 2, aggregated_at = now() WHERE match_id = %L AND player_id = %L', pg_temp.g('played'), pg_temp.person('mate')),
  format('EXISTS (SELECT 1 FROM match_player_review WHERE player_id = %L AND showed_up IS FALSE AND was_late AND star_rating = 2 AND aggregated_at IS NOT NULL)', pg_temp.person('mate')));
SELECT pg_temp.reads(who || ' reads the kept reviews', who, 'SELECT 1 FROM match_player_review', 0, :'review') FROM unnest(ARRAY['guest','outsider','mate','host']) who;

-- A place in a game -------------------------------------------------------------------
SELECT pg_temp.refused('a player erases their place', 'mate', format('DELETE FROM match_participant WHERE match_id = %L AND player_id = %L', pg_temp.g('public'), pg_temp.person('mate')), 'NOT EXISTS (' || pg_temp.seat('public','mate') || ')');
SELECT pg_temp.refused('the host erases the place of someone', 'host', format('DELETE FROM match_participant WHERE match_id = %L AND player_id = %L', pg_temp.g('public'), pg_temp.person('gone')), 'NOT EXISTS (' || pg_temp.seat('public','gone') || ')');
SELECT pg_temp.refused('a player leaves a game that is over', 'mate', pg_temp.move('played','mate','status = ''left'''), 'EXISTS (' || pg_temp.seat('played','mate') || ' AND status = ''left'')');
SELECT pg_temp.refused('the host removes a player from a game that is over', 'host', pg_temp.move('played','mate','status = ''kicked'''), 'EXISTS (' || pg_temp.seat('played','mate') || ' AND status = ''kicked'')');
SELECT pg_temp.works('a player leaves before the end', 'mate', pg_temp.move(kind,'mate','status = ''left'''), 'EXISTS (' || pg_temp.seat(kind,'mate') || ' AND status = ''left'')') FROM unnest(ARRAY['private','public','running']) kind;
SELECT pg_temp.works('the host removes a player before the end', 'host', pg_temp.move('running','mate','status = ''kicked'''), 'EXISTS (' || pg_temp.seat('running','mate') || ' AND status = ''kicked'')');
SELECT pg_temp.works(who || ' takes themselves off the list of a game that is over', who, pg_temp.move('played', who, 'status = ''left'''), 'EXISTS (' || pg_temp.seat('played',who) || ' AND status = ''left'')') FROM unnest(ARRAY['asker','waiting']) who;

-- The host's game ---------------------------------------------------------------------
SELECT pg_temp.refused('the host changes ' || what || ' of a game that ' || state, 'host', pg_temp.edit(kind, change), pg_temp.game_is(kind, cond))
  FROM (VALUES ('played','was played'), ('running','started'), ('cancelled','was cancelled')) k(kind, state)
 CROSS JOIN (VALUES ('the date', 'match_date = current_date + 9', 'match_date = current_date + 9'), ('the notes', 'notes = ''x''', 'notes = ''x'''), ('the visibility', 'visibility = ''private'', join_mode = ''direct''', 'join_mode = ''direct''')) c(what, change, cond);
SELECT pg_temp.refused('the host cancels a game that ' || state, 'host', pg_temp.edit(kind, 'cancelled_at = now()'), pg_temp.game_is(kind, 'cancelled_at IS NOT NULL')) FROM (VALUES ('played','was played'),('running','started')) k(kind, state);
SELECT pg_temp.refused('the host brings a cancelled game back', 'host', pg_temp.edit('cancelled', 'cancelled_at = NULL'), pg_temp.game_is('cancelled', 'cancelled_at IS NULL'));
SELECT pg_temp.refused('the host moves a game to the past', 'host', pg_temp.edit('public', 'match_date = current_date - 3'), pg_temp.game_is('public', 'match_date < current_date'));
SELECT pg_temp.refused('the host gives their game to someone', 'host', pg_temp.edit('public', format('created_by = %L', pg_temp.person('mate'))), pg_temp.game_is('public', format('created_by = %L', pg_temp.person('mate'))));
SELECT pg_temp.refused('the host marks ' || what, 'host', pg_temp.edit(kind, change), pg_temp.game_is(kind, cond))
  FROM (VALUES ('a game closed', 'public', 'closed_at = now()', 'closed_at IS NOT NULL'), ('a game cancelled by everyone', 'played', 'mutually_cancelled = true', 'mutually_cancelled'),
               ('a game as automatic', 'public', 'is_auto_generated = true', 'is_auto_generated')) c(what, kind, change, cond);
SELECT pg_temp.refused('the host turns a game with three players into singles', 'host', pg_temp.edit('public', 'format = ''singles'''), pg_temp.game_is('public', 'format = ''singles'''),
  format('INSERT INTO match_participant (match_id, player_id, status) VALUES (%L, %L, ''joined'')', pg_temp.g('public'), pg_temp.person('third')));
SELECT pg_temp.refused('the host limits a game to a gender its players do not have', 'host', pg_temp.edit('public', 'preferred_opponent_gender = ''female'''), pg_temp.game_is('public', 'preferred_opponent_gender = ''female'''));
SELECT pg_temp.refused('the host erases a game ' || state, 'host', format('DELETE FROM match WHERE id = %L', pg_temp.g(kind)), 'NOT ' || pg_temp.game_is(kind, 'true'))
  FROM (VALUES ('to come','public'), ('nobody joined','solo'), ('already played','played'), ('with a score','confirmed'), ('that was cancelled','cancelled')) c(state, kind);
SELECT pg_temp.refused('someone else edits the game', 'mate', pg_temp.edit('public', 'notes = ''x'''), pg_temp.game_is('public', 'notes = ''x'''));

SELECT pg_temp.works('the host edits a game to come', 'host', pg_temp.edit('public', 'match_date = current_date + 9, start_time = ''18:00'', end_time = ''19:30'', timezone = ''America/Toronto'', duration = ''90'', notes = ''bring water'', '
  || 'location_type = ''custom'', location_name = ''Park'', location_address = ''1 street'', custom_latitude = 45.5, custom_longitude = -73.6, is_court_free = false, estimated_cost = 20, cost_split_type = ''split_equal'', '
  || 'visibility = ''private'', visible_in_groups = true, visible_in_communities = true, join_mode = ''direct'', player_expectation = ''casual'', court_status = ''reserved'', preferred_opponent_gender = ''male'', host_edited_at = now()'),
  pg_temp.game_is('public', 'match_date = current_date + 9 AND notes = ''bring water'' AND location IS NOT NULL AND host_edited_at IS NOT NULL'));
SELECT pg_temp.works('the host cancels a game to come', 'host', pg_temp.edit('public', 'cancelled_at = now()'), pg_temp.game_is('public', 'cancelled_at IS NOT NULL'));
SELECT pg_temp.works('the host makes a game repeat every week', 'host',
  format('INSERT INTO match_recurrence (id, template_match_id, created_by, interval_weeks) VALUES (''fb000000-0000-4000-8000-000000000001'', %L, %L, 1);', pg_temp.g('public'), pg_temp.person('host')) || pg_temp.edit('public', 'recurrence_id = ''fb000000-0000-4000-8000-000000000001'''),
  pg_temp.game_is('public', 'recurrence_id IS NOT NULL'));
SELECT pg_temp.works('the server closes a game', 'server', pg_temp.edit('played', 'closed_at = now(), mutually_cancelled = true'), pg_temp.game_is('played', 'closed_at IS NOT NULL'));

-- Logging a game already played: three direct writes from the app -----------------------
\set past f9000000-0000-4000-8000-000000000003
SELECT format('INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type, closed_at) VALUES (%L, %L, current_date - 1, ''00:00'', ''01:00'', ''UTC'', %L, ''private'', ''direct'', ''singles'', ''tbd'', now())', :'past', :'sport', pg_temp.person('host')) AS log_game,
       format('INSERT INTO match_participant (match_id, player_id, team_number, is_host, status) VALUES (%1$L, %2$L, 1, true, ''joined''), (%1$L, %3$L, 2, false, ''joined'') ON CONFLICT (match_id, player_id) DO NOTHING', :'past', pg_temp.person('host'), pg_temp.person('mate')) AS log_players,
       format('INSERT INTO match_result (id, match_id, winning_team, team1_score, team2_score, is_verified, submitted_by, confirmation_deadline) VALUES (''fa000000-0000-4000-8000-000000000003'', %L, 1, 1, 0, false, %L, now() + interval ''24 hours'')', :'past', pg_temp.person('host')) AS log_result,
       'INSERT INTO match_set (match_result_id, set_number, team1_score, team2_score) VALUES (''fa000000-0000-4000-8000-000000000003'', 1, 6, 3), (''fa000000-0000-4000-8000-000000000003'', 2, 6, 4)' AS log_sets \gset
SELECT pg_temp.works('a player logs a game already played with its score', 'host', :'log_game' || ';' || :'log_players' || ';' || :'log_result' || ';' || :'log_sets',
  '(SELECT count(*) = 2 FROM match_set WHERE match_result_id = ''fa000000-0000-4000-8000-000000000003'') AND EXISTS (SELECT 1 FROM match_result WHERE id = ''fa000000-0000-4000-8000-000000000003'' AND is_verified IS FALSE AND winning_team = 1)');
SELECT pg_temp.works('the app undoes a logged game whose players could not be added', 'host', :'log_game' || format(';DELETE FROM match WHERE id = %L', :'past'), format('NOT EXISTS (SELECT 1 FROM match WHERE id = %L)', :'past'));
SELECT pg_temp.refused('a logged game is erased once its players are in it', 'host', format('DELETE FROM match WHERE id = %L', :'past'), format('NOT EXISTS (SELECT 1 FROM match WHERE id = %L)', :'past'), :'log_game' || ';' || :'log_players');
SELECT pg_temp.refused('the host logs a score already confirmed', 'host', replace(:'log_result', ', false, ', ', true, '), 'EXISTS (SELECT 1 FROM match_result WHERE id = ''fa000000-0000-4000-8000-000000000003'' AND is_verified)', :'log_game' || ';' || :'log_players');
SELECT pg_temp.refused('the host logs a score in the name of the other player', 'host', replace(:'log_result', pg_temp.person('host')::text, pg_temp.person('mate')::text),
  format('EXISTS (SELECT 1 FROM match_result WHERE id = ''fa000000-0000-4000-8000-000000000003'' AND submitted_by = %L)', pg_temp.person('mate')), :'log_game' || ';' || :'log_players');

-- Scores by direct writes ---------------------------------------------------------------
SELECT pg_temp.refused('the host writes a score for a game that ' || state, 'host', format('INSERT INTO match_result (match_id, winning_team, team1_score, team2_score, submitted_by) VALUES (%L, 1, 1, 0, %L)', pg_temp.g(kind), pg_temp.person('host')),
  format('EXISTS (SELECT 1 FROM match_result WHERE match_id = %L)', pg_temp.g(kind))) FROM (VALUES ('public','is still to come'), ('cancelled','was cancelled')) c(kind, state);
SELECT pg_temp.refused('the host ' || verb, 'host', format('UPDATE match_result SET %s WHERE id = %L', change, id), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND %s)', id, cond))
  FROM (VALUES ('confirms their own score', 'is_verified = true', :'scored'::uuid, 'is_verified'), ('changes a confirmed winner', 'winning_team = 2', :'confirmed'::uuid, 'winning_team = 2')) c(verb, change, id, cond);
SELECT pg_temp.refused(who || ' ' || verb || ' the sets of a confirmed score', who, sql, cond)
  FROM unnest(ARRAY['host','mate','gone']) who
 CROSS JOIN (VALUES ('changes', format('UPDATE match_set SET team1_score = 0 WHERE match_result_id = %L', :'confirmed'), format('EXISTS (SELECT 1 FROM match_set WHERE match_result_id = %L AND team1_score = 0)', :'confirmed')),
                    ('erases', format('DELETE FROM match_set WHERE match_result_id = %L', :'confirmed'), format('NOT EXISTS (SELECT 1 FROM match_set WHERE match_result_id = %L)', :'confirmed')),
                    ('adds to', format('INSERT INTO match_set (match_result_id, set_number, team1_score, team2_score) VALUES (%L, 2, 0, 6)', :'confirmed'), format('EXISTS (SELECT 1 FROM match_set WHERE match_result_id = %L AND set_number = 2)', :'confirmed'))) c(verb, sql, cond);
SELECT pg_temp.refused(who || ' adds a set to the score someone else entered', who, format('INSERT INTO match_set (match_result_id, set_number, team1_score, team2_score) VALUES (%L, 2, 0, 6)', :'scored'), format('EXISTS (SELECT 1 FROM match_set WHERE match_result_id = %L AND set_number = 2)', :'scored')) FROM unnest(ARRAY['mate','gone']) who;
SELECT pg_temp.refused(who || ' writes an answer to a score directly', who, format('INSERT INTO score_confirmation (match_result_id, player_id, action) VALUES (%L, %L, ''confirmed'')', :'scored', pg_temp.person(who)), format('EXISTS (SELECT 1 FROM score_confirmation WHERE match_result_id = %L)', :'scored')) FROM unnest(ARRAY['outsider','gone']) who;
SELECT pg_temp.reads(who || ' reads the sets of a private game', who, format('SELECT 1 FROM match_set WHERE match_result_id = %L', :'confirmed'), n) FROM (VALUES ('guest',0),('outsider',0),('gone',0),('removed',0),('mate',1),('host',1)) c(who, n);
SELECT pg_temp.reads(who || ' reads the result of a private game', who, format('SELECT 1 FROM match_result WHERE id = %L', :'confirmed'), n) FROM (VALUES ('guest',0),('outsider',0),('gone',0),('decliner',0),('mate',1),('host',1)) c(who, n);

-- Scores through the app's functions ------------------------------------------------------
SELECT pg_temp.refused(who || ' confirms a waiting score', who, format('SELECT confirm_match_score(%L, %L)', :'scored', pg_temp.person(who)), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND is_verified)', :'scored')) FROM unnest(ARRAY['host','gone','decliner','removed','asker','outsider','guest']) who;
SELECT pg_temp.works('the other player confirms a waiting score', 'mate', format('SELECT confirm_match_score(%L, %L)', :'scored', pg_temp.person('mate')), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND is_verified)', :'scored'));
SELECT pg_temp.refused('the other player confirms a score that is contested', 'mate', format('SELECT confirm_match_score(%L, %L)', :'scored', pg_temp.person('mate')), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND is_verified)', :'scored'), format('UPDATE match_result SET disputed = true WHERE id = %L', :'scored'));
SELECT pg_temp.refused(who || ' contests a score', who, format('SELECT contest_match_result(%L)', pg_temp.g('confirmed')), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND disputed)', :'confirmed')) FROM unnest(ARRAY['host','gone','decliner','removed','asker','outsider']) who;
SELECT pg_temp.works('the other player contests a score', 'mate', format('SELECT contest_match_result(%L)', pg_temp.g('confirmed')), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND disputed)', :'confirmed'));
SELECT pg_temp.reads('a player who left reads a score waiting for an answer', 'gone', format('SELECT * FROM get_pending_score_confirmations(%L)', pg_temp.person('gone')), 0, format('UPDATE match_participant SET team_number = 2 WHERE match_id = %L', pg_temp.g('scored')));
SELECT pg_temp.reads('the other player reads a score waiting for an answer', 'mate', format('SELECT * FROM get_pending_score_confirmations(%L)', pg_temp.person('mate')), 1);

CREATE FUNCTION pg_temp.submit(p_kind text, p_winner text, p_sets text, p_partner text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT submit_match_result_for_match(%L, %L, %s, %L::jsonb, %L)', pg_temp.g(p_kind), pg_temp.person('host'), p_winner, p_sets, pg_temp.person(p_partner)) $$;
CREATE FUNCTION pg_temp.scored(p_kind text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM match_result WHERE match_id = %L)', pg_temp.g(p_kind)) $$;
\set won '[{"team1_score":6,"team2_score":3},{"team1_score":7,"team2_score":5}]'
\set tied '[{"team1_score":6,"team2_score":3},{"team1_score":4,"team2_score":6}]'
SELECT pg_temp.refused('a score is entered for a game that was not full', 'host', pg_temp.submit('played not full', '1', :'won', 'mate'), pg_temp.scored('played not full'));
SELECT pg_temp.refused('a score is entered with ' || what, 'host', pg_temp.submit('played', winner, sets), pg_temp.scored('played'))
  FROM (VALUES ('a winner who lost the sets', '2', :'won'), ('no winner when one side won', 'NULL', :'won'), ('a winner when the sets are tied', '1', :'tied'), ('hundreds of points', '1', '[{"team1_score":600,"team2_score":3}]')) c(what, winner, sets);
SELECT pg_temp.works('a score is entered, ' || what, 'host', pg_temp.submit(kind, winner, sets, partner), pg_temp.scored(kind))
  FROM (VALUES ('singles', 'played', '1', :'won', NULL), ('tied sets', 'played', 'NULL', :'tied', NULL), ('a long pickleball game', 'played', '2', '[{"team1_score":13,"team2_score":15}]', NULL), ('doubles', 'played doubles', '1', :'won', 'mate')) c(what, kind, winner, sets, partner);

SELECT pg_temp.refused('another score is proposed with a winner who lost the sets', 'mate', format('SELECT propose_rebuttal_score(%L, %L, 1, ''[{"team1_score":2,"team2_score":6}]'')', :'scored', pg_temp.person('mate')), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND rebuttal_submitted_by IS NOT NULL)', :'scored'));
SELECT pg_temp.works('the other player proposes another score', 'mate', format('SELECT propose_rebuttal_score(%L, %L, 1, ''[{"team1_score":6,"team2_score":2}]'')', :'scored', pg_temp.person('mate')), format('EXISTS (SELECT 1 FROM match_result WHERE id = %L AND rebuttal_winning_team = 2)', :'scored'));

-- Feedback, reports and time proposals -------------------------------------------------
CREATE FUNCTION pg_temp.feedback(p_who text, p_about text, p_kind text DEFAULT 'played') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, was_late, star_rating) VALUES (%L, %L, %L, true, false, 5)', pg_temp.g(p_kind), pg_temp.person(p_who), pg_temp.person(p_about)) $$;
CREATE FUNCTION pg_temp.report(p_who text, p_about text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_report (match_id, reporter_id, reported_id, reason, priority) VALUES (%L, %L, %L, (enum_range(NULL::match_report_reason_enum))[1], ''high'')', pg_temp.g('played'), pg_temp.person(p_who), pg_temp.person(p_about)) $$;
SELECT pg_temp.refused(who || ' gives feedback on the game', who, pg_temp.feedback(who, 'host'), format('EXISTS (SELECT 1 FROM match_feedback WHERE match_id = %L)', pg_temp.g('played'))) FROM unnest(ARRAY['gone','decliner','removed','rejected','asker','invited','waiting','outsider']) who;
SELECT pg_temp.refused('a player gives feedback on ' || about, 'mate', pg_temp.feedback('mate', about), format('EXISTS (SELECT 1 FROM match_feedback WHERE match_id = %L)', pg_temp.g('played'))) FROM unnest(ARRAY['gone','outsider','mate']) about;
SELECT pg_temp.works('a player gives feedback on the other', 'mate', pg_temp.feedback('mate', 'host'), format('EXISTS (SELECT 1 FROM match_feedback WHERE match_id = %L)', pg_temp.g('played')));
SELECT pg_temp.refused(who || ' reports a player of the game', who, pg_temp.report(who, 'host'), format('EXISTS (SELECT 1 FROM match_report WHERE match_id = %L)', pg_temp.g('played'))) FROM unnest(ARRAY['gone','decliner','removed','rejected','asker','outsider']) who;
SELECT pg_temp.works('a player reports the other', 'mate', pg_temp.report('mate', 'host'), format('EXISTS (SELECT 1 FROM match_report WHERE match_id = %L)', pg_temp.g('played')));
SELECT pg_temp.refused(who || ' suggests another time', who, format('INSERT INTO match_time_suggestion (match_id, suggester_id, suggested_start_time) VALUES (%L, %L, ''12:00'')', pg_temp.g('private'), pg_temp.person(who)), format('EXISTS (SELECT 1 FROM match_time_suggestion WHERE match_id = %L)', pg_temp.g('private'))) FROM unnest(ARRAY['gone','removed','outsider']) who;
SELECT pg_temp.works(who || ' suggests another time', who, format('INSERT INTO match_time_suggestion (match_id, suggester_id, suggested_start_time) VALUES (%L, %L, ''12:00'')', pg_temp.g('private'), pg_temp.person(who)), format('EXISTS (SELECT 1 FROM match_time_suggestion WHERE match_id = %L)', pg_temp.g('private'))) FROM unnest(ARRAY['invited','mate']) who;

-- Notifications ---------------------------------------------------------------------------
CREATE FUNCTION pg_temp.notify(p_to text, p_type text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT insert_notifications(%L::jsonb)', jsonb_build_array(jsonb_build_object('user_id', pg_temp.person(p_to), 'type', p_type, 'target_id', pg_temp.g('private'), 'title', 'from the app'))) $$;
CREATE FUNCTION pg_temp.told(p_who text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM notification WHERE user_id = %L AND target_id = %L)', pg_temp.person(p_who), pg_temp.g('private')) $$;
DELETE FROM notification WHERE target_id = pg_temp.g('private');
UPDATE match_participant SET updated_at = now() - interval '2 days' WHERE status NOT IN ('joined','pending','requested','waitlisted');
SELECT pg_temp.refused(who || ' notifies the players of a game', who, pg_temp.notify('host', type), pg_temp.told('host')) FROM unnest(ARRAY['gone','decliner','removed','rejected','uninvited','outsider']) who CROSS JOIN unnest(ARRAY['match_cancelled','player_left']) type;
SELECT format('UPDATE match_participant SET status = ''left'' WHERE match_id = %L AND player_id = %L;', pg_temp.g('private'), pg_temp.person('mate')) AS leave \gset
UPDATE match_participant SET updated_at = now() - interval '2 days' WHERE player_id = pg_temp.person('mate');
SELECT pg_temp.refused('a player who just left sends another kind of notification', 'mate', :'leave' || pg_temp.notify('host', 'match_cancelled'), pg_temp.told('host'));
SELECT pg_temp.works('a player who just left tells the others', 'mate', :'leave' || pg_temp.notify('host', 'player_left'), pg_temp.told('host'));
SELECT pg_temp.works('a player who just left tells the waiting list', 'mate', :'leave' || pg_temp.notify('waiting', 'match_spot_opened'), pg_temp.told('waiting'));
SELECT pg_temp.refused('a player who left long ago renews their right to notify', 'gone', pg_temp.move('private','gone','cancellation_notes = NULL') || ';' || pg_temp.notify('host', 'player_left'), pg_temp.told('host'));
SELECT pg_temp.works(who || ' notifies the host', who, pg_temp.notify('host', type), pg_temp.told('host'),
  CASE WHEN type = 'match_time_suggested' THEN format('INSERT INTO match_time_suggestion (match_id, suggester_id, suggested_start_time) VALUES (%L, %L, ''12:00'')', pg_temp.g('private'), pg_temp.person(who)) END)
  FROM (VALUES ('asker','match_join_request'),('mate','match_player_joined'),('invited','match_time_suggested')) c(who, type);
SELECT pg_temp.works('the host tells ' || who, 'host', pg_temp.notify(who, type), pg_temp.told(who)) FROM (VALUES ('removed','player_kicked'),('rejected','match_join_rejected'),('invited','match_invitation'),('mate','match_updated')) c(who, type);

-- A game created from a chat card ----------------------------------------------------------
INSERT INTO conversation (id, conversation_type, created_by) VALUES ('fc000000-0000-4000-8000-000000000001', 'direct', pg_temp.person('host'));
INSERT INTO conversation_participant (conversation_id, player_id) SELECT 'fc000000-0000-4000-8000-000000000001', pg_temp.person(w) FROM unnest(ARRAY['host','mate']) w;
INSERT INTO message (id, conversation_id, sender_id, content, message_type, metadata) VALUES ('fd000000-0000-4000-8000-000000000001', 'fc000000-0000-4000-8000-000000000001', pg_temp.person('host'), 'card', 'match_organizer',
  jsonb_build_object('sport_id', :'sport', 'format', 'singles', 'participant_ids', jsonb_build_array(pg_temp.person('host'), pg_temp.person('mate')),
    'options', jsonb_build_array(jsonb_build_object('slot_start', '2030-06-01T14:00:00+00:00', 'tier', 'usually_free'), jsonb_build_object('slot_start', '2030-06-02T14:00:00+00:00', 'tier', 'usually_free'))));
CREATE FUNCTION pg_temp.book(p_who text[], p_slot text, p_card boolean, p_option int DEFAULT 0) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT create_casual_match(%L, %L, %L::uuid[], ''singles'', NULL, 60, %L, %s)', (SELECT id FROM sport WHERE name = 'tennis'), p_slot, (SELECT array_agg(pg_temp.person(w)) FROM unnest(p_who) w),
    CASE WHEN p_card THEN 'fd000000-0000-4000-8000-000000000001' END, p_option) $$;
CREATE FUNCTION pg_temp.vote(p_who text, p_option int) RETURNS text LANGUAGE sql AS $$ SELECT format('INSERT INTO match_time_vote (message_id, player_id, option_index) VALUES (''fd000000-0000-4000-8000-000000000001'', %L, %s)', pg_temp.person(p_who), p_option) $$;
CREATE FUNCTION pg_temp.booked(p_who text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM match_participant mp JOIN match m ON m.id = mp.match_id WHERE mp.player_id = %L AND m.match_date >= ''2030-01-01'')', pg_temp.person(p_who)) $$;
SELECT pg_temp.refused('a game is created with ' || what, 'host', pg_temp.book(ARRAY['host', who], slot, card, 0), pg_temp.booked(who), setup)
  FROM (VALUES ('someone never asked, outside a chat', 'outsider', '2030-06-01T14:00:00+00:00', false, NULL),
               ('the other player of a chat who did not vote', 'mate', '2030-06-01T14:00:00+00:00', true, pg_temp.vote('host', 0)),
               ('a player who chose another time', 'mate', '2030-06-01T14:00:00+00:00', true, pg_temp.vote('host', 0) || ';' || pg_temp.vote('mate', 1)),
               ('a time that is not the one chosen', 'mate', '2030-07-01T14:00:00+00:00', true, pg_temp.vote('host', 0) || ';' || pg_temp.vote('mate', 0)),
               ('someone who is not in the chat', 'outsider', '2030-06-01T14:00:00+00:00', true, pg_temp.vote('host', 0) || ';' || pg_temp.vote('mate', 0) || ';' || pg_temp.vote('outsider', 0))) c(what, who, slot, card, setup);
SELECT pg_temp.refused('someone outside the chat creates the game', 'outsider', pg_temp.book(ARRAY['host','mate'], '2030-06-01T14:00:00+00:00', true), pg_temp.booked('mate'), pg_temp.vote('host', 0) || ';' || pg_temp.vote('mate', 0));
SELECT pg_temp.works(who || ' creates the game everyone voted for', who, pg_temp.book(ARRAY['host','mate'], '2030-06-01T14:00:00+00:00', true), pg_temp.booked('mate'), pg_temp.vote('host', 0) || ';' || pg_temp.vote('mate', 0)) FROM unnest(ARRAY['host','mate']) who;
SELECT pg_temp.refused('the author changes the times of a card after the votes', 'host', 'UPDATE message SET metadata = jsonb_set(metadata, ''{options,0,slot_start}'', ''"2030-07-01T14:00:00+00:00"'') WHERE id = ''fd000000-0000-4000-8000-000000000001''',
  'EXISTS (SELECT 1 FROM message WHERE id = ''fd000000-0000-4000-8000-000000000001'' AND metadata #>> ''{options,0,slot_start}'' LIKE ''2030-07%'')');

SELECT pg_temp.finish();
ROLLBACK;
