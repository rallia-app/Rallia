-- ============================================
-- Game chat rejoiners keep their own earlier messages; players can't move joined_at
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/match_chat_rejoin_keeps_own_history_test.sql
--
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

CREATE TEMP TABLE t_ids (k text PRIMARY KEY, v uuid);
GRANT ALL ON t_ids TO authenticated;

DO $$
DECLARE
    v_host  uuid;
    v_first uuid;
    v_late  uuid;
    v_sport uuid;
    v_match uuid;
    v_conv  uuid;
BEGIN
    SELECT id INTO v_host  FROM player WHERE NOT public.is_admin(id) ORDER BY id LIMIT 1;
    SELECT id INTO v_first FROM player WHERE NOT public.is_admin(id) ORDER BY id OFFSET 1 LIMIT 1;
    SELECT id INTO v_late  FROM player WHERE NOT public.is_admin(id) ORDER BY id OFFSET 2 LIMIT 1;
    SELECT id INTO v_sport FROM sport ORDER BY id LIMIT 1;
    ASSERT v_late IS NOT NULL AND v_sport IS NOT NULL, 'need three non-admin players and a sport';

    INSERT INTO public.match (created_by, sport_id, location_type, location_name, match_date, start_time,
                              end_time, visibility, format, timezone)
    VALUES (v_host, v_sport, 'custom', 'Test court', current_date + 3, '18:00', '19:30', 'public',
            'doubles', 'America/Toronto')
    RETURNING id INTO v_match;

    INSERT INTO public.match_participant (match_id, player_id, status, is_host)
    VALUES (v_match, v_host, 'joined', true)
    ON CONFLICT (match_id, player_id) DO UPDATE SET status = 'joined';
    INSERT INTO public.match_participant (match_id, player_id, status)
    VALUES (v_match, v_first, 'joined');
    SELECT id INTO v_conv FROM public.conversation WHERE match_id = v_match;

    UPDATE public.conversation SET created_at = now() - interval '2 hours' WHERE id = v_conv;
    UPDATE public.conversation_participant SET joined_at = now() - interval '2 hours'
     WHERE conversation_id = v_conv;
    INSERT INTO public.message (conversation_id, sender_id, content, created_at)
    VALUES (v_conv, v_first, 'before late joiner', now() - interval '1 hour');

    -- Late joiner joined 30 min ago, posted, then left; the chat went on.
    INSERT INTO public.match_participant (match_id, player_id, status)
    VALUES (v_match, v_late, 'joined');
    UPDATE public.conversation_participant SET joined_at = now() - interval '30 minutes'
     WHERE conversation_id = v_conv AND player_id = v_late;
    INSERT INTO public.message (conversation_id, sender_id, content, created_at)
    VALUES (v_conv, v_late, 'late own message', now() - interval '20 minutes');
    UPDATE public.match_participant SET status = 'left' WHERE match_id = v_match AND player_id = v_late;
    INSERT INTO public.message (conversation_id, sender_id, content, created_at)
    VALUES (v_conv, v_first, 'while away', now() - interval '10 minutes');

    INSERT INTO t_ids VALUES ('late', v_late), ('conv', v_conv), ('match', v_match);
END $$;

SET LOCAL ROLE authenticated;

-- Rejoin as the player: own message and later ones come back, older history stays hidden.
DO $$
DECLARE
    v_late uuid := (SELECT v FROM t_ids WHERE k = 'late');
    v_conv uuid := (SELECT v FROM t_ids WHERE k = 'conv');
    v_joined timestamptz;
    v_n int;
BEGIN
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', v_late::text, 'role', 'authenticated')::text, true);
    RESET ROLE;
    UPDATE public.match_participant SET status = 'joined'
     WHERE match_id = (SELECT v FROM t_ids WHERE k = 'match') AND player_id = v_late;
    SET LOCAL ROLE authenticated;

    SELECT joined_at INTO v_joined FROM public.conversation_participant
     WHERE conversation_id = v_conv AND player_id = v_late;
    ASSERT v_joined = now() - interval '20 minutes', format('rejoin joined_at should be the first own message, got %s', v_joined);

    ASSERT EXISTS (SELECT 1 FROM public.message WHERE conversation_id = v_conv AND content = 'late own message'),
        'rejoiner must read their own earlier message';
    ASSERT EXISTS (SELECT 1 FROM public.message WHERE conversation_id = v_conv AND content = 'while away'),
        'rejoiner reads messages after their first post';
    ASSERT NOT EXISTS (SELECT 1 FROM public.message WHERE conversation_id = v_conv AND content = 'before late joiner'),
        'rejoiner must not read history from before they took part';

    -- Moving joined_at back is ignored.
    UPDATE public.conversation_participant SET joined_at = now() - interval '1 day'
     WHERE conversation_id = v_conv AND player_id = v_late;
    SELECT joined_at INTO v_joined FROM public.conversation_participant
     WHERE conversation_id = v_conv AND player_id = v_late;
    ASSERT v_joined = now() - interval '20 minutes', format('player moved joined_at to %s', v_joined);
    SELECT count(*) INTO v_n FROM public.message WHERE conversation_id = v_conv AND content = 'before late joiner';
    ASSERT v_n = 0, 'history leaked after joined_at update';

    -- Re-inserting with a past joined_at is clamped.
    DELETE FROM public.conversation_participant WHERE conversation_id = v_conv AND player_id = v_late;
    INSERT INTO public.conversation_participant (conversation_id, player_id, joined_at)
    VALUES (v_conv, v_late, now() - interval '1 day');
    SELECT joined_at INTO v_joined FROM public.conversation_participant
     WHERE conversation_id = v_conv AND player_id = v_late;
    ASSERT v_joined = now() - interval '20 minutes', format('insert kept a forged joined_at: %s', v_joined);

    RAISE NOTICE 'OK rejoin keeps own history, joined_at is server-owned';
END $$;

ROLLBACK;
