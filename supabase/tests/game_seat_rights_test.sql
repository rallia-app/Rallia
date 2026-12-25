-- Who may put whom in a game, and with which status, by a direct request.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n, CASE WHEN n = 'woman' THEN 'female' ELSE 'male' END)
  FROM unnest(ARRAY['host','player','invited','outsider','woman','extra1','extra2']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
CREATE TEMP TABLE game (kind text PRIMARY KEY, id uuid DEFAULT gen_random_uuid());
INSERT INTO game (kind) VALUES ('open'), ('request'), ('private'), ('private request'), ('women only'), ('cancelled'), ('finished'), ('running'), ('full');
GRANT SELECT ON game TO authenticated, anon, service_role;
INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, visible_in_groups, visible_in_communities,
                   join_mode, format, location_type, preferred_opponent_gender, cancelled_at)
SELECT g.id, :'sport', t.d, t.s, t.e, 'UTC', pg_temp.person('host'),
       (CASE WHEN kind LIKE 'private%' THEN 'private' ELSE 'public' END)::match_visibility_enum, false, false,
       (CASE WHEN kind LIKE '%request' THEN 'request' ELSE 'direct' END)::match_join_mode_enum,
       (CASE WHEN kind = 'full' THEN 'singles' ELSE 'doubles' END)::match_format_enum, 'tbd',
       (CASE WHEN kind = 'women only' THEN 'female' END)::gender_enum, CASE WHEN kind = 'cancelled' THEN now() END
  FROM game g CROSS JOIN LATERAL (
    SELECT CASE g.kind WHEN 'finished' THEN ((now() - interval '2 days') AT TIME ZONE 'UTC')::date
                       WHEN 'running' THEN ((now() - interval '30 minutes') AT TIME ZONE 'UTC')::date
                       ELSE ((now() + interval '5 days') AT TIME ZONE 'UTC')::date END AS d,
           CASE g.kind WHEN 'running' THEN ((now() - interval '30 minutes') AT TIME ZONE 'UTC')::time ELSE '10:00'::time END AS s,
           CASE g.kind WHEN 'running' THEN ((now() + interval '30 minutes') AT TIME ZONE 'UTC')::time ELSE '11:00'::time END AS e) t;
INSERT INTO match_participant (match_id, player_id, status) SELECT id, pg_temp.person('extra1'), 'joined' FROM game WHERE kind = 'full';

CREATE FUNCTION pg_temp.g(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM game WHERE kind = p_kind $$;
CREATE FUNCTION pg_temp.enter(p_kind text, p_who text, p_status text, p_host boolean DEFAULT false) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_participant (match_id, player_id, status, is_host) VALUES (%L, %L, %L, %L)', pg_temp.g(p_kind), pg_temp.person(p_who), p_status, p_host) $$;
CREATE FUNCTION pg_temp.move(p_kind text, p_who text, p_set text) RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE match_participant SET %s, updated_at = now() WHERE match_id = %L AND player_id = %L', p_set, pg_temp.g(p_kind), pg_temp.person(p_who)) $$;
CREATE FUNCTION pg_temp.has(p_kind text, p_who text, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND status = %L)', pg_temp.g(p_kind), pg_temp.person(p_who), p_status) $$;

-- A player on their own -------------------------------------------------------
SELECT pg_temp.refused('a player joins ' || why, 'player', pg_temp.enter(kind, 'player', 'joined'), pg_temp.has(kind, 'player', 'joined'))
FROM (VALUES ('request', 'without the host''s approval'), ('private', 'a private game they cannot see'), ('private request', 'a private game that asks for approval'),
             ('women only', 'a game limited to another gender'), ('cancelled', 'a cancelled game'), ('finished', 'a finished game'), ('full', 'a full game')) c(kind, why);
SELECT pg_temp.refused('a player ' || verb || ' a private game they cannot see', 'player', pg_temp.enter('private', 'player', status),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L)', pg_temp.g('private'), pg_temp.person('player')))
FROM (VALUES ('asks to join', 'requested'), ('waits for', 'waitlisted'), ('writes themselves as gone from', 'left')) c(verb, status);
SELECT pg_temp.refused('a player accepts their own request', 'player', pg_temp.move('request', 'player', 'status = ''joined'''), pg_temp.has('request', 'player', 'joined'), pg_temp.enter('request', 'player', 'requested'));
SELECT pg_temp.refused('a player leaves the waiting list as joined where the host must accept', 'player', pg_temp.move('request', 'player', 'status = ''joined'''), pg_temp.has('request', 'player', 'joined'), pg_temp.enter('request', 'player', 'waitlisted'));
SELECT pg_temp.refused('a player who was ' || st || ' joins where the host must accept', 'player', pg_temp.move('request', 'player', 'status = ''joined'''), pg_temp.has('request', 'player', 'joined'), pg_temp.enter('request', 'player', st))
  FROM unnest(ARRAY['refused','kicked','left','cancelled','declined']) st;
SELECT pg_temp.refused('a player invites themselves', 'player', pg_temp.enter('request', 'player', 'pending'), pg_temp.has('request', 'player', 'pending'));
SELECT pg_temp.refused('a player turns their request into an invitation', 'player', pg_temp.move('request', 'player', 'status = ''pending'''), pg_temp.has('request', 'player', 'pending'), pg_temp.enter('request', 'player', 'requested'));
SELECT pg_temp.refused('a player makes themselves host', 'player', pg_temp.enter('open', 'player', 'joined', true),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND is_host)', pg_temp.g('open'), pg_temp.person('player')));
SELECT pg_temp.refused('a joined player makes themselves host', 'player', pg_temp.move('open', 'player', 'is_host = true'),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND is_host)', pg_temp.g('open'), pg_temp.person('player')), pg_temp.enter('open', 'player', 'joined'));
SELECT pg_temp.refused('a player moves their seat to another game', 'player',
  pg_temp.move('open', 'player', format('match_id = %L', pg_temp.g('request'))), pg_temp.has('request', 'player', 'joined'), pg_temp.enter('open', 'player', 'joined'));
SELECT pg_temp.refused('a player rates themselves', 'player', pg_temp.move('open', 'player', 'star_rating = 5, showed_up = true, aggregated_at = now()'),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND star_rating = 5)', pg_temp.g('open'), pg_temp.person('player')), pg_temp.enter('open', 'player', 'joined'));
SELECT pg_temp.refused('a player adds someone else', 'player', pg_temp.enter('open', 'outsider', 'joined'), pg_temp.has('open', 'outsider', 'joined'));
SELECT pg_temp.refused('a player accepts another player''s request', 'player', pg_temp.move('request', 'outsider', 'status = ''joined'''), pg_temp.has('request', 'outsider', 'joined'), pg_temp.enter('request', 'outsider', 'requested') || ';' || pg_temp.enter('request', 'player', 'joined'));
SELECT pg_temp.refused('an invited player of the wrong gender accepts', 'player', pg_temp.move('women only', 'player', 'status = ''joined'''), pg_temp.has('women only', 'player', 'joined'), pg_temp.enter('women only', 'player', 'pending'));
SELECT pg_temp.refused('an invited player accepts a finished game', 'player', pg_temp.move('finished', 'player', 'status = ''joined'''), pg_temp.has('finished', 'player', 'joined'), pg_temp.enter('finished', 'player', 'pending'));
SELECT pg_temp.refused('a guest joins', 'guest', pg_temp.enter('open', 'player', 'joined'), pg_temp.has('open', 'player', 'joined'));

SELECT pg_temp.works('a player joins an open game', 'player', pg_temp.enter('open', 'player', 'joined'), pg_temp.has('open', 'player', 'joined'));
SELECT pg_temp.works('a player joins a game that started but is not over', 'player', pg_temp.enter('running', 'player', 'joined'), pg_temp.has('running', 'player', 'joined'));
SELECT pg_temp.works('a woman joins a women only game', 'woman', pg_temp.enter('women only', 'woman', 'joined'), pg_temp.has('women only', 'woman', 'joined'));
SELECT pg_temp.works('a player asks to join', 'player', pg_temp.enter('request', 'player', 'requested'), pg_temp.has('request', 'player', 'requested'));
SELECT pg_temp.works('a player waits for a full game', 'player', pg_temp.enter('full', 'player', 'waitlisted'), pg_temp.has('full', 'player', 'waitlisted'));
SELECT pg_temp.works('a player leaves the waiting list when a place opens', 'player', pg_temp.move('full', 'player', 'status = ''joined'''), pg_temp.has('full', 'player', 'joined'),
  pg_temp.enter('full', 'player', 'waitlisted') || ';' || pg_temp.move('full', 'extra1', 'status = ''left'''));
SELECT pg_temp.works('an invited player accepts ' || why, 'invited', pg_temp.move(kind, 'invited', 'status = ''joined'''), pg_temp.has(kind, 'invited', 'joined'), pg_temp.enter(kind, 'invited', 'pending'))
FROM (VALUES ('open', 'in an open game'), ('request', 'where the host must accept others'), ('private', 'in a private game'), ('private request', 'in a private game with approval')) c(kind, why);
SELECT pg_temp.works('an invited player declines', 'invited', pg_temp.move('private', 'invited', 'status = ''declined'', cancellation_reason = ''bad_timing'''), pg_temp.has('private', 'invited', 'declined'), pg_temp.enter('private', 'invited', 'pending'));
SELECT pg_temp.works('a player withdraws a request', 'player', pg_temp.move('request', 'player', 'status = ''left'''), pg_temp.has('request', 'player', 'left'), pg_temp.enter('request', 'player', 'requested'));
SELECT pg_temp.works('a player leaves', 'player', pg_temp.move('open', 'player', 'status = ''left'''), pg_temp.has('open', 'player', 'left'), pg_temp.enter('open', 'player', 'joined'));
SELECT pg_temp.works('a player who was ' || st || ' asks again', 'player', pg_temp.move('request', 'player', 'status = ''requested'''), pg_temp.has('request', 'player', 'requested'), pg_temp.enter('request', 'player', st))
  FROM unnest(ARRAY['left','refused','kicked','cancelled','declined']) st;
SELECT pg_temp.works('a player who left comes back to an open game', 'player', pg_temp.move('open', 'player', 'status = ''joined'', joined_at = now()'), pg_temp.has('open', 'player', 'joined'), pg_temp.enter('open', 'player', 'left'));
SELECT pg_temp.works('a player reports how the game went', 'player', pg_temp.move('finished', 'player', 'match_outcome = ''played'', feedback_completed = true'),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND feedback_completed)', pg_temp.g('finished'), pg_temp.person('player')), pg_temp.enter('finished', 'player', 'joined'));

-- The host --------------------------------------------------------------------
SELECT pg_temp.refused('the host adds ' || who || ' as confirmed', 'host', pg_temp.enter('open', who, 'joined'), pg_temp.has('open', who, 'joined')) FROM unnest(ARRAY['player','outsider']) who;
SELECT pg_temp.refused('the host confirms someone who is ' || st, 'host', pg_temp.move('open', 'player', 'status = ''joined'''), pg_temp.has('open', 'player', 'joined'), pg_temp.enter('open', 'player', st))
  FROM unnest(ARRAY['pending','declined','left','kicked','cancelled','waitlisted']) st;
SELECT pg_temp.refused('the host turns an invitation into a request, then accepts it', 'host', pg_temp.move('open', 'player', 'status = ''requested''') , pg_temp.has('open', 'player', 'requested'), pg_temp.enter('open', 'player', 'pending'));
SELECT pg_temp.refused('the host writes a request for someone', 'host', pg_temp.enter('open', 'player', 'requested'), pg_temp.has('open', 'player', 'requested'));
SELECT pg_temp.refused('the host gives a seat to someone else', 'host', pg_temp.move('open', 'player', format('player_id = %L', pg_temp.person('outsider'))), pg_temp.has('open', 'outsider', 'joined'), pg_temp.enter('open', 'player', 'joined'));
SELECT pg_temp.refused('the host accepts a request in a cancelled game', 'host', pg_temp.move('cancelled', 'player', 'status = ''joined'''), pg_temp.has('cancelled', 'player', 'joined'), pg_temp.enter('cancelled', 'player', 'requested'));
SELECT pg_temp.refused('the host writes how a player behaved', 'host', pg_temp.move('open', 'player', 'showed_up = false, star_rating = 1'),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L AND star_rating = 1)', pg_temp.g('open'), pg_temp.person('player')), pg_temp.enter('open', 'player', 'joined'));

SELECT pg_temp.works('the host creates a game and is in it', 'host',
  format('INSERT INTO match (id, sport_id, match_date, start_time, end_time, created_by, visibility, join_mode, format, location_type) VALUES (''f9000000-0000-4000-8000-000000000001'', %L, current_date + 3, ''10:00'', ''11:00'', %L, ''public'', ''request'', ''singles'', ''tbd'')', :'sport', pg_temp.person('host')),
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = ''f9000000-0000-4000-8000-000000000001'' AND player_id = %L AND is_host AND status = ''joined'')', pg_temp.person('host')));
SELECT pg_temp.works('the host invites', 'host', pg_temp.enter('private', 'invited', 'pending'), pg_temp.has('private', 'invited', 'pending'));
SELECT pg_temp.works('the host invites again someone who was ' || st, 'host', pg_temp.move('open', 'invited', 'status = ''pending'''), pg_temp.has('open', 'invited', 'pending'), pg_temp.enter('open', 'invited', st))
  FROM unnest(ARRAY['declined','left','refused','cancelled']) st;
SELECT pg_temp.works('the host cancels an invitation', 'host', pg_temp.move('open', 'invited', 'status = ''cancelled'''), pg_temp.has('open', 'invited', 'cancelled'), pg_temp.enter('open', 'invited', 'pending'));
SELECT pg_temp.works('the host accepts a request', 'host', pg_temp.move('request', 'player', 'status = ''joined'', joined_at = now()'), pg_temp.has('request', 'player', 'joined'), pg_temp.enter('request', 'player', 'requested'));
SELECT pg_temp.works('the host refuses a request', 'host', pg_temp.move('request', 'player', 'status = ''refused'''), pg_temp.has('request', 'player', 'refused'), pg_temp.enter('request', 'player', 'requested'));
SELECT pg_temp.works('the host removes a player', 'host', pg_temp.move('open', 'player', 'status = ''kicked'''), pg_temp.has('open', 'player', 'kicked'), pg_temp.enter('open', 'player', 'joined'));

-- Logging a game already played (community and group screens) ------------------
\set past f9000000-0000-4000-8000-000000000002
SELECT format('INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type, closed_at) VALUES (%L, %L, current_date - 1, ''00:00'', ''01:00'', ''UTC'', %L, ''private'', ''direct'', ''singles'', ''tbd'', now())', :'past', :'sport', pg_temp.person('host')) AS log_game,
       format('INSERT INTO match_participant (match_id, player_id, team_number, is_host, status) VALUES (%1$L, %2$L, 1, true, ''joined''), (%1$L, %3$L, 2, false, ''joined'') ON CONFLICT (match_id, player_id) DO NOTHING', :'past', pg_temp.person('host'), pg_temp.person('player')) AS log_players \gset
SELECT pg_temp.works('a player logs a game already played', 'host', :'log_game' || ';' || :'log_players',
  format('(SELECT count(*) = 2 AND bool_and(status = ''joined'') FROM match_participant WHERE match_id = %L)', :'past'));
SELECT pg_temp.refused('a logged game is reopened with its players', 'host', format('UPDATE match SET closed_at = NULL, match_date = current_date + 3 WHERE id = %L', :'past'),
  format('(SELECT closed_at IS NULL FROM match WHERE id = %L)', :'past'), :'log_game' || ';' || :'log_players');
SELECT pg_temp.refused('a logged game is moved to a future day', 'host', format('UPDATE match SET match_date = current_date + 3 WHERE id = %L', :'past'),
  format('(SELECT match_date > current_date FROM match WHERE id = %L)', :'past'), :'log_game' || ';' || :'log_players');
SELECT pg_temp.refused('players are added to a closed game set in the future', 'host',
  replace(:'log_game', 'current_date - 1', 'current_date + 3') || ';' || :'log_players',
  format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = %L AND player_id = %L)', :'past', pg_temp.person('player')));

-- The server ------------------------------------------------------------------
SELECT pg_temp.works('automatic games still seat their players', 'server', pg_temp.enter('request', 'player', 'joined'), pg_temp.has('request', 'player', 'joined'));
SELECT pg_temp.works('automatic games still invite', 'server', pg_temp.enter('request', 'player', 'pending'), pg_temp.has('request', 'player', 'pending'));

SELECT pg_temp.finish();
ROLLBACK;
