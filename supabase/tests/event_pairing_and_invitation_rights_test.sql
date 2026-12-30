-- Who plans an official game and with whom, when a vote was given, and who is let in or invited.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['boss','helper','anna','ben','friend','outsider','out','back','root']) n;
SELECT pg_temp.add_person('p' || i) FROM generate_series(1, 55) i;
INSERT INTO admin (id, role) VALUES (pg_temp.person('root'), 'super_admin');
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
INSERT INTO player_sport (player_id, sport_id, is_active) SELECT id, :'sport', true FROM person ON CONFLICT (player_id, sport_id) DO UPDATE SET is_active = true;

\set cup e1000000-0000-4000-8000-000000000011
\set pairing e3000000-0000-4000-8000-000000000011
\set game e4000000-0000-4000-8000-000000000011
\set league e6000000-0000-4000-8000-000000000011
\set round e7000000-0000-4000-8000-000000000011
\set cup_card e8000000-0000-4000-8000-000000000011
\set league_card e8000000-0000-4000-8000-000000000012
\set group_card e8000000-0000-4000-8000-000000000013
INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, status, scheduling_funnel_enabled)
VALUES (:'cup', 'Test Cup', :'sport', 128, now() - interval '2 days', now() + interval '30 days', pg_temp.person('boss'), 'in_progress', true),
       ('e1000000-0000-4000-8000-000000000012', 'Open Cup', :'sport', 128, now() + interval '9 days', now() + interval '30 days', pg_temp.person('boss'), 'registration_open', true);
INSERT INTO tournament_registrations (id, tournament_id, user_id, status)
VALUES ('e2000000-0000-4000-8000-00000000001a', :'cup', pg_temp.person('anna'), 'registered'), ('e2000000-0000-4000-8000-00000000001b', :'cup', pg_temp.person('ben'), 'registered');
INSERT INTO tournament_matches (id, tournament_id, bracket_side, round_number, match_position, pool_number, player1_registration_id, player2_registration_id, deadline_override_at)
VALUES (:'pairing', :'cup', 'pool', 1, 1, 1, 'e2000000-0000-4000-8000-00000000001a', 'e2000000-0000-4000-8000-00000000001b', now() + interval '20 days');
INSERT INTO leagues (id, name, sport_id, organizer_id, visibility, join_mode, status, version)
VALUES (:'league', 'Test League', :'sport', pg_temp.person('boss'), 'public', 'open', 'active', 1);
INSERT INTO seasons (id, league_id, name, start_date, end_date, status) VALUES (:'league', :'league', 'S', current_date, current_date + 60, 'open');
INSERT INTO sessions (id, season_id, name, scheduled_at, timezone, status, sheet_published_at) VALUES (:'league', :'league', 'Week 1', now() + interval '1 day', 'UTC', 'published', now());
INSERT INTO session_matches (id, session_id, team_a_user_ids, team_b_user_ids) VALUES (:'round', :'league', ARRAY[pg_temp.person('anna')], ARRAY[pg_temp.person('ben')]);
INSERT INTO league_invite_links (league_id, token, created_by) VALUES (:'league', 'organizer link', pg_temp.person('boss'));

INSERT INTO conversation (id, conversation_type, created_by) VALUES (:'group_card', 'group', pg_temp.person('anna'));
INSERT INTO conversation_participant (conversation_id, player_id) SELECT :'group_card', pg_temp.person(w) FROM unnest(ARRAY['anna','ben','friend']) w;
SELECT lt_get_or_create_tournament_round_chat_unchecked(:'pairing') AS cup_chat, lt_get_or_create_session_pairing_chat_unchecked(:'round') AS league_chat \gset
DELETE FROM message WHERE conversation_id IN (:'cup_chat', :'league_chat');
SELECT date_trunc('hour', now()) + interval '3 days' AS slot \gset
INSERT INTO message (id, conversation_id, sender_id, content, message_type, metadata)
SELECT c.card::uuid, c.chat::uuid, pg_temp.person('anna'), 'card', 'match_organizer',
       jsonb_build_object('kind', 'match_organizer', 'posted_by', 'system', 'tournament_match_id', c.tm, 'sport_id', :'sport', 'format', 'singles',
         'participant_ids', jsonb_build_array(pg_temp.person('anna'), pg_temp.person('ben')), 'created_match_id', NULL, 'confirmed_option_index', NULL,
         'options', jsonb_build_array(jsonb_build_object('slot_start', :'slot'::timestamptz, 'free_count', 1, 'option_key', 'kept')))
  FROM (VALUES (:'cup_card', :'cup_chat', :'pairing'), (:'league_card', :'league_chat', NULL), (:'group_card', :'group_card', NULL)) c(card, chat, tm);

CREATE FUNCTION pg_temp.votes(p_card uuid, p_who text[], p_ago interval DEFAULT '0') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_time_vote (message_id, player_id, option_index, created_at) SELECT %L, id, 0, now() - %L::interval FROM person WHERE name = ANY (%L)', p_card, p_ago, p_who) $$;

-- When a vote was given ---------------------------------------------------------------
SELECT pg_temp.refused('a player gives a vote another date', 'ben',
  format('INSERT INTO match_time_vote (message_id, player_id, option_index, created_at) VALUES (%L, %L, 0, %L)', :'cup_card', pg_temp.person('ben'), d),
  format('EXISTS (SELECT 1 FROM match_time_vote WHERE player_id = %L AND created_at <> now())', pg_temp.person('ben')))
  FROM unnest(ARRAY[now() - interval '5 days', now() + interval '5 days']) d;
SELECT pg_temp.works('a player votes', 'ben',
  format('INSERT INTO match_time_vote (message_id, player_id, option_index) VALUES (%L, %L, 0)', :'cup_card', pg_temp.person('ben')),
  format('EXISTS (SELECT 1 FROM match_time_vote WHERE player_id = %L AND created_at = now())', pg_temp.person('ben')));
SELECT pg_temp.works('a player takes their vote back', 'ben', format('DELETE FROM match_time_vote WHERE player_id = %L', pg_temp.person('ben')),
  'NOT EXISTS (SELECT 1 FROM match_time_vote)', pg_temp.votes(:'cup_card', '{ben}'));

-- Who works out the suggested times again ----------------------------------------------
\set redone 'EXISTS (SELECT 1 FROM message WHERE id = ''e8000000-0000-4000-8000-000000000011'' AND metadata ? ''options_generated_at'')'
SELECT pg_temp.refused(format('%s works out the times of a game again as %s', who, label), who,
  format('SELECT lt_regenerate_system_organizer_card(%L, %s)', :'pairing', actor), :'redone')
  FROM unnest(ARRAY['outsider','boss','guest']) who, (VALUES ('nobody', 'NULL'), ('a player', quote_literal(pg_temp.person('anna')))) x(label, actor);
SELECT pg_temp.works(format('%s works out the times again and the votes keep their date', who), who,
  format('SELECT lt_regenerate_system_organizer_card(%L, %L)', :'pairing', pg_temp.person(who)),
  :'redone' || ' AND (SELECT count(*) FROM match_time_vote WHERE created_at = now() - interval ''2 days'') = 2', pg_temp.votes(:'cup_card', '{anna,ben}', '2 days'))
  FROM unnest(ARRAY['anna','ben']) who;
SELECT pg_temp.refused('a player says the other one changed their hours', 'anna', format('SELECT lt_regenerate_system_organizer_card(%L, %L)', :'pairing', pg_temp.person('ben')),
  'EXISTS (SELECT 1 FROM message WHERE metadata->>''system_note'' = ''availability_updated'' AND metadata->>''actor_name'' = ''ben'')');

-- Who an official game is played with ----------------------------------------------------
CREATE FUNCTION pg_temp.plan(p_card uuid, p_who text[], p_slot timestamptz) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT create_casual_match(p_sport_id => %L, p_slot_start => %L, p_player_ids => %L, p_source_message_id => %L, p_option_index => 0)',
                (SELECT id FROM sport WHERE name = 'tennis'), p_slot, (SELECT array_agg(id) FROM person WHERE name = ANY (p_who)), p_card) $$;
\set linked 'EXISTS (SELECT 1 FROM tournament_matches WHERE id = ''e3000000-0000-4000-8000-000000000011'' AND match_id IS NOT NULL) OR EXISTS (SELECT 1 FROM session_matches WHERE id = ''e7000000-0000-4000-8000-000000000011'' AND match_id IS NOT NULL)'
SELECT pg_temp.refused(format('a player plans their %s game %s', event, label), 'anna', pg_temp.plan(card::uuid, who, at), :'linked', setup)
  FROM (VALUES ('tournament', :'cup_card', :'cup_chat'), ('league', :'league_card', :'league_chat')) e(event, card, chat),
  LATERAL (VALUES
    ('alone', '{anna}'::text[], :'slot'::timestamptz, 'SELECT 1'),
    ('alone at a time nobody proposed', '{anna}', :'slot'::timestamptz + interval '1 day', 'SELECT 1'),
    ('with someone else', '{anna,friend}', :'slot'::timestamptz,
       format('INSERT INTO conversation_participant (conversation_id, player_id) VALUES (%L, %L); %s', chat, pg_temp.person('friend'), pg_temp.votes(card::uuid, '{anna,ben,friend}')))) x(label, who, at, setup);
SELECT pg_temp.works(format('two players plan their %s game', event), 'anna', pg_temp.plan(card::uuid, '{anna,ben}', :'slot'),
  format('(%s) AND (SELECT count(*) FROM match_participant p JOIN match m ON m.id = p.match_id WHERE m.created_by = %L AND p.status = ''joined'') = 2', :'linked', pg_temp.person('anna')),
  pg_temp.votes(card::uuid, '{anna,ben}'))
  FROM (VALUES ('tournament', :'cup_card'), ('league', :'league_card')) e(event, card);
SELECT pg_temp.works('a group plans a game of their own', 'anna', pg_temp.plan(:'group_card', '{anna,friend}', :'slot'),
  format('EXISTS (SELECT 1 FROM match_participant WHERE player_id = %L AND status = ''joined'')', pg_temp.person('friend')), pg_temp.votes(:'group_card', '{anna,friend}'));

CREATE FUNCTION pg_temp.official(p_event text, p_extra text DEFAULT 'SELECT 1') RETURNS text LANGUAGE sql AS $$
  SELECT format($q$
    INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, format, location_type, join_mode)
    VALUES (%1$L, %2$L, current_date + 3, '10:00', '11:00', 'UTC', %3$L, 'public', 'doubles', 'tbd', 'direct');
    INSERT INTO match_participant (match_id, player_id, status) VALUES (%1$L, %4$L, 'joined');
    %5$s; %6$s $q$,
    'e4000000-0000-4000-8000-000000000011', (SELECT id FROM sport WHERE name = 'tennis'), pg_temp.person('anna'), pg_temp.person('ben'),
    CASE p_event WHEN 'tournament' THEN 'UPDATE tournament_matches SET match_id = ''e4000000-0000-4000-8000-000000000011'' WHERE id = ''e3000000-0000-4000-8000-000000000011'''
                 WHEN 'league' THEN 'UPDATE session_matches SET match_id = ''e4000000-0000-4000-8000-000000000011'' WHERE id = ''e7000000-0000-4000-8000-000000000011''' ELSE 'SELECT 1' END, p_extra) $$;
CREATE FUNCTION pg_temp.seat(p_who text, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO match_participant (match_id, player_id, status) VALUES (''e4000000-0000-4000-8000-000000000011'', %L, %L)', pg_temp.person(p_who), p_status) $$;
CREATE FUNCTION pg_temp.seated(p_who text, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM match_participant WHERE match_id = ''e4000000-0000-4000-8000-000000000011'' AND player_id = %L AND status = %L)', pg_temp.person(p_who), p_status) $$;
SELECT pg_temp.refused(format('the host invites a third person in a %s game', event), 'anna', pg_temp.seat('friend', 'pending'), pg_temp.seated('friend', 'pending'), pg_temp.official(event))
  FROM unnest(ARRAY['tournament','league']) event;
SELECT pg_temp.refused(format('someone %s a %s game that is not theirs', st, event), 'friend', pg_temp.seat('friend', st), pg_temp.seated('friend', st), pg_temp.official(event))
  FROM unnest(ARRAY['tournament','league']) event, unnest(ARRAY['joined','requested','waitlisted']) st;
SELECT pg_temp.refused('someone invited before accepts once the game is official', 'friend',
  format('UPDATE match_participant SET status = ''joined'' WHERE match_id = %L AND player_id = %L', :'game', pg_temp.person('friend')), pg_temp.seated('friend', 'joined'),
  pg_temp.official('tournament', pg_temp.seat('friend', 'pending')));
SELECT pg_temp.works('someone invited before says no', 'friend',
  format('UPDATE match_participant SET status = ''declined'' WHERE match_id = %L AND player_id = %L', :'game', pg_temp.person('friend')), pg_temp.seated('friend', 'declined'),
  pg_temp.official('tournament', pg_temp.seat('friend', 'pending')));
SELECT pg_temp.works('the opponent leaves, then comes back', 'ben',
  format('UPDATE match_participant SET status = ''left'' WHERE match_id = %1$L AND player_id = %2$L; UPDATE match_participant SET status = ''joined'' WHERE match_id = %1$L AND player_id = %2$L', :'game', pg_temp.person('ben')),
  pg_temp.seated('ben', 'joined'), pg_temp.official('tournament'));
SELECT pg_temp.works('the host invites someone in a game of their own', 'anna', pg_temp.seat('friend', 'pending'), pg_temp.seated('friend', 'pending'), pg_temp.official('none'));

-- A time only one side gave cannot be booked in one tap ------------------------------------
SELECT pg_temp.refused('a player books a time they added themselves', 'anna',
  format('SELECT match_organizer_add_custom_option(%1$L, %2$L); SELECT lt_funnel_book_mutual_option(%1$L, i) FROM generate_series(0, 1) i', :'cup_card', :'slot'::timestamptz + interval '1 day'), :'linked');

-- A suspended member who leaves -----------------------------------------------------------
CREATE FUNCTION pg_temp.member(p_who text, p_status text, p_until interval, p_mode text DEFAULT 'open') RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE leagues SET join_mode = %L WHERE id = %L; INSERT INTO league_members (league_id, user_id, role, status, suspended_at, suspended_until, suspended_reason) VALUES (%L, %L, ''member'', %L, now() - interval ''9 days'', now() + %L::interval, ''r'')',
                p_mode, 'e6000000-0000-4000-8000-000000000011', 'e6000000-0000-4000-8000-000000000011', pg_temp.person(p_who), p_status, p_until) $$;
CREATE FUNCTION pg_temp.member_is(p_who text, p_status text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM league_members WHERE league_id = ''e6000000-0000-4000-8000-000000000011'' AND user_id = %L AND status = ANY (%L::league_member_status[]))', pg_temp.person(p_who), p_status) $$;
\set leave 'SELECT league_leave(''e6000000-0000-4000-8000-000000000011''); '
SELECT pg_temp.refused(format('a member suspended %s leaves and comes back %s', label, how), 'out', :'leave' || way, pg_temp.member_is('out', '{active,pending}'), pg_temp.member('out', 'suspended', until, mode))
  FROM (VALUES ('for good', NULL::interval), ('for a week', '7 days')) s(label, until),
       (VALUES ('to an open league', 'open', 'SELECT league_join(''e6000000-0000-4000-8000-000000000011'')'),
               ('by asking', 'approval', 'SELECT league_join(''e6000000-0000-4000-8000-000000000011'')'),
               ('with the organizer link', 'open', 'SELECT league_join_via_invite(''organizer link'')')) w(how, mode, way);
SELECT pg_temp.works('a suspended member leaves', 'out', :'leave', pg_temp.member_is('out', '{inactive}'), pg_temp.member('out', 'suspended', NULL));
SELECT pg_temp.works(format('a member whose suspension is over comes back %s', how), 'back', way, pg_temp.member_is('back', '{active}'), pg_temp.member('back', 'inactive', '-1 day'))
  FROM (VALUES ('to an open league', 'SELECT league_join(''e6000000-0000-4000-8000-000000000011'')'), ('with the organizer link', 'SELECT league_join_via_invite(''organizer link'')')) w(how, way);
SELECT pg_temp.works('a member who left comes back', 'back', :'leave' || 'SELECT league_join(''e6000000-0000-4000-8000-000000000011'')', pg_temp.member_is('back', '{active}'),
  format('INSERT INTO league_members (league_id, user_id, role, status) VALUES (%L, %L, ''member'', ''active'')', :'league', pg_temp.person('back')));
SELECT pg_temp.works('the organizer lets a suspended member who left come back', 'boss', format('SELECT league_invite_members(%L, ARRAY[%L]::uuid[])', :'league', pg_temp.person('out')),
  pg_temp.member_is('out', '{pending}') || format(' AND NOT EXISTS (SELECT 1 FROM league_members WHERE user_id = %L AND suspended_at IS NOT NULL)', pg_temp.person('out')), pg_temp.member('out', 'inactive', NULL));

-- How many invitations an organizer sends in a day ------------------------------------------
CREATE FUNCTION pg_temp.invites(p_event text, p_from int, p_to int) RETURNS text LANGUAGE sql AS $$
  SELECT format(CASE p_event WHEN 'league' THEN 'SELECT league_invite_members(''e6000000-0000-4000-8000-000000000011'', %L)' ELSE 'SELECT tournament_invite_players(''e1000000-0000-4000-8000-000000000012'', %L)' END,
                (SELECT array_agg(pg_temp.person('p' || i)) FROM generate_series(p_from, p_to) i)) $$;
\set invited '((SELECT count(*) FROM league_members WHERE invited_by IS NOT NULL) + (SELECT count(*) FROM tournament_registrations WHERE invited_by IS NOT NULL))'
SELECT pg_temp.refused(format('an organizer sends 55 %s invitations at once', event), 'boss', pg_temp.invites(event, 1, 55), :'invited' || ' > 50') FROM unnest(ARRAY['league','tournament']) event;
SELECT pg_temp.refused('an organizer goes over the limit with a second event', 'boss', pg_temp.invites('league', 1, 30) || ';' || pg_temp.invites('tournament', 1, 30), :'invited' || ' > 50');
SELECT pg_temp.refused('an organizer who reached the limit sends one more', 'boss', pg_temp.invites('league', 51, 51), :'invited' || ' > 0',
  format('INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id) SELECT ''membership'', gen_random_uuid(), ''invite_member'', %L FROM generate_series(1, 50)', pg_temp.person('boss')));
SELECT pg_temp.works(format('an organizer sends 50 %s invitations', event), 'boss', pg_temp.invites(event, 1, 50), :'invited' || ' = 50') FROM unnest(ARRAY['league','tournament']) event;
SELECT pg_temp.works('an organizer invites again the next day', 'boss', pg_temp.invites('league', 1, 1), :'invited' || ' = 1',
  format('INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, occurred_at) SELECT ''membership'', gen_random_uuid(), ''invite_member'', %L, now() - interval ''25 hours'' FROM generate_series(1, 50)', pg_temp.person('boss')));
SELECT pg_temp.works('a super admin sends 55 invitations', 'root', pg_temp.invites('tournament', 1, 55), :'invited' || ' = 55');

-- Who reads the fee rate of an organizer -----------------------------------------------------
INSERT INTO organizer_fee_override (organizer_id, pct_bps, flat_cents, cap_cents) VALUES (pg_temp.person('boss'), 123, 0, 1000);
CREATE FUNCTION pg_temp.rate(p_who text) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM resolve_service_fee_policy(%L)', pg_temp.person(p_who)) $$;
SELECT pg_temp.reads(format('%s reads the rate of an organizer', who), who, pg_temp.rate('boss'), 0) FROM unnest(ARRAY['guest','outsider']) who;
SELECT pg_temp.reads(format('%s reads the rate of an organizer', who), who, pg_temp.rate('boss') || ' WHERE pct_bps = 123', 1) FROM unnest(ARRAY['boss','server']) who;
SELECT pg_temp.reads('an organizer without a special rate reads their own', 'anna', pg_temp.rate('anna'), 1);
SELECT pg_temp.works('a player gets the price of a paid tournament', 'outsider',
  'SELECT set_config(''test.quote'', tournament_fee_quote(''e1000000-0000-4000-8000-000000000012'')::text, true)', 'length(current_setting(''test.quote'', true)) > 5',
  'UPDATE tournaments SET entry_fee_cents = 2000 WHERE id = ''e1000000-0000-4000-8000-000000000012''');

SELECT pg_temp.finish();
ROLLBACK;
