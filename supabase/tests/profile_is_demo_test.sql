-- ============================================
-- profile.is_demo exclusion test
-- ============================================
-- A player cannot flag (or unflag) themselves, and a flagged profile drops
-- out of the milestone count, broadcast audiences, the monthly board, the
-- admin user counts and player search.
--
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/profile_is_demo_test.sql
--
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

DO $$
DECLARE
    v_admin uuid;
    v_p uuid;
    v_b uuid;
    v_sport uuid;
    v_month date;
    v_before bigint;
    v_after bigint;
BEGIN
    SELECT id INTO v_p FROM profile WHERE NOT is_demo AND NOT public.is_admin(id) ORDER BY id LIMIT 1;
    ASSERT v_p IS NOT NULL, 'need a seeded non-admin profile';

    -- ── 1. Players cannot change their own flag ────────────────────────────
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', v_p, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    UPDATE profile SET is_demo = true WHERE id = v_p;
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', '', true);
    ASSERT NOT (SELECT is_demo FROM profile WHERE id = v_p), 'authenticated user flagged themselves';

    -- ── 2. Admin counts ────────────────────────────────────────────────────
    SELECT id INTO v_admin FROM profile WHERE NOT is_demo AND id <> v_p ORDER BY id DESC LIMIT 1;
    INSERT INTO admin (id, role) VALUES (v_admin, 'support') ON CONFLICT (id) DO NOTHING;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
    SELECT total_users INTO v_before FROM public.get_realtime_user_count();
    PERFORM set_config('request.jwt.claims', '', true);
    UPDATE profile SET is_demo = true WHERE id = v_p;
    ASSERT (SELECT is_demo FROM profile WHERE id = v_p), 'postgres could not flag a profile';
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
    SELECT total_users INTO v_after FROM public.get_realtime_user_count();
    PERFORM set_config('request.jwt.claims', '', true);
    ASSERT v_after = v_before - 1, format('realtime total %s -> %s', v_before, v_after);

    -- ── 3. Milestone counts real profiles only ─────────────────────────────
    ASSERT public.milestone_1000_reached()
         = ((SELECT count(*) FROM profile WHERE NOT is_demo) >= 1000),
        'milestone counts demo profiles';

    -- ── 4. Broadcast audience ──────────────────────────────────────────────
    SELECT p.id INTO v_b FROM profile p
     WHERE p.onboarding_completed AND p.email IS NOT NULL AND p.email_status = 'ok'
       AND (p.account_status IS NULL OR p.account_status = 'active')
       AND NOT p.is_demo
     LIMIT 1;
    IF v_b IS NOT NULL THEN
        ASSERT EXISTS (SELECT 1 FROM public.get_broadcast_recipients() r WHERE r.user_id = v_b),
            'eligible profile missing from broadcast audience';
        UPDATE profile SET is_demo = true WHERE id = v_b;
        ASSERT NOT EXISTS (SELECT 1 FROM public.get_broadcast_recipients() r WHERE r.user_id = v_b),
            'demo profile still in broadcast audience';
    END IF;

    -- ── 5. Monthly sport board ─────────────────────────────────────────────
    SELECT q.sport_id, date_trunc('month', q.match_date)::date, q.player_id
      INTO v_sport, v_month, v_b
      FROM qualifying_played_game q
      JOIN profile pr ON pr.id = q.player_id AND NOT pr.is_demo
     LIMIT 1;
    IF v_b IS NOT NULL THEN
        ASSERT EXISTS (SELECT 1 FROM public.sport_ranked_board(v_sport, v_month) r WHERE r.player_id = v_b),
            'player missing from their monthly board';
        UPDATE profile SET is_demo = true WHERE id = v_b;
        ASSERT NOT EXISTS (SELECT 1 FROM public.sport_ranked_board(v_sport, v_month) r WHERE r.player_id = v_b),
            'demo player still on the monthly board';
    END IF;

    -- ── 6. Player search ────────────────────────────────────────────────────
    v_b := NULL;
    FOR v_sport IN SELECT id FROM sport LOOP
        SELECT s.id INTO v_b FROM public.search_players_nearby(v_sport) s LIMIT 1;
        EXIT WHEN v_b IS NOT NULL;
    END LOOP;
    IF v_b IS NOT NULL THEN
        UPDATE profile SET is_demo = true WHERE id = v_b;
        ASSERT NOT EXISTS (SELECT 1 FROM public.search_players_nearby(v_sport) s WHERE s.id = v_b),
            'demo player still in player search';
    END IF;

    RAISE NOTICE 'profile_is_demo_test: all assertions passed';
END $$;

ROLLBACK;
