-- ============================================
-- Account suspension: cuts access, clears quick games, never touches tournaments
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_suspension_test.sql
--
-- Runs in one transaction and ROLLBACKs. The per-request check itself runs inside
-- PostgREST; here its function is called directly.
-- ============================================

BEGIN;

CREATE TEMP TABLE t_ids (k text PRIMARY KEY, v uuid);
GRANT ALL ON t_ids TO authenticated;

DO $$
DECLARE
    v_p     uuid[];
    v_sport uuid;
    v_id    uuid;
    v_league uuid;
BEGIN
    SELECT array_agg(id) INTO v_p FROM (
        SELECT p.id FROM player p JOIN profile pr ON pr.id = p.id
         WHERE NOT public.is_admin(p.id) AND pr.account_status = 'active'
           AND NOT EXISTS (SELECT 1 FROM player_block b WHERE p.id IN (b.player_id, b.blocked_player_id))
         ORDER BY p.id LIMIT 4) s;
    SELECT id INTO v_sport FROM sport ORDER BY id LIMIT 1;
    ASSERT array_length(v_p, 1) = 4 AND v_sport IS NOT NULL, 'need four active non-admin players and a sport';
    DELETE FROM player_ban WHERE player_id = ANY (v_p);
    INSERT INTO admin (id, role) VALUES (v_p[3], 'moderator'), (v_p[4], 'support');
    INSERT INTO player_sport (player_id, sport_id, is_active) VALUES (v_p[1], v_sport, true)
    ON CONFLICT (player_id, sport_id) DO UPDATE SET is_active = true;
    INSERT INTO t_ids VALUES ('target', v_p[1]), ('other', v_p[2]), ('mod', v_p[3]), ('support', v_p[4]), ('sport', v_sport);

    -- hosted, joined, already-played, tournament and league games
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, visibility, format, timezone)
    VALUES (v_p[1], v_sport, current_date + 3, '18:00', '19:30', 'public', 'doubles', 'America/Toronto') RETURNING id INTO v_id;
    INSERT INTO match_participant (match_id, player_id, status) VALUES (v_id, v_p[2], 'joined');
    INSERT INTO t_ids VALUES ('hosted', v_id);
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, visibility, format, timezone)
    VALUES (v_p[2], v_sport, current_date + 4, '18:00', '19:30', 'public', 'singles', 'America/Toronto') RETURNING id INTO v_id;
    INSERT INTO match_participant (match_id, player_id, status) VALUES (v_id, v_p[1], 'joined');
    INSERT INTO t_ids VALUES ('joined', v_id);
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, visibility, format, timezone)
    VALUES (v_p[1], v_sport, current_date - 3, '18:00', '19:30', 'public', 'singles', 'America/Toronto') RETURNING id INTO v_id;
    INSERT INTO t_ids VALUES ('past', v_id);
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, visibility, format, timezone)
    VALUES (v_p[1], v_sport, current_date + 5, '18:00', '19:30', 'private', 'singles', 'America/Toronto') RETURNING id INTO v_id;
    INSERT INTO t_ids VALUES ('tournament_game', v_id);

    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, visibility, format, timezone)
    VALUES (v_p[2], v_sport, current_date + 6, '18:00', '19:30', 'private', 'singles', 'America/Toronto') RETURNING id INTO v_league;
    INSERT INTO match_participant (match_id, player_id, status) VALUES (v_league, v_p[1], 'joined');
    INSERT INTO t_ids VALUES ('league_game', v_league);

    -- A bare pairing row is enough to mark a tournament or league game.
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournament_matches (tournament_id, round_number, match_position, match_id)
    VALUES (COALESCE((SELECT id FROM tournaments LIMIT 1), gen_random_uuid()), 32000, 32000, v_id);
    INSERT INTO session_matches (session_id, round_number, team_a_user_ids, team_b_user_ids, match_id)
    VALUES (gen_random_uuid(), 1, ARRAY[v_p[1]], ARRAY[v_p[2]], v_league);
    SET LOCAL session_replication_role = origin;
END $$;

CREATE FUNCTION pg_temp.act_as(p_key text) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    json_build_object('sub', (SELECT v FROM t_ids WHERE k = p_key), 'role', 'authenticated')::text, true);
$$;

-- Who may suspend
DO $$
DECLARE v_who text; v_refused boolean;
BEGIN
    FOREACH v_who IN ARRAY ARRAY['other', 'support'] LOOP
        PERFORM pg_temp.act_as(v_who);
        v_refused := false;
        BEGIN
            PERFORM admin_suspend_players(ARRAY[(SELECT v FROM t_ids WHERE k = 'target')], 'spam');
        EXCEPTION WHEN insufficient_privilege THEN v_refused := true;
        END;
        ASSERT v_refused, format('%s must not be able to suspend', v_who);
    END LOOP;
    ASSERT NOT has_function_privilege('anon', 'public.admin_suspend_players(uuid[],text,text,timestamptz,text)', 'execute'),
        'guests must not reach the admin function';
    ASSERT has_function_privilege('anon', 'public.refuse_suspended_accounts()', 'execute'),
        'every role must be able to run the pre-request check, or the API goes down';
    ASSERT EXISTS (SELECT 1 FROM pg_db_role_setting s, unnest(s.setconfig) c
                    WHERE s.setrole = 'authenticator'::regrole
                      AND c = 'pgrst.db_pre_request=public.refuse_suspended_accounts'), 'pre-request check not wired';
END $$;

-- Suspend
DO $$
DECLARE
    v_t   uuid := (SELECT v FROM t_ids WHERE k = 'target');
    v_mod uuid := (SELECT v FROM t_ids WHERE k = 'mod');
    v_res jsonb;
    v_refused boolean := false;
BEGIN
    PERFORM pg_temp.act_as('mod');
    v_res := admin_suspend_players(ARRAY[v_t], 'harassment', NULL, NULL, 'internal note naming the reporter');
    ASSERT (v_res -> 0 ->> 'ok')::boolean, v_res::text;
    ASSERT (admin_suspend_players(ARRAY[v_t], 'spam') -> 0 ->> 'error') = 'ALREADY_SUSPENDED', 'no double suspension';
    ASSERT (admin_suspend_players(ARRAY[v_mod], 'spam') -> 0 ->> 'error') = 'ADMIN_CANNOT_BE_SUSPENDED', 'admins protected';

    ASSERT (SELECT cancelled_at IS NOT NULL FROM match WHERE id = (SELECT v FROM t_ids WHERE k = 'hosted')), 'hosted game cancelled';
    ASSERT (SELECT cancelled_at IS NULL FROM match WHERE id = (SELECT v FROM t_ids WHERE k = 'joined')), 'joined game stays on';
    ASSERT (SELECT status = 'left' FROM match_participant
             WHERE match_id = (SELECT v FROM t_ids WHERE k = 'joined') AND player_id = v_t), 'player left the joined game';
    ASSERT (SELECT cancelled_at IS NULL FROM match WHERE id = (SELECT v FROM t_ids WHERE k = 'past')), 'past game untouched';
    ASSERT (SELECT cancelled_at IS NULL FROM match WHERE id = (SELECT v FROM t_ids WHERE k = 'tournament_game')), 'tournament game untouched';
    ASSERT (SELECT status = 'joined' FROM match_participant
             WHERE match_id = (SELECT v FROM t_ids WHERE k = 'league_game') AND player_id = v_t), 'league game untouched';
    ASSERT EXISTS (SELECT 1 FROM tournament_matches WHERE match_id = (SELECT v FROM t_ids WHERE k = 'tournament_game')), 'pairing still linked';

    ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = (SELECT v FROM t_ids WHERE k = 'other')
             AND type = 'match_cancelled' AND target_id = (SELECT v FROM t_ids WHERE k = 'hosted')), 'other player told once';
    ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = v_t AND type = 'account_suspended'
             AND body NOT LIKE '%internal note%'), 'player e-mailed, without the internal note';
    ASSERT (SELECT banned_until > now() + interval '10 years' FROM auth.users WHERE id = v_t), 'login closed';
    ASSERT NOT EXISTS (SELECT 1 FROM player_sport WHERE player_id = v_t AND is_active), 'hidden from sport searches';
    ASSERT NOT EXISTS (SELECT 1 FROM get_morning_digest_eligible_users() d WHERE d.user_id = v_t), 'no morning digest';
    ASSERT EXISTS (SELECT 1 FROM admin_audit_log WHERE admin_id = v_mod AND action_type = 'ban' AND entity_id = v_t), 'audited';

    -- the check that runs before each API request
    PERFORM pg_temp.act_as('target');
    PERFORM set_config('request.path', '/match', true);
    BEGIN PERFORM refuse_suspended_accounts(); EXCEPTION WHEN SQLSTATE 'PGRST' THEN v_refused := true; END;
    ASSERT v_refused, 'open session refused';
    PERFORM set_config('request.path', '/rpc/get_my_suspension', true);
    PERFORM refuse_suspended_accounts();
    ASSERT get_my_suspension() ->> 'reason_code' = 'harassment', 'reason readable';
    ASSERT get_my_suspension()::text NOT LIKE '%internal note%', 'internal note stays internal';
    PERFORM set_config('request.path', '/match', true);
    PERFORM pg_temp.act_as('other');
    PERFORM refuse_suspended_accounts();
END $$;

-- Lift, then a temporary one that expires
DO $$
DECLARE
    v_t uuid := (SELECT v FROM t_ids WHERE k = 'target');
BEGIN
    PERFORM pg_temp.act_as('mod');
    PERFORM admin_lift_suspensions(ARRAY[v_t], 'test');
    ASSERT (SELECT banned_until IS NULL FROM auth.users WHERE id = v_t), 'login reopened';
    ASSERT (SELECT account_status = 'active' AND is_active FROM profile WHERE id = v_t), 'status restored';
    ASSERT EXISTS (SELECT 1 FROM player_sport WHERE player_id = v_t AND is_active
                    AND sport_id = (SELECT v FROM t_ids WHERE k = 'sport')), 'listed again';

    PERFORM admin_suspend_players(ARRAY[v_t], 'spam', NULL, now() + interval '7 days');
    ASSERT (SELECT banned_until = now() + interval '7 days' FROM auth.users WHERE id = v_t), 'login closed until the end date';
    -- time passes
    UPDATE player_ban SET expires_at = now() - interval '1 second' WHERE player_id = v_t AND is_active;
    PERFORM lift_expired_suspensions();
    PERFORM pg_temp.act_as('target');
    PERFORM refuse_suspended_accounts();
    ASSERT get_my_suspension() IS NULL AND NOT is_account_suspended(), 'expired suspension no longer applies';
    ASSERT (SELECT account_status = 'active' FROM profile WHERE id = v_t), 'expired suspension restores the status';
END $$;

-- Bans recorded before enforcement stay inert; players cannot change their own status
DO $$
DECLARE
    v_t uuid := (SELECT v FROM t_ids WHERE k = 'target');
BEGIN
    INSERT INTO player_ban (player_id, banned_by_admin_id, reason, enforced)
    VALUES (v_t, (SELECT v FROM t_ids WHERE k = 'mod'), 'old', false);
    PERFORM pg_temp.act_as('target');
    PERFORM refuse_suspended_accounts();
    ASSERT (SELECT banned_until IS NULL FROM auth.users WHERE id = v_t), 'legacy ban must not close the login';
END $$;
SET LOCAL ROLE authenticated;
UPDATE profile SET account_status = 'suspended' WHERE id = (SELECT v FROM t_ids WHERE k = 'target');
RESET ROLE;
DO $$ BEGIN
    ASSERT (SELECT account_status = 'active' FROM profile WHERE id = (SELECT v FROM t_ids WHERE k = 'target')),
        'account_status is not writable by players';
END $$;

ROLLBACK;
