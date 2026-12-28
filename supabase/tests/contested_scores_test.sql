-- ============================================
-- Contested scores reach every organizer (contested_scores migration)
--
--   1. An undecidable knockout game is put to the organizer and co-organizers.
--   2. A score entered without a planned game can be contested, once, by the
--      other side, in time, and every organizer is told which game it is.
--   3. A planned game contested from its own screen tells them too.
--   4. The same in a league, whose standings leave the game out meanwhile.
--   5. A contested result can be decided after the correction window.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/contested_scores_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 7) x;
UPDATE profile SET preferred_locale = 'en-US' WHERE id = ANY ((SELECT p FROM ctx)::uuid[]);

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub', u, 'role', 'authenticated')::text END, true);
$$;

CREATE FUNCTION pg_temp.err(p_user uuid, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.act_as(p_user);
    EXECUTE p_sql;
    RETURN NULL;
EXCEPTION WHEN raise_exception THEN RETURN SQLERRM;
END $$;

-- Organizer p1, co-organizer p2, players p3 to p7.
CREATE FUNCTION pg_temp.new_tournament(p_status text, p_type text DEFAULT 'single_elimination') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility, bracket_type,
        max_participants, start_date, end_date, registration_opens_at, registration_closes_at)
    VALUES ('[TEST-NOTICE]', c.sport, c.p[1], p_status::tournament_status, 'singles', 'approval', 'private', p_type::bracket_type, 4,
        now(), now() + interval '7 days', now() - interval '9 days', now() - interval '1 day') RETURNING id INTO v;
    INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (v, c.p[2], c.p[1]);
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.enter(p_t uuid, p_user uuid, p_status text DEFAULT 'registered') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournament_registrations (tournament_id, user_id, status)
    VALUES (p_t, p_user, p_status::registration_status) RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.told(p_type text, p_key text, p_id uuid) RETURNS uuid[] LANGUAGE sql AS $$
    SELECT COALESCE(array_agg(user_id ORDER BY user_id), '{}') FROM notification
     WHERE type::text = p_type AND payload->>p_key = p_id::text;
$$;

-- A semi-final feeding a final. Both players of the semi are p3 and p4.
CREATE FUNCTION pg_temp.semi(OUT t uuid, OUT semi uuid, OUT final uuid, OUT r3 uuid, OUT r4 uuid) LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; r5 uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    t := pg_temp.new_tournament('in_progress');
    r3 := pg_temp.enter(t, c.p[3]); r4 := pg_temp.enter(t, c.p[4]); r5 := pg_temp.enter(t, c.p[5]);
    INSERT INTO tournament_matches (tournament_id, round_number, match_position, player2_registration_id)
    VALUES (t, 2, 1, r5) RETURNING id INTO final;
    INSERT INTO tournament_matches (tournament_id, round_number, match_position, player1_registration_id, player2_registration_id, next_match_id, next_match_slot)
    VALUES (t, 1, 1, r3, r4, final, 1) RETURNING id INTO semi;
END $$;

-- ------------------------------------------------------------ 1. undecidable game
DO $$
DECLARE c ctx%ROWTYPE; s record;
BEGIN
    SELECT * INTO c FROM ctx;
    SELECT * INTO s FROM pg_temp.semi();
    PERFORM lt_notify_tournament_escalated(s.semi, 'both_silent');
    ASSERT pg_temp.told('tournament_action_required', 'tournamentMatchId', s.semi) = c.p[1:2],
        format('organizer and co-organizer, got %s', array_length(pg_temp.told('tournament_action_required', 'tournamentMatchId', s.semi), 1));
END $$;

-- ------------------------------------------------------------ 2. entered without a planned game
DO $$
DECLARE c ctx%ROWTYPE; s record; v_call text; v_n notification;
BEGIN
    SELECT * INTO c FROM ctx;
    SELECT * INTO s FROM pg_temp.semi();
    v_call := format('SELECT tournament_contest_score(%L)', s.semi);
    ASSERT pg_temp.err(c.p[4], v_call) = 'NOT_CONTESTABLE', 'nothing entered yet';

    PERFORM pg_temp.act_as(c.p[3]);
    PERFORM tournament_override_score(s.semi, s.r3, '6-3 6-2');
    ASSERT pg_temp.err(c.p[3], v_call) = 'DECLARER_CANNOT_CONTEST', 'the player who entered it';
    ASSERT pg_temp.err(c.p[6], v_call) = 'NOT_A_PARTICIPANT', 'somebody else';
    ASSERT pg_temp.err(NULL, v_call) = 'NOT_AUTHENTICATED', 'signed out';

    PERFORM pg_temp.act_as(c.p[3]);
    ASSERT NOT EXISTS (SELECT 1 FROM tournament_contestable_scores(s.t)), 'not offered to the player who entered it';
    PERFORM pg_temp.act_as(c.p[4]);
    ASSERT (SELECT score FROM tournament_contestable_scores(s.t) WHERE id = s.semi) = '3-6 2-6', 'offered to the other side, read from there';

    UPDATE tournament_matches SET played_at = now() - interval '12 hours 1 minute' WHERE id = s.semi;
    ASSERT pg_temp.err(c.p[4], v_call) = 'CONTEST_WINDOW_CLOSED', 'too late';
    ASSERT NOT EXISTS (SELECT 1 FROM tournament_contestable_scores(s.t)), 'nor offered any more';
    UPDATE tournament_matches SET played_at = now() WHERE id = s.semi;
    UPDATE tournament_matches SET status = 'completed', winner_registration_id = s.r3 WHERE id = s.final;
    ASSERT pg_temp.err(c.p[4], v_call) = 'PAIRING_ALREADY_ADVANCED', 'the next round is played';
    UPDATE tournament_matches SET status = 'pending', winner_registration_id = NULL WHERE id = s.final;

    ASSERT pg_temp.err(c.p[4], v_call) IS NULL, 'contested';
    ASSERT (SELECT status FROM tournament_matches WHERE id = s.semi) = 'disputed', 'waits for a decision';
    ASSERT pg_temp.told('tournament_dispute_escalated', 'tournamentMatchId', s.semi) = c.p[1:2], 'organizer and co-organizer told, nobody else';
    SELECT * INTO v_n FROM notification WHERE type = 'tournament_dispute_escalated' AND user_id = c.p[2];
    ASSERT v_n.target_id = s.t AND v_n.payload->>'tournamentId' = s.t::text AND v_n.body ~ '6-3 6-2', format('which game: %s', v_n.body);
    ASSERT pg_temp.err(c.p[4], v_call) = 'NOT_CONTESTABLE', 'once';

    -- One transaction, one clock: the player's entry has to be older than the decision.
    UPDATE leagues_tournaments_audit SET occurred_at = now() - interval '1 minute' WHERE entity_id = s.semi;
    PERFORM pg_temp.act_as(c.p[2]);
    PERFORM tournament_override_score(s.semi, s.r4, '6-3 3-6 4-6');
    ASSERT (SELECT player1_registration_id FROM tournament_matches WHERE id = s.final) = s.r4, 'the decision moves the right player on';
    ASSERT pg_temp.err(c.p[3], v_call) = 'ORGANIZER_DECISION', 'the decision is final';
END $$;

-- An organizer who plays enters their own score: the opponent can contest it, the co-organizer is told.
DO $$
DECLARE c ctx%ROWTYPE; s record;
BEGIN
    SELECT * INTO c FROM ctx;
    SELECT * INTO s FROM pg_temp.semi();
    SET LOCAL session_replication_role = replica;
    UPDATE tournament_registrations SET user_id = c.p[1] WHERE id = s.r3;
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM tournament_override_score(s.semi, s.r3, '6-0 6-0');
    ASSERT pg_temp.err(c.p[4], format('SELECT tournament_contest_score(%L)', s.semi)) IS NULL, 'an organizer who plays is a player here';
    -- Contested by the organizer: they need no notice about their own click.
    SELECT * INTO s FROM pg_temp.semi();
    SET LOCAL session_replication_role = replica;
    UPDATE tournament_registrations SET user_id = c.p[1] WHERE id = s.r3;
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM pg_temp.act_as(c.p[4]);
    PERFORM tournament_override_score(s.semi, s.r4, '0-6 0-6');
    ASSERT pg_temp.err(c.p[1], format('SELECT tournament_contest_score(%L)', s.semi)) IS NULL, 'contested by the organizer';
    ASSERT pg_temp.told('tournament_dispute_escalated', 'tournamentMatchId', s.semi) = ARRAY[c.p[2]], 'only the co-organizer is told';

    -- Entered by an organizer who does not play: nothing to contest.
    SELECT * INTO s FROM pg_temp.semi();
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM tournament_override_score(s.semi, s.r3, '6-1 6-1');
    ASSERT pg_temp.err(c.p[4], format('SELECT tournament_contest_score(%L)', s.semi)) = 'ORGANIZER_DECISION', 'an organizer entered it';
END $$;

-- ------------------------------------------------------------ 3. a planned game, 5. late decisions
DO $$
DECLARE c ctx%ROWTYPE; s record; v_m uuid; v_call text;
BEGIN
    SELECT * INTO c FROM ctx;
    SELECT * INTO s FROM pg_temp.semi();
    SET LOCAL session_replication_role = replica;
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, timezone, format, location_type)
    VALUES (c.p[3], c.sport, current_date - 1, '10:00', '11:00', 'America/Toronto', 'singles', 'tbd') RETURNING id INTO v_m;
    INSERT INTO match_participant (match_id, player_id, status, team_number) VALUES (v_m, c.p[3], 'joined', 1), (v_m, c.p[4], 'joined', 2);
    INSERT INTO match_result (match_id, winning_team, team1_score, team2_score, is_verified, submitted_by, confirmation_deadline)
    VALUES (v_m, 1, 2, 0, true, c.p[3], now() + interval '12 hours');
    UPDATE tournament_matches SET match_id = v_m, status = 'completed', winner_registration_id = s.r3, score = '6-3 6-2', played_at = now() WHERE id = s.semi;
    SET LOCAL session_replication_role = DEFAULT;
    v_call := format('SELECT contest_match_result(%L)', v_m);

    UPDATE tournaments SET status = 'completed', completed_at = now() - interval '25 hours' WHERE id = s.t;
    PERFORM pg_temp.act_as(c.p[4]);
    ASSERT NOT (match_contest_state(v_m)->>'contestable')::boolean, 'not offered once nobody can change the result';
    ASSERT pg_temp.err(c.p[4], v_call) = 'CONTEST_WINDOW_CLOSED', 'nor accepted';
    UPDATE tournaments SET completed_at = now() - interval '23 hours' WHERE id = s.t;
    PERFORM pg_temp.act_as(c.p[4]);
    ASSERT (match_contest_state(v_m)->>'contestable')::boolean, 'offered while an organizer can decide';
    ASSERT pg_temp.err(c.p[4], v_call) IS NULL, 'contested';
    ASSERT pg_temp.told('tournament_dispute_escalated', 'tournamentMatchId', s.semi) = c.p[1:2], 'organizer and co-organizer told';
    ASSERT pg_temp.err(c.p[4], v_call) IS NULL AND array_length(pg_temp.told('tournament_dispute_escalated', 'tournamentMatchId', s.semi), 1) = 2,
        'a second tap tells nobody again';

    UPDATE tournaments SET completed_at = now() - interval '3 days' WHERE id = s.t;
    ASSERT pg_temp.err(c.p[1], format('SELECT tournament_override_score(%L, %L, %L)', s.semi, s.r4, '4-6 4-6')) IS NULL,
        'a contested result can still be decided';
    ASSERT pg_temp.err(c.p[1], format('SELECT tournament_override_score(%L, %L, %L)', s.semi, s.r3, '6-4 6-4')) = 'CORRECTION_WINDOW_CLOSED',
        'any other result is closed after 24 hours';
END $$;

-- ------------------------------------------------------------ 4. leagues
DO $$
DECLARE c ctx%ROWTYPE; v_l uuid; v_se uuid; v_s uuid; v_a uuid; v_b uuid; v_m uuid; v_call text;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-NOTICE]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE u WHEN c.p[1] THEN 'organizer' WHEN c.p[2] THEN 'co_organizer' ELSE 'member' END)::league_role, 'active'
      FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date) VALUES (v_l, 's', 'open', current_date, current_date + 60) RETURNING id INTO v_se;
    INSERT INTO season_rankings (season_id, user_id) SELECT v_se, u FROM unnest(c.p) u;
    INSERT INTO sessions (season_id, name, scheduled_at, timezone, status)
    VALUES (v_se, 'week 1', now() - interval '1 day', 'America/Toronto', 'published') RETURNING id INTO v_s;
    INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids) VALUES (v_s, ARRAY[c.p[3]], ARRAY[c.p[4]]) RETURNING id INTO v_a;
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, timezone, format, location_type)
    VALUES (c.p[5], c.sport, current_date - 1, '10:00', '11:00', 'America/Toronto', 'singles', 'tbd') RETURNING id INTO v_m;
    INSERT INTO match_participant (match_id, player_id, status, team_number) VALUES (v_m, c.p[5], 'joined', 1), (v_m, c.p[6], 'joined', 2);
    INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, match_id, status, winner_team, score, played_at)
    VALUES (v_s, ARRAY[c.p[5]], ARRAY[c.p[6]], v_m, 'completed', 'a', '6-1 6-1', now()) RETURNING id INTO v_b;
    INSERT INTO match_result (match_id, winning_team, team1_score, team2_score, is_verified, submitted_by, confirmation_deadline)
    VALUES (v_m, 1, 2, 0, true, c.p[5], now() + interval '48 hours');
    SET LOCAL session_replication_role = DEFAULT;

    v_call := format('SELECT session_contest_score(%L)', v_a);
    PERFORM pg_temp.act_as(c.p[3]);
    PERFORM session_record_score(v_a, 'a', '6-3 6-2', 'completed', (SELECT version FROM session_matches WHERE id = v_a));
    ASSERT (SELECT wins FROM season_rankings WHERE season_id = v_se AND user_id = c.p[3]) = 1, 'counted in the standings';
    ASSERT pg_temp.err(c.p[3], v_call) = 'DECLARER_CANNOT_CONTEST', 'the player who entered it';
    ASSERT pg_temp.err(c.p[5], v_call) = 'NOT_A_PARTICIPANT', 'somebody else';
    PERFORM pg_temp.act_as(c.p[4]);
    ASSERT (SELECT score FROM session_contestable_scores(v_s) WHERE id = v_a) = '3-6 2-6', 'offered to the other side';
    UPDATE seasons SET status = 'closed' WHERE id = v_se;
    ASSERT pg_temp.err(c.p[4], v_call) = 'CONTEST_WINDOW_CLOSED', 'the season is closed';
    UPDATE seasons SET status = 'open' WHERE id = v_se;
    ASSERT pg_temp.err(c.p[4], v_call) IS NULL, 'contested';
    ASSERT (SELECT status FROM session_matches WHERE id = v_a) = 'disputed', 'waits for a decision';
    ASSERT (SELECT wins FROM season_rankings WHERE season_id = v_se AND user_id = c.p[3]) = 0, 'out of the standings meanwhile';
    ASSERT pg_temp.told('session_score_contested', 'sessionMatchId', v_a) = c.p[1:2], 'organizer and co-organizer told';
    ASSERT (SELECT bool_and(target_id = v_s AND payload->>'sessionId' = v_s::text AND payload->>'leagueId' = v_l::text)
              FROM notification WHERE type::text = 'session_score_contested'), 'the notice opens the week';

    ASSERT pg_temp.err(c.p[6], format('SELECT contest_match_result(%L)', v_m)) IS NULL, 'a planned league game';
    ASSERT (SELECT status FROM session_matches WHERE id = v_b) = 'disputed', 'waits for a decision too';
    ASSERT pg_temp.told('session_score_contested', 'sessionMatchId', v_b) = c.p[1:2], 'and they are told';

    UPDATE sessions SET status = 'completed', completed_at = now() - interval '3 days' WHERE id = v_s;
    PERFORM pg_temp.act_as(c.p[2]);
    PERFORM session_record_score(v_a, 'b', '6-3 3-6 4-6', 'completed', (SELECT version FROM session_matches WHERE id = v_a));
    ASSERT (SELECT wins FROM season_rankings WHERE season_id = v_se AND user_id = c.p[4]) = 1, 'decided late, back in the standings';
    ASSERT pg_temp.err(c.p[1], format('SELECT session_record_score(%L, ''a'', ''6-0 6-0'', ''completed'', (SELECT version FROM session_matches WHERE id = %L))', v_a, v_a))
           = 'CORRECTION_WINDOW_CLOSED', 'any other result is closed after 24 hours';
END $$;

-- ------------------------------------------------------------ access
DO $$
DECLARE f text;
BEGIN
    FOREACH f IN ARRAY ARRAY['tournament_contest_score(uuid)', 'session_contest_score(uuid)',
                             'tournament_contestable_scores(uuid)', 'session_contestable_scores(uuid)'] LOOP
        ASSERT NOT has_function_privilege('anon', 'public.' || f, 'EXECUTE'), f || ': no guests';
        ASSERT has_function_privilege('authenticated', 'public.' || f, 'EXECUTE'), f || ': signed-in players';
    END LOOP;
    ASSERT NOT has_function_privilege('authenticated', 'private.session_match_dispute(uuid, uuid)', 'EXECUTE'), 'server only';
    ASSERT NOT has_function_privilege('authenticated', 'private.lt_notify_score_contested(uuid, uuid, uuid)', 'EXECUTE'), 'server only';
END $$;

ROLLBACK;
