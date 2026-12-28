-- ============================================
-- A player who leaves or is removed drops off the season standings at once
-- (small_event_fixes migration)
--
--   1. Paid season: removed player gone, ranks close up. One with results stays.
--   2. Free season: removed from the league, or withdrawn.
--   3. A season that has not opened gets no standings.
--   4. The score notice says "tu".
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/season_standings_after_leaving_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 5) x;

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub', u, 'role', 'authenticated')::text END, true);
$$;

CREATE FUNCTION pg_temp.new_season(p_fee int, p_status text DEFAULT 'open') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_l uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-STANDINGS]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE WHEN u = c.p[1] THEN 'organizer' ELSE 'member' END)::league_role, 'active' FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 's', p_status::season_status, current_date, current_date + 60, p_fee, 'CAD') RETURNING id INTO v;
    IF p_fee > 0 THEN
        INSERT INTO season_members (season_id, user_id, status) SELECT v, u, 'enrolled' FROM unnest(c.p[2:5]) u;
    END IF;
    SET LOCAL session_replication_role = DEFAULT;
    IF p_status = 'open' THEN PERFORM recalc_season_ranking(v); END IF;
    RETURN v;
END $$;

-- Who is in the standings, best first.
CREATE FUNCTION pg_temp.ranked(p_season uuid) RETURNS uuid[] LANGUAGE sql AS $$
    SELECT COALESCE(array_agg(user_id ORDER BY rank), '{}') FROM season_rankings WHERE season_id = p_season;
$$;

-- ------------------------------------------------------------ 1. paid season
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_w uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    v_s := pg_temp.new_season(1500);
    SET LOCAL session_replication_role = replica;
    INSERT INTO sessions (season_id, name, scheduled_at, timezone, status)
    VALUES (v_s, 'week 1', now() - interval '1 day', 'America/Toronto', 'published') RETURNING id INTO v_w;
    INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, status, winner_team, score, played_at)
    VALUES (v_w, ARRAY[c.p[4]], ARRAY[c.p[5]], 'completed', 'a', '6-1 6-1', now());
    SET LOCAL session_replication_role = DEFAULT;
    ASSERT cardinality(pg_temp.ranked(v_s)) = 4, 'four paid players';

    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM season_remove_member(id, version) FROM season_members WHERE season_id = v_s AND user_id = c.p[2];
    ASSERT NOT c.p[2] = ANY (pg_temp.ranked(v_s)), 'removed: out of the standings';
    ASSERT (SELECT array_agg(rank ORDER BY rank) = ARRAY[1, 2, 3] FROM season_rankings WHERE season_id = v_s), 'ranks close up';

    PERFORM season_remove_member(id, version) FROM season_members WHERE season_id = v_s AND user_id = c.p[5];
    ASSERT c.p[5] = ANY (pg_temp.ranked(v_s)), 'games already played keep them listed';
    ASSERT (SELECT wins FROM season_rankings WHERE season_id = v_s AND user_id = c.p[4]) = 1, 'and the opponent keeps the win';
END $$;

-- ------------------------------------------------------------ 2. free season
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season(0);
    ASSERT cardinality(pg_temp.ranked(v_s)) = 5, 'every active member';

    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM league_remove_member(m.id, m.version) FROM league_members m JOIN seasons s ON s.league_id = m.league_id
      WHERE s.id = v_s AND m.user_id = c.p[2];
    ASSERT cardinality(pg_temp.ranked(v_s)) = 4 AND NOT c.p[2] = ANY (pg_temp.ranked(v_s)), 'removed from the league';

    PERFORM pg_temp.act_as(c.p[3]);
    PERFORM season_withdraw(v_s);
    ASSERT cardinality(pg_temp.ranked(v_s)) = 3 AND NOT c.p[3] = ANY (pg_temp.ranked(v_s)), 'withdrew';
END $$;

-- ------------------------------------------------------------ 3. not open yet
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season(1500, 'draft');
    UPDATE season_members SET status = 'withdrawn' WHERE season_id = v_s AND user_id = c.p[2];
    ASSERT pg_temp.ranked(v_s) = '{}', 'no standings before the season opens';
END $$;

-- ------------------------------------------------------------ 4. score notice
DO $$
DECLARE c ctx%ROWTYPE; v_m uuid; v_r uuid; v_body text;
BEGIN
    SELECT * INTO c FROM ctx;
    UPDATE profile SET preferred_locale = 'fr-CA' WHERE id = c.p[3];
    SET LOCAL session_replication_role = replica;
    INSERT INTO match (created_by, sport_id, match_date, start_time, end_time, timezone, format, location_type)
    VALUES (c.p[2], c.sport, current_date - 1, '10:00', '11:00', 'America/Toronto', 'singles', 'tbd') RETURNING id INTO v_m;
    INSERT INTO match_participant (match_id, player_id, status, team_number) VALUES (v_m, c.p[2], 'joined', 1), (v_m, c.p[3], 'joined', 2);
    INSERT INTO match_result (match_id, winning_team, team1_score, team2_score, is_verified, submitted_by, confirmation_deadline)
    VALUES (v_m, 1, 2, 0, true, c.p[2], now() + interval '48 hours') RETURNING id INTO v_r;
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM notify_match_result_declared(v_r);
    SELECT body INTO v_body FROM notification WHERE user_id = c.p[3] AND type = 'score_confirmation' AND target_id = v_m;
    ASSERT v_body LIKE '%le score de la partie.%' AND v_body !~* '\mvo(us|tre|s)\M', format('tu, not vous: %s', v_body);
END $$;

ROLLBACK;

\echo season_standings_after_leaving_test: OK
