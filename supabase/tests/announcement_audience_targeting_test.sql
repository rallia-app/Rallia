-- ============================================
-- Announcements targeted by language and sport
-- ============================================
-- An announcement with an audience reaches only matching players: in direct
-- reads, inbox preview, unread counts and push notifications. Untargeted
-- announcements still reach everyone.
--
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/announcement_audience_targeting_test.sql
--
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

CREATE TEMP TABLE t_ids (k text PRIMARY KEY, v uuid);
GRANT ALL ON t_ids TO authenticated;

DO $$
DECLARE
    c_channel constant uuid := 'a11a0002-0000-4000-8000-000000000001';
    v_admin uuid;
    v_en_tennis uuid;
    v_fr_tennis uuid;
    v_en_pickle uuid;
    v_tennis uuid;
    v_pickle uuid;
    v_raised boolean;
BEGIN
    ASSERT EXISTS (SELECT 1 FROM conversation WHERE id = c_channel), 'needs the global announcement channel';
    SELECT id INTO v_tennis FROM sport WHERE name = 'tennis';
    SELECT id INTO v_pickle FROM sport WHERE name = 'pickleball';

    SELECT id INTO v_admin     FROM player WHERE NOT public.is_admin(id) ORDER BY id LIMIT 1;
    SELECT id INTO v_en_tennis FROM player WHERE NOT public.is_admin(id) ORDER BY id OFFSET 1 LIMIT 1;
    SELECT id INTO v_fr_tennis FROM player WHERE NOT public.is_admin(id) ORDER BY id OFFSET 2 LIMIT 1;
    SELECT id INTO v_en_pickle FROM player WHERE NOT public.is_admin(id) ORDER BY id OFFSET 3 LIMIT 1;
    ASSERT v_en_pickle IS NOT NULL, 'need four non-admin players';

    INSERT INTO admin (id, role) VALUES (v_admin, 'super_admin');

    UPDATE profile SET preferred_locale = 'en-CA' WHERE id IN (v_en_tennis, v_en_pickle);
    UPDATE profile SET preferred_locale = 'fr-CA' WHERE id = v_fr_tennis;
    DELETE FROM player_sport WHERE player_id IN (v_en_tennis, v_fr_tennis, v_en_pickle);
    INSERT INTO player_sport (player_id, sport_id) VALUES
        (v_en_tennis, v_tennis), (v_fr_tennis, v_tennis), (v_en_pickle, v_pickle);

    INSERT INTO conversation_participant (conversation_id, player_id, last_read_at)
    SELECT c_channel, p, now() - interval '1 day'
    FROM unnest(ARRAY[v_en_tennis, v_fr_tennis, v_en_pickle]) p
    ON CONFLICT (conversation_id, player_id) DO UPDATE SET last_read_at = now() - interval '1 day',
                                                         is_muted = false, is_archived = false;

    -- Clear any queued fanout so the gate reads this test's jobs
    UPDATE announcement_fanout_job SET status = 'done' WHERE status = 'pending';

    INSERT INTO t_ids VALUES ('admin', v_admin), ('en_tennis', v_en_tennis), ('fr_tennis', v_fr_tennis),
                             ('en_pickle', v_en_pickle), ('tennis', v_tennis), ('pickle', v_pickle);

    -- Non-admins cannot post, bad inputs are rejected.
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_en_tennis::text)::text, true);
    v_raised := false;
    BEGIN
        PERFORM post_global_announcement('nope');
    EXCEPTION WHEN raise_exception THEN v_raised := true;
    END;
    ASSERT v_raised, 'non-admin must not post';

    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin::text)::text, true);
    v_raised := false;
    BEGIN
        PERFORM post_global_announcement('bad', 'de');
    EXCEPTION WHEN raise_exception THEN v_raised := SQLERRM = 'INVALID_LANGUAGE';
    END;
    ASSERT v_raised, 'unknown language rejected';
END $$;

-- The audience count matches the rule.
DO $$
DECLARE
    v_all int;
    v_en int;
    v_en_tennis int;
BEGIN
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM t_ids WHERE k = 'admin')::text)::text, true);
    v_all := count_announcement_audience();
    v_en := count_announcement_audience('en');
    v_en_tennis := count_announcement_audience('en', (SELECT v FROM t_ids WHERE k = 'tennis'));
    ASSERT v_all >= v_en AND v_en >= v_en_tennis AND v_en_tennis >= 1,
        format('counts should narrow: all %s, en %s, en+tennis %s', v_all, v_en, v_en_tennis);
    RAISE NOTICE 'OK audience count (all %, en %, en+tennis %)', v_all, v_en, v_en_tennis;
END $$;

-- Post an English tennis announcement, then an untargeted one, and drain the push fanout.
DO $$
DECLARE
    v_targeted uuid;
    v_everyone uuid;
BEGIN
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', (SELECT v FROM t_ids WHERE k = 'admin')::text)::text, true);
    v_targeted := post_global_announcement('English tennis only', 'en', (SELECT v FROM t_ids WHERE k = 'tennis'));
    UPDATE message SET created_at = now() - interval '2 minutes' WHERE id = v_targeted;
    v_everyone := post_global_announcement('For everyone');
    UPDATE message SET created_at = now() - interval '1 minute' WHERE id = v_everyone;
    UPDATE announcement_fanout_job SET created_at = now() - interval '1 minute' WHERE message_id = v_targeted;
    INSERT INTO t_ids VALUES ('targeted', v_targeted), ('everyone', v_everyone);

    DELETE FROM notification WHERE target_id = 'a11a0002-0000-4000-8000-000000000001'
      AND user_id IN (SELECT v FROM t_ids WHERE k IN ('en_tennis', 'fr_tennis', 'en_pickle'));
    WHILE EXISTS (SELECT 1 FROM announcement_fanout_job WHERE status = 'pending') LOOP
        PERFORM process_announcement_fanout(5000);
    END LOOP;
END $$;

-- Pushes: the targeted one only reached the English tennis player.
DO $$
DECLARE
    v_who text;
    v_n int;
    v_expected int;
BEGIN
    FOREACH v_who IN ARRAY ARRAY['en_tennis', 'fr_tennis', 'en_pickle'] LOOP
        SELECT count(*) INTO v_n FROM notification
         WHERE target_id = 'a11a0002-0000-4000-8000-000000000001'
           AND user_id = (SELECT v FROM t_ids WHERE k = v_who);
        v_expected := CASE WHEN v_who = 'en_tennis' THEN 2 ELSE 1 END;
        ASSERT v_n = v_expected, format('%s should get %s pushes, got %s', v_who, v_expected, v_n);
    END LOOP;
    RAISE NOTICE 'OK pushes';
END $$;

SET LOCAL ROLE authenticated;

-- Reads, preview and unread counts per player.
DO $$
DECLARE
    c_channel constant uuid := 'a11a0002-0000-4000-8000-000000000001';
    v_who text;
    v_id uuid;
    v_sees_targeted boolean;
    v_preview text;
    v_unread bigint;
    v_total int;
BEGIN
    FOREACH v_who IN ARRAY ARRAY['en_tennis', 'fr_tennis', 'en_pickle'] LOOP
        v_id := (SELECT v FROM t_ids WHERE k = v_who);
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_id::text)::text, true);

        v_sees_targeted := EXISTS (SELECT 1 FROM message WHERE id = (SELECT v FROM t_ids WHERE k = 'targeted'));
        ASSERT v_sees_targeted = (v_who = 'en_tennis'), format('%s targeted visibility wrong', v_who);
        ASSERT EXISTS (SELECT 1 FROM message WHERE id = (SELECT v FROM t_ids WHERE k = 'everyone')),
            format('%s must see the untargeted announcement', v_who);

        SELECT last_message_content, unread_count INTO v_preview, v_unread
          FROM get_player_conversations_optimized(v_id, NULL::uuid) WHERE id = c_channel;
        ASSERT v_preview = 'For everyone', format('%s preview: %s', v_who, v_preview);
        ASSERT v_unread = CASE WHEN v_who = 'en_tennis' THEN 2 ELSE 1 END,
            format('%s optimized unread: %s', v_who, v_unread);

        SELECT unread_count INTO v_unread
          FROM get_player_conversations_filtered(v_id, 'all', '', 100, 0, NULL::uuid) WHERE id = c_channel;
        ASSERT v_unread = CASE WHEN v_who = 'en_tennis' THEN 2 ELSE 1 END,
            format('%s filtered unread: %s', v_who, v_unread);

        v_total := get_total_unread_count(v_id);
        ASSERT v_total >= CASE WHEN v_who = 'en_tennis' THEN 2 ELSE 1 END, format('%s total unread', v_who);
    END LOOP;
    RAISE NOTICE 'OK reads, preview, unread';
END $$;

ROLLBACK;
