-- What each person reads of a tournament or a league, and what they can do in it, by a direct request.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['boss','helper','one','two','three','asker','invitee','unpaid','quitter','ousted','ousted_partner','forfeiter','member','reader','outsider']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
INSERT INTO player_sport (player_id, sport_id, is_active) SELECT id, :'sport', true FROM person ON CONFLICT (player_id, sport_id) DO UPDATE SET is_active = true;
SET LOCAL session_replication_role = replica;
INSERT INTO network (id, name, network_type_id, created_by, is_private)
SELECT 'fd000000-0000-4000-8000-000000000001', 'Club', id, pg_temp.person('boss'), true FROM network_type WHERE name = 'community';
INSERT INTO network_member (network_id, player_id, status, role) VALUES ('fd000000-0000-4000-8000-000000000001', pg_temp.person('member'), 'active', 'member');

CREATE TEMP TABLE ev (kind text PRIMARY KEY, id uuid DEFAULT gen_random_uuid());
INSERT INTO ev (kind) VALUES ('public open'),('public going'),('private open'),('private approval'),('private going'),('community'),('draft'),('public paid'),('private paid'),('doubles'),('pickleball');
CREATE FUNCTION pg_temp.e(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM ev WHERE kind = p_kind $$;
INSERT INTO tournaments (id, name, sport_id, max_participants, start_date, end_date, organizer_id, visibility, status, registration_mode, entry_format, entry_fee_cents, network_id, match_format, points_per_game, version, scheduling_funnel_enabled)
SELECT id, kind, :'sport', 16, now() + interval '9 days', now() + interval '20 days', pg_temp.person('boss'),
       (CASE WHEN kind LIKE 'private%' THEN 'private' WHEN kind = 'community' THEN 'community' ELSE 'public' END)::tournament_visibility,
       (CASE WHEN kind LIKE '%going' OR kind = 'pickleball' THEN 'in_progress' WHEN kind = 'draft' THEN 'draft' ELSE 'registration_open' END)::tournament_status,
       (CASE WHEN kind = 'private approval' THEN 'approval' ELSE 'open' END)::tournament_registration_mode,
       (CASE WHEN kind = 'doubles' THEN 'doubles' ELSE 'singles' END)::entry_format,
       CASE WHEN kind LIKE '%paid' THEN 2000 ELSE 0 END, CASE WHEN kind = 'community' THEN 'fd000000-0000-4000-8000-000000000001'::uuid END,
       'two_of_three', CASE WHEN kind = 'pickleball' THEN 11 END, 1, true
  FROM ev;
INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) SELECT id, pg_temp.person('helper'), pg_temp.person('boss') FROM ev;
INSERT INTO tournament_registrations (tournament_id, user_id, partner_user_id, status, invited_by, forfeited_at, withdrawn_at)
SELECT e.id, pg_temp.person(w.who), CASE WHEN w.who = 'ousted' AND e.kind = 'doubles' THEN pg_temp.person('ousted_partner') END, w.st::registration_status,
       CASE WHEN w.who = 'invitee' THEN pg_temp.person('boss') END, CASE WHEN w.who = 'forfeiter' THEN now() END, CASE WHEN w.st IN ('withdrawn','disqualified') THEN now() END
  FROM ev e CROSS JOIN (VALUES ('one','registered'),('two','registered'),('three','registered'),('asker','pending'),('invitee','pending'),('unpaid','payment_pending'),
                               ('quitter','withdrawn'),('ousted','disqualified'),('forfeiter','disqualified')) w(who, st)
 WHERE e.kind <> 'draft';
CREATE FUNCTION pg_temp.reg(p_kind text, p_who text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM tournament_registrations WHERE tournament_id = pg_temp.e(p_kind) AND user_id = pg_temp.person(p_who) $$;
INSERT INTO tournament_matches (id, tournament_id, round_number, match_position, bracket_side, player1_registration_id, player2_registration_id, status)
SELECT md5(kind || 'pairing')::uuid, pg_temp.e(kind), 1, 1, 'main', pg_temp.reg(kind,'one'), pg_temp.reg(kind,'two'), 'pending' FROM unnest(ARRAY['public going','private going','pickleball']) kind;
INSERT INTO tournament_phase_availability (tournament_id, bracket_side, round_number, player_id, outcome, hours_in_window, grid_snapshot)
SELECT pg_temp.e(kind), 'main', 1, pg_temp.person(who), 'edited', 4, '[{"day":"monday","hour":18}]' FROM unnest(ARRAY['public going','private going']) kind CROSS JOIN unnest(ARRAY['one','two','three']) who;
INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type)
VALUES ('fd000000-0000-4000-8000-000000000002', :'sport', current_date + 3, '10:00', '11:00', 'UTC', pg_temp.person('one'), 'private', 'request', 'singles', 'tbd');
INSERT INTO lt_pairing_booking (tournament_match_id, match_id, booked_by, tentative_until) VALUES (md5('public goingpairing')::uuid, 'fd000000-0000-4000-8000-000000000002', pg_temp.person('one'), now() + interval '1 day');
INSERT INTO ranking_season (id, code, label, starts_at, ends_at) VALUES ('fd000000-0000-4000-8000-000000000003', 'test', 'Test', '2001-01-01', '2001-02-01');
INSERT INTO tournament_ranking_points (season_id, tournament_id, registration_id, user_id, sport_id, placement, points, multiplier)
SELECT 'fd000000-0000-4000-8000-000000000003', pg_temp.e(kind), pg_temp.reg(kind,'one'), pg_temp.person('one'), :'sport', 'champion', 100, 1 FROM unnest(ARRAY['public going','private going']) kind;
INSERT INTO tournament_invite_links (tournament_id, token, created_by, kind) SELECT id, 'tok ' || kind, pg_temp.person('boss'), 'organizer' FROM ev;

CREATE TEMP TABLE lg (kind text PRIMARY KEY, id uuid DEFAULT gen_random_uuid(), season uuid DEFAULT gen_random_uuid());
INSERT INTO lg (kind) VALUES ('public'),('private'),('private approval');
CREATE FUNCTION pg_temp.l(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM lg WHERE kind = p_kind $$;
CREATE FUNCTION pg_temp.s(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT season FROM lg WHERE kind = p_kind $$;
INSERT INTO leagues (id, name, sport_id, organizer_id, visibility, join_mode, status, version)
SELECT id, kind, :'sport', pg_temp.person('boss'), split_part(kind,' ',1)::tournament_visibility, (CASE WHEN kind LIKE '%approval' THEN 'approval' ELSE 'open' END)::tournament_registration_mode, 'active', 1 FROM lg;
INSERT INTO seasons (id, league_id, name, start_date, end_date, status) SELECT season, id, 'S', current_date, current_date + 60, 'open' FROM lg;
INSERT INTO league_members (league_id, user_id, role, status, invited_by, suspended_at, suspended_reason)
SELECT lg.id, pg_temp.person(w.who), (CASE WHEN w.who = 'helper' THEN 'co_organizer' ELSE 'member' END)::league_role, w.st::league_member_status,
       CASE WHEN w.who = 'invitee' THEN pg_temp.person('boss') END, CASE WHEN w.st = 'suspended' THEN now() END, CASE WHEN w.st = 'suspended' THEN 'a private reason' END
  FROM lg CROSS JOIN (VALUES ('helper','active'),('one','active'),('two','active'),('asker','pending'),('invitee','pending'),('ousted','suspended'),('quitter','inactive')) w(who, st);
INSERT INTO season_members (season_id, user_id, status)
SELECT lg.season, pg_temp.person(w.who), w.st::season_member_status FROM lg
 CROSS JOIN (VALUES ('one','enrolled'),('two','enrolled'),('unpaid','payment_pending'),('quitter','withdrawn'),('ousted','disqualified'),('asker','pending')) w(who, st);
INSERT INTO league_invite_links (league_id, token, created_by) SELECT id, 'tok ' || kind, pg_temp.person('boss') FROM lg;
SET LOCAL session_replication_role = origin;
GRANT SELECT ON ev, lg TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.of(p_table text, p_kind text, p_more text DEFAULT 'true') RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM %I WHERE tournament_id = %L AND %s', p_table, pg_temp.e(p_kind), p_more) $$;
CREATE FUNCTION pg_temp.others(p_who text, p_column text DEFAULT 'user_id') RETURNS text LANGUAGE sql AS $$ SELECT format('%I <> %L', p_column, coalesce((SELECT id FROM person WHERE name = p_who), gen_random_uuid())) $$;
CREATE FUNCTION pg_temp.entered(p_kind text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM tournament_registrations WHERE tournament_id = %L AND %L IN (user_id, partner_user_id) AND status IN (''registered'',''pending'',''payment_pending''))', pg_temp.e(p_kind), pg_temp.person(p_who)) $$;

-- Who opens a tournament ------------------------------------------------------------------
SELECT pg_temp.reads(who || ' opens the ' || kind || ' tournament', who, format('SELECT 1 FROM tournaments WHERE id = %L', pg_temp.e(kind)), n)
  FROM (VALUES ('private going','boss',1),('private going','helper',1),('private going','one',1),('private going','forfeiter',1),('private going','unpaid',1),
               ('private going','asker',0),('private going','invitee',0),('private going','quitter',0),('private going','ousted',0),('private going','outsider',0),('private going','guest',0),
               ('private open','invitee',1),('private approval','asker',1),('private open','quitter',0),('private open','ousted',0),('private open','outsider',0),
               ('community','member',1),('community','outsider',0),
               ('public open','guest',1),('public open','outsider',1),('public open','quitter',1),('public going','guest',1),
               ('draft','boss',1),('draft','helper',1),('draft','outsider',0),('draft','guest',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads the draw of a private tournament', who, pg_temp.of('tournament_matches','private going'), n)
  FROM (VALUES ('one',1),('forfeiter',1),('boss',1),('invitee',0),('asker',0),('quitter',0),('ousted',0),('outsider',0),('guest',0)) c(who, n);

-- Entries -----------------------------------------------------------------------------------
SELECT pg_temp.reads(who || ' reads the players and forfeits of a ' || kind || ' tournament', who, pg_temp.of('tournament_registrations', kind, '(status = ''registered'' OR forfeited_at IS NOT NULL)'), n)
  FROM (VALUES ('public open','guest',4),('public open','outsider',4),('public going','guest',4),('public going','one',4),('private going','one',4),('private going','boss',4),('private going','quitter',0),('private going','outsider',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads who withdrew, was removed or has not paid', who, pg_temp.of('tournament_registrations', kind, 'forfeited_at IS NULL AND status IN (''withdrawn'',''disqualified'',''payment_pending'') AND ' || pg_temp.others(who)), n)
  FROM (VALUES ('public open','guest',0),('public open','outsider',0),('public going','one',0),('private going','one',0),('public going','boss',3),('public going','helper',3)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads who waits for an answer once the draw is made', who, pg_temp.of('tournament_registrations','public going','status = ''pending'''), n) FROM (VALUES ('guest',0),('outsider',0),('one',0),('boss',2)) c(who, n);
SELECT pg_temp.reads('a visitor counts the places taken while entries are open', 'guest', pg_temp.of('tournament_registrations','public open','status IN (''registered'',''pending'')'), 5);
SELECT pg_temp.reads(who || ' reads their own entry', who, pg_temp.of('tournament_registrations', kind, format('user_id = %L', pg_temp.person(who))), 1)
  FROM unnest(ARRAY['one','asker','invitee','unpaid','quitter','ousted','forfeiter']) who CROSS JOIN unnest(ARRAY['public going','private going']) kind;
SELECT pg_temp.reads('a removed partner reads their own entry', 'ousted_partner', pg_temp.of('tournament_registrations','doubles',format('partner_user_id = %L', pg_temp.person('ousted_partner'))), 1);

-- Hours, bookings, points --------------------------------------------------------------------
SELECT pg_temp.reads(who || ' reads the hours of the others', who, pg_temp.of('tournament_phase_availability', kind, pg_temp.others(who, 'player_id')), n)
  FROM (VALUES ('public going','guest',0),('public going','outsider',0),('public going','one',1),('public going','three',0),('public going','quitter',0),('public going','boss',3),('private going','one',1),('private going','ousted',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads their own hours', who, pg_temp.of('tournament_phase_availability','public going', format('player_id = %L', pg_temp.person(who))), 1) FROM unnest(ARRAY['one','three']) who;
SELECT pg_temp.reads(who || ' reads the booking of a pairing', who, format('SELECT 1 FROM lt_pairing_booking WHERE tournament_match_id = %L', md5('public goingpairing')::uuid), n)
  FROM (VALUES ('one',1),('two',1),('boss',1),('helper',1),('three',0),('outsider',0),('guest',0)) c(who, n);
SELECT pg_temp.reads(who || ' reads the points results', who, format('SELECT 1 FROM tournament_ranking_points WHERE season_id = %L', 'fd000000-0000-4000-8000-000000000003'), n)
  FROM (VALUES ('one',2),('two',0),('outsider',0),('guest',0),('server',2)) c(who, n);

-- Leagues --------------------------------------------------------------------------------------
SELECT pg_temp.reads(who || ' opens a private league', who, format('SELECT 1 FROM leagues WHERE id = %L', pg_temp.l('private')), n)
  FROM (VALUES ('boss',1),('helper',1),('one',1),('invitee',1),('asker',1),('ousted',1),('quitter',0),('outsider',0),('guest',0)) c(who, n);
SELECT pg_temp.reads(who || ' reads the active members of a ' || kind || ' league', who, format('SELECT 1 FROM league_members WHERE league_id = %L AND status = ''active'' AND %s', pg_temp.l(kind), pg_temp.others(who)), n)
  FROM (VALUES ('public','guest',3),('public','outsider',3),('public','one',2),('private','one',2),('private','boss',3),('private','quitter',0),('private','outsider',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads who asked, was refused, left or is suspended in a ' || kind || ' league', who, format('SELECT 1 FROM league_members WHERE league_id = %L AND status <> ''active'' AND %s', pg_temp.l(kind), pg_temp.others(who)), n)
  FROM (VALUES ('public','guest',0),('public','outsider',0),('public','one',0),('private','one',0),('private','asker',0),('private','boss',4),('private','helper',4)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads their own membership', who, format('SELECT 1 FROM league_members WHERE league_id = %L AND user_id = %L', pg_temp.l('private'), pg_temp.person(who)), 1) FROM unnest(ARRAY['one','asker','invitee','ousted','quitter']) who;
SELECT pg_temp.reads(who || ' reads the players of a season', who, format('SELECT 1 FROM season_members WHERE season_id = %L AND status = ''enrolled''', pg_temp.s(kind)), n)
  FROM (VALUES ('public','guest',2),('public','outsider',2),('private','one',2),('private','boss',2),('private','outsider',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads who left, was removed or has not paid a season', who, format('SELECT 1 FROM season_members WHERE season_id = %L AND status <> ''enrolled'' AND %s', pg_temp.s(kind), pg_temp.others(who)), n)
  FROM (VALUES ('public','guest',0),('public','outsider',0),('public','one',0),('private','one',0),('private','boss',4)) c(kind, who, n);
SELECT pg_temp.reads('a player reads their own unpaid season entry', 'unpaid', format('SELECT 1 FROM season_members WHERE season_id = %L AND user_id = %L', pg_temp.s('public'), pg_temp.person('unpaid')), 1);

-- Entering a tournament -------------------------------------------------------------------------
CREATE FUNCTION pg_temp.enter(p_kind text, p_partner text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT tournament_register(%L, %L)', pg_temp.e(p_kind), pg_temp.person(p_partner)) $$;
CREATE FUNCTION pg_temp.pay(p_kind text, p_terms text, p_partner text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT * FROM tournament_begin_paid_registration(%L, %L, %s)', pg_temp.e(p_kind), pg_temp.person(p_partner), p_terms) $$;
\set terms '(SELECT max(version) FROM lt_participation_terms)'
SELECT pg_temp.refused(who || ' enters a ' || kind || ' tournament without an invitation', who, pg_temp.enter(kind), pg_temp.entered(kind, who))
  FROM (VALUES ('private open','outsider'),('private approval','outsider'),('private open','quitter'),('community','outsider')) c(kind, who);
SELECT pg_temp.refused('a player pays for a private tournament without an invitation', 'outsider', pg_temp.pay('private paid', :'terms'), pg_temp.entered('private paid','outsider'));
SELECT pg_temp.refused('a player who opened a link that was cancelled enters', 'reader', pg_temp.enter('private open'), pg_temp.entered('private open','reader'),
  format('SELECT set_config(''request.jwt.claims'', %L, true); SELECT tournament_get_by_invite_token(''tok private open''); UPDATE tournament_invite_links SET revoked_at = now() WHERE token = ''tok private open''; ',
         json_build_object('sub', pg_temp.person('reader'), 'role', 'authenticated')));
SELECT pg_temp.works(who || ' enters a ' || kind || ' tournament', who, pg_temp.enter(kind), pg_temp.entered(kind, who))
  FROM (VALUES ('public open','outsider'),('public open','quitter'),('community','member'),('private open','helper'),('private open','boss')) c(kind, who);
SELECT pg_temp.works('an invited player accepts', 'invitee', format('SELECT tournament_accept_invite(%L)', pg_temp.e('private open')), pg_temp.entered('private open','invitee'));
SELECT pg_temp.works('a player enters with the link', 'outsider', 'SELECT tournament_join_via_invite(''tok private open'')', pg_temp.entered('private open','outsider'));
SELECT pg_temp.works('a player opens the link, then ' || what, 'outsider', format('SELECT tournament_get_by_invite_token(%L);', 'tok ' || kind) || c.go, pg_temp.entered(kind,'outsider'))
  FROM (SELECT 'pays' AS what, 'private paid' AS kind, pg_temp.pay('private paid', :'terms') AS go UNION ALL SELECT 'enters', 'private open', pg_temp.enter('private open')) c;

-- Terms -------------------------------------------------------------------------------------------
SELECT pg_temp.refused('a player pays without accepting the terms', 'outsider', pg_temp.pay('public paid', 'NULL'), pg_temp.entered('public paid','outsider'));
SELECT pg_temp.refused('a player pays after accepting old terms', 'outsider', pg_temp.pay('public paid', '0'), pg_temp.entered('public paid','outsider'));
SELECT pg_temp.works('a player pays after accepting the terms', 'outsider', pg_temp.pay('public paid', :'terms'), pg_temp.entered('public paid','outsider'));

-- A removed doubles team ---------------------------------------------------------------------------
SELECT pg_temp.refused(what, who, sql, state) FROM (VALUES
  ('the partner of a removed team enters again', 'ousted_partner', pg_temp.enter('doubles','outsider'), pg_temp.entered('doubles','ousted_partner')),
  ('a removed player comes back as a partner', 'outsider', pg_temp.enter('doubles','ousted'), pg_temp.entered('doubles','outsider')),
  ('the partner of a removed team comes back as a partner', 'outsider', pg_temp.enter('doubles','ousted_partner'), pg_temp.entered('doubles','outsider')),
  ('the partner of a removed team uses the link', 'ousted_partner', format('SELECT tournament_join_via_invite(''tok doubles'', %L)', pg_temp.person('outsider')), pg_temp.entered('doubles','ousted_partner')),
  ('an invited player brings a removed one', 'invitee', format('SELECT tournament_accept_invite(%L, %L)', pg_temp.e('doubles'), pg_temp.person('ousted')), pg_temp.entered('doubles','ousted'))) c(what, who, sql, state);
SELECT pg_temp.works('two other players enter', 'outsider', pg_temp.enter('doubles','reader'), pg_temp.entered('doubles','reader'));
SELECT pg_temp.works('a player who withdrew alone enters with someone', 'quitter', pg_temp.enter('doubles','reader'), pg_temp.entered('doubles','quitter'));
SELECT pg_temp.works('the organizer invites the partner again', 'boss', format('SELECT tournament_invite_players(%L, ARRAY[%L]::uuid[])', pg_temp.e('doubles'), pg_temp.person('ousted_partner')), pg_temp.entered('doubles','ousted_partner'));
SELECT pg_temp.works('that partner accepts', 'ousted_partner', format('SELECT tournament_accept_invite(%L, %L)', pg_temp.e('doubles'), pg_temp.person('reader')),
  format('EXISTS (SELECT 1 FROM tournament_registrations WHERE tournament_id = %L AND user_id = %L AND status = ''registered'')', pg_temp.e('doubles'), pg_temp.person('ousted_partner')),
  format('INSERT INTO tournament_registrations (tournament_id, user_id, status, invited_by) VALUES (%L, %L, ''pending'', %L)', pg_temp.e('doubles'), pg_temp.person('ousted_partner'), pg_temp.person('boss')));

-- Joining a league -----------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.member_of(p_kind text, p_who text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM league_members WHERE league_id = %L AND user_id = %L AND status IN (''active'',''pending''))', pg_temp.l(p_kind), pg_temp.person(p_who)) $$;
SELECT pg_temp.refused(who || ' joins a ' || kind || ' league without an invitation', who, format('SELECT league_join(%L)', pg_temp.l(kind)), pg_temp.member_of(kind, who)) FROM (VALUES ('private','outsider'),('private approval','outsider'),('private','quitter')) c(kind, who);
SELECT pg_temp.works(who || ' joins a public league', who, format('SELECT league_join(%L)', pg_temp.l('public')), pg_temp.member_of('public', who)) FROM unnest(ARRAY['outsider','quitter']) who;
SELECT pg_temp.works('an invited player joins a private league', 'invitee', format('SELECT league_join(%L)', pg_temp.l('private')), format('EXISTS (SELECT 1 FROM league_members WHERE league_id = %L AND user_id = %L AND status = ''active'')', pg_temp.l('private'), pg_temp.person('invitee')));
SELECT pg_temp.works('a player joins a private league with the link', 'outsider', 'SELECT league_join_via_invite(''tok private'')', pg_temp.member_of('private','outsider'));
SELECT pg_temp.works('a player opens the link of a league, then joins', 'outsider', format('SELECT league_get_by_invite_token(''tok private''); SELECT league_join(%L)', pg_temp.l('private')), pg_temp.member_of('private','outsider'));

-- Scores that fit the format ---------------------------------------------------------------------------
CREATE FUNCTION pg_temp.score(p_kind text, p_winner text, p_score text, p_outcome text DEFAULT 'completed') RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT tournament_override_score(%L, %L, %L, %L)', md5(p_kind || 'pairing')::uuid, pg_temp.reg(p_kind, p_winner), p_score, p_outcome) $$;
CREATE FUNCTION pg_temp.scored(p_kind text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM tournament_matches WHERE id = %L AND winner_registration_id IS NOT NULL)', md5(p_kind || 'pairing')::uuid) $$;
SELECT pg_temp.refused(who || ' records ' || what, who, pg_temp.score(kind, winner, score), pg_temp.scored(kind)) FROM unnest(ARRAY['one','boss']) who
 CROSS JOIN (VALUES ('a winner who lost', 'public going','one','2-6 3-6'), ('a level score','public going','one','6-4 4-6'), ('sets below the target','public going','one','3-1 4-2'), ('too many sets','public going','one','6-1 1-6 6-2 6-3'),
                    ('text that is not a score','public going','one','easy win'), ('an impossible number','public going','one','999-0 999-0'), ('tennis sets in a game to 11','pickleball','one','6-4 6-2')) c(what, kind, winner, score);
SELECT pg_temp.works(who || ' records ' || score, who, pg_temp.score(kind, winner, score), pg_temp.scored(kind))
  FROM (VALUES ('one','public going','one','6-4 6-2'),('two','public going','two','4-6 7-6 6-7'),('boss','public going','two','1-6 6-3 5-7'),('one','public going','one','6-3'),('one','pickleball','one','11-7 9-11 13-11')) c(who, kind, winner, score);
SELECT pg_temp.works('the organizer records a game stopped early', 'boss', pg_temp.score('public going','two','6-2 1-0','retired'), pg_temp.scored('public going'));
SELECT pg_temp.works('the organizer records a walkover', 'boss', pg_temp.score('public going','two',NULL,'walkover'), pg_temp.scored('public going'));

SELECT pg_temp.finish();
ROLLBACK;
