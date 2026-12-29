-- Who can decide a tournament game, undo its decision, or post the planning card that counts for it.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['organizer','co_organizer','anna','ben','outsider']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set cup e1000000-0000-4000-8000-000000000001
\set rega e2000000-0000-4000-8000-00000000000a
\set regb e2000000-0000-4000-8000-00000000000b
\set pairing e3000000-0000-4000-8000-000000000001
\set game e4000000-0000-4000-8000-000000000001
\set other_chat e5000000-0000-4000-8000-000000000001
INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, status, scheduling_funnel_enabled)
VALUES (:'cup', 'Test Cup', :'sport', 8, now() - interval '2 days', now() + interval '30 days', pg_temp.person('organizer'), 'in_progress', true);
INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (:'cup', pg_temp.person('co_organizer'), pg_temp.person('organizer'));
INSERT INTO tournament_registrations (id, tournament_id, user_id, status)
VALUES (:'rega', :'cup', pg_temp.person('anna'), 'registered'), (:'regb', :'cup', pg_temp.person('ben'), 'registered');
INSERT INTO tournament_matches (id, tournament_id, bracket_side, round_number, match_position, pool_number, player1_registration_id, player2_registration_id, deadline_override_at)
VALUES (:'pairing', :'cup', 'pool', 1, 1, 1, :'rega', :'regb', now() - interval '1 hour');
CREATE FUNCTION pg_temp.pairing_is(p_cond text) RETURNS text LANGUAGE sql AS
$$ SELECT format('EXISTS (SELECT 1 FROM tournament_matches WHERE id = %L AND %s)', 'e3000000-0000-4000-8000-000000000001', p_cond) $$;

-- The planned game of the pairing, created by anna --------------------------------------
CREATE FUNCTION pg_temp.planned(p_when interval, p_extra text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format($q$
    INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, format, location_type)
    SELECT %1$L, sport_id, (s AT TIME ZONE 'UTC')::date, (s AT TIME ZONE 'UTC')::time, ((s + interval '1 hour') AT TIME ZONE 'UTC')::time, 'UTC', %2$L, 'private', 'singles', 'tbd'
      FROM tournaments, (SELECT now() + %4$L::interval AS s) t WHERE id = 'e1000000-0000-4000-8000-000000000001';
    INSERT INTO match_participant (match_id, player_id, status) VALUES (%1$L, %3$L, 'joined');
    UPDATE match_participant SET team_number = CASE WHEN player_id = %2$L THEN 1 ELSE 2 END WHERE match_id = %1$L;
    UPDATE tournament_matches SET match_id = %1$L WHERE id = 'e3000000-0000-4000-8000-000000000001';
    %5$s
  $q$, 'e4000000-0000-4000-8000-000000000001', pg_temp.person('anna'), pg_temp.person('ben'), p_when, p_extra) $$;
SELECT pg_temp.refused(format('the creator of a planned game %s confirms a win for themselves', label), 'anna',
  format('INSERT INTO match_result (match_id, winning_team, is_verified, verified_at, submitted_by) VALUES (%L, 1, true, now(), %L)', :'game', pg_temp.person('anna')),
  pg_temp.pairing_is('winner_registration_id IS NOT NULL'), pg_temp.planned(w))
  FROM (VALUES ('to come', interval '3 days'), ('already played', interval '-5 hours')) x(label, w);
SELECT pg_temp.refused('the creator of a planned game confirms the score they already sent', 'anna',
  format('UPDATE match_result SET is_verified = true, verified_at = now() WHERE match_id = %L', :'game'),
  pg_temp.pairing_is('winner_registration_id IS NOT NULL'),
  pg_temp.planned(interval '-5 hours', format('INSERT INTO match_result (match_id, winning_team, is_verified, submitted_by) VALUES (%L, 1, false, %L);', :'game', pg_temp.person('anna'))));
SELECT pg_temp.works('a player sends the score of the game played and the pairing is decided', 'ben',
  format('SELECT submit_match_result_for_match(%L, %L, 1, ''[{"team1_score":6,"team2_score":3},{"team1_score":6,"team2_score":4}]''::jsonb)', :'game', pg_temp.person('ben')),
  pg_temp.pairing_is(format('winner_registration_id = %L', :'regb')), pg_temp.planned(interval '-5 hours'));

-- Undoing an automatic decision ----------------------------------------------------------
CREATE FUNCTION pg_temp.decided(p_action text) RETURNS text LANGUAGE sql AS $$
  SELECT format($q$
    UPDATE tournament_matches SET status = 'walkover', winner_registration_id = CASE WHEN %1$L = 'auto_walkover' THEN player1_registration_id END WHERE id = 'e3000000-0000-4000-8000-000000000001';
    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('tournament_match', 'e3000000-0000-4000-8000-000000000001', %1$L, %2$L, '{"rule":"one_sided"}');
  $q$, p_action, pg_temp.person('organizer')) $$;
SELECT pg_temp.refused(format('%s undoes a decision%s', who, note), who, format('SELECT id FROM lt_restore_tournament_match(%L%s)', :'pairing', arg),
  pg_temp.pairing_is('status = ''pending'''), pg_temp.decided('auto_walkover'))
  FROM unnest(ARRAY['anna','ben','outsider','guest']) who, (VALUES ('', ''), (' as if automatic', ', true')) x(note, arg);
SELECT pg_temp.works(format('%s undoes a decision%s and time is given back', who, note), who, format('SELECT id FROM lt_restore_tournament_match(%L%s)', :'pairing', arg),
  pg_temp.pairing_is('status = ''pending'' AND deadline_override_at > now() + interval ''71 hours'''), pg_temp.decided('auto_walkover'))
  FROM unnest(ARRAY['organizer','co_organizer']) who, (VALUES ('', ''), (' as if automatic', ', true')) x(note, arg);
SELECT pg_temp.works('a real score undoes a double forfeit by itself', 'ben',
  format('SELECT submit_match_result_for_match(%L, %L, 1, ''[{"team1_score":6,"team2_score":3},{"team1_score":6,"team2_score":4}]''::jsonb)', :'game', pg_temp.person('ben')),
  pg_temp.pairing_is(format('status = ''completed'' AND winner_registration_id = %L', :'regb')),
  pg_temp.planned(interval '-5 hours', pg_temp.decided('auto_double_forfeit')));

-- Planning cards --------------------------------------------------------------------------
\set card 'SELECT lt_post_system_match_organizer_card(''e3000000-0000-4000-8000-000000000001'')'
INSERT INTO conversation (id, conversation_type, created_by) VALUES (:'other_chat', 'group', pg_temp.person('anna'));
INSERT INTO conversation_participant (conversation_id, player_id) SELECT :'other_chat', pg_temp.person(w) FROM unnest(ARRAY['anna','outsider']) w;
CREATE FUNCTION pg_temp.pairing_chat() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT id FROM conversation WHERE tournament_match_id = 'e3000000-0000-4000-8000-000000000001' $$;
CREATE FUNCTION pg_temp.system_card() RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT id FROM message WHERE conversation_id = pg_temp.pairing_chat() AND message_type = 'match_organizer' AND metadata->>'posted_by' = 'system' AND id <> 'e6000000-0000-4000-8000-000000000001' $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.post(p_who text, p_chat text, p_meta jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO message (id, conversation_id, sender_id, content, message_type, metadata, created_at) VALUES (%L, %s, %L, ''card'', ''match_organizer'', %L, now() + interval ''1 minute'')',
                'e6000000-0000-4000-8000-000000000001', p_chat, pg_temp.person(p_who), p_meta) $$;
SELECT jsonb_build_object('kind','match_organizer','posted_by','player','sport_id',:'sport','format','singles','participant_ids',
         jsonb_build_array(pg_temp.person('anna'), pg_temp.person('ben')), 'options', jsonb_build_array(jsonb_build_object('slot_start', now() + interval '3 days', 'free_count', 9, 'option_key', 'x'))) AS honest \gset
SELECT :'honest'::jsonb || jsonb_build_object('tournament_match_id', :'pairing') AS forged \gset
SELECT :'honest'::jsonb || '{"tournament_match_id":"not a number"}' AS broken \gset

\set ben_voted :card '; INSERT INTO match_time_vote (message_id, player_id, option_index) SELECT pg_temp.system_card(), pg_temp.person(''ben''), 0'
\set ben_counts 'COALESCE((lt_side_signals(''e3000000-0000-4000-8000-000000000001'', ''e2000000-0000-4000-8000-00000000000b'')->>''reactivity'')::int, 0) = 0'
SELECT pg_temp.works('a vote on the card of the game counts', 'ben',
  'INSERT INTO match_time_vote (message_id, player_id, option_index) SELECT pg_temp.system_card(), pg_temp.person(''ben''), 0', 'NOT (' || :'ben_counts' || ')', :'card');
SELECT pg_temp.refused(format('%s makes that vote disappear with a card posted in %s', who, place), who, pg_temp.post(who, chat, :'forged'::jsonb || extra), :'ben_counts', :'ben_voted')
  FROM (VALUES ('outsider', 'another chat', quote_literal(:'other_chat')), ('anna', 'another chat', quote_literal(:'other_chat')), ('anna', 'the chat of the game', 'pg_temp.pairing_chat()')) x(who, place, chat),
       (VALUES ('{}'::jsonb), ('{"posted_by":"system"}')) y(extra);
SELECT pg_temp.refused('a card with a wrong number stops the count for everyone', 'outsider', pg_temp.post('outsider', quote_literal(:'other_chat'), :'broken'),
  'EXISTS (SELECT 1 FROM message WHERE metadata->>''tournament_match_id'' = ''not a number'')');
SELECT pg_temp.refused('a player posts the card of Rallia before Rallia does', 'anna', pg_temp.post('anna', 'pg_temp.pairing_chat()', :'forged'::jsonb || '{"posted_by":"system"}'),
  format('EXISTS (SELECT 1 FROM message m JOIN conversation c ON c.id = m.conversation_id WHERE c.tournament_match_id = %L AND m.sender_id = %L AND m.metadata->>''posted_by'' = ''system'')', :'pairing', pg_temp.person('anna')),
  format('SELECT lt_get_or_create_tournament_round_chat_unchecked(%L)', :'pairing'));
SELECT pg_temp.refused('a player plans the game alone from a card they wrote', 'anna', format('SELECT lt_funnel_book_mutual_option(%L, 0)', 'e6000000-0000-4000-8000-000000000001'),
  pg_temp.pairing_is('match_id IS NOT NULL'),
  :'card' || '; UPDATE tournament_matches SET deadline_override_at = now() + interval ''9 days''; ' || pg_temp.post('anna', 'pg_temp.pairing_chat()', :'forged'::jsonb));
SELECT pg_temp.works(format('a player posts their own suggestions in %s', place), 'anna', pg_temp.post('anna', chat, :'honest'),
  'EXISTS (SELECT 1 FROM message WHERE id = ''e6000000-0000-4000-8000-000000000001'')', :'card')
  FROM (VALUES ('a group', quote_literal(:'other_chat')), ('the chat of the game', 'pg_temp.pairing_chat()')) x(place, chat);

SELECT pg_temp.finish();
ROLLBACK;
