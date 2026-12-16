-- ============================================
-- Game chats hide messages sent before a late joiner joined
-- ============================================
-- Founding members (host + first joiner) see the whole chat. A player who
-- joins later sees only messages from their joined_at on: in direct reads
-- (RLS), in the inbox preview and in unread counts. Other chat types keep
-- full history.
--
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/match_chat_hide_history_before_join_test.sql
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
    v_old   uuid;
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
    ASSERT v_conv IS NOT NULL, 'chat created on first join';

    -- The chat started two hours ago; one message was sent before the late joiner arrived.
    UPDATE public.conversation SET created_at = now() - interval '2 hours' WHERE id = v_conv;
    UPDATE public.conversation_participant SET joined_at = now() - interval '2 hours'
     WHERE conversation_id = v_conv;
    INSERT INTO public.message (conversation_id, sender_id, content, created_at)
    VALUES (v_conv, v_first, 'before late joiner', now() - interval '1 hour')
    RETURNING id INTO v_old;

    INSERT INTO public.match_participant (match_id, player_id, status)
    VALUES (v_match, v_late, 'joined');

    INSERT INTO public.message (conversation_id, sender_id, content, created_at)
    VALUES (v_conv, v_first, 'after late joiner', now() + interval '1 minute');

    INSERT INTO t_ids VALUES ('host', v_host), ('first', v_first), ('late', v_late),
                             ('conv', v_conv), ('old', v_old);
END $$;

SET LOCAL ROLE authenticated;

-- Late joiner: only the newer message, in reads, preview and unread counts.
DO $$
DECLARE
    v_late uuid := (SELECT v FROM t_ids WHERE k = 'late');
    v_conv uuid := (SELECT v FROM t_ids WHERE k = 'conv');
    v_n int;
    v_preview text;
    v_unread bigint;
BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_late::text)::text, true);

    SELECT count(*) INTO v_n FROM public.message WHERE conversation_id = v_conv;
    ASSERT v_n = 1, format('late joiner should read 1 message, read %s', v_n);
    ASSERT NOT EXISTS (SELECT 1 FROM public.message WHERE id = (SELECT v FROM t_ids WHERE k = 'old')),
        'late joiner must not read the earlier message';

    SELECT last_message_content, unread_count INTO v_preview, v_unread
      FROM public.get_player_conversations_optimized(v_late, NULL::uuid) WHERE id = v_conv;
    ASSERT v_preview = 'after late joiner', format('optimized preview leaked: %s', v_preview);
    ASSERT v_unread = 1, format('optimized unread should be 1, got %s', v_unread);

    SELECT last_message_content INTO v_preview
      FROM public.get_player_conversations_filtered(v_late, 'all', '', 50, 0, NULL::uuid) WHERE id = v_conv;
    ASSERT v_preview = 'after late joiner', format('filtered preview leaked: %s', v_preview);

    ASSERT public.get_total_unread_count(v_late) >= 1, 'total unread counts the new message';
    SELECT count(*) INTO v_n FROM public.message m
      JOIN public.conversation_participant cp ON cp.conversation_id = m.conversation_id AND cp.player_id = v_late
     WHERE m.conversation_id = v_conv AND m.created_at > cp.last_read_at;
    ASSERT v_n = 1, 'only the post-join message is unread';

    RAISE NOTICE 'OK late joiner';
END $$;

-- Founding members keep the whole history.
DO $$
DECLARE
    v_conv uuid := (SELECT v FROM t_ids WHERE k = 'conv');
    v_who text;
    v_n int;
BEGIN
    FOREACH v_who IN ARRAY ARRAY['host', 'first'] LOOP
        PERFORM set_config('request.jwt.claims',
            json_build_object('sub', (SELECT v FROM t_ids WHERE k = v_who)::text)::text, true);
        SELECT count(*) INTO v_n FROM public.message WHERE conversation_id = v_conv;
        ASSERT v_n = 2, format('%s should read 2 messages, read %s', v_who, v_n);
    END LOOP;
    RAISE NOTICE 'OK founding members';
END $$;

RESET ROLE;

-- Leaving and rejoining starts a new window.
DO $$
DECLARE
    v_late uuid := (SELECT v FROM t_ids WHERE k = 'late');
    v_conv uuid := (SELECT v FROM t_ids WHERE k = 'conv');
    v_match uuid := (SELECT match_id FROM public.conversation WHERE id = (SELECT v FROM t_ids WHERE k = 'conv'));
BEGIN
    UPDATE public.match_participant SET status = 'left' WHERE match_id = v_match AND player_id = v_late;
    ASSERT NOT EXISTS (SELECT 1 FROM public.conversation_participant
                        WHERE conversation_id = v_conv AND player_id = v_late), 'leaving removes the member';
    RAISE NOTICE 'OK leave removes membership';
END $$;

ROLLBACK;
