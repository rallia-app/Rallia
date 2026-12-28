-- The chat tab badge counts what the inbox lists for the selected sport.
-- Two sports, unread only in the other one: badge 0. Chats without a sport count
-- in both. After each step the badge must equal the inbox's "Unread" filter for
-- both sports and for no sport, and the old function must answer as before.
--
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/unread_conversations_count_for_sport_test.sql
--
-- One transaction, ROLLBACK at the end. Non-admin players only.

BEGIN;

CREATE TEMP TABLE fx (k text PRIMARY KEY, id uuid) ON COMMIT DROP;
CREATE FUNCTION pg_temp.f(p text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM fx WHERE k = p $$;

-- "<tennis> <pickleball> <every sport>", after checking the inbox and the old function agree.
CREATE FUNCTION pg_temp.badges() RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_me uuid := pg_temp.f('me'); v_sport uuid; v_badge int; v_inbox int; v_out text[] := '{}';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_me, 'role', 'authenticated')::text, true);
  FOREACH v_sport IN ARRAY ARRAY[pg_temp.f('tennis'), pg_temp.f('pickleball'), NULL::uuid] LOOP
    v_badge := public.get_unread_conversations_count_for_sport(v_me, v_sport);
    SELECT count(*) INTO v_inbox
      FROM public.get_player_conversations_filtered(v_me, 'unread', '', 500, 0, v_sport);
    ASSERT v_badge = v_inbox, format('badge %s, inbox %s (sport %s)', v_badge, v_inbox, v_sport);
    v_out := v_out || v_badge::text;
  END LOOP;
  ASSERT public.get_unread_conversations_count(v_me) = v_badge, 'installed apps: same total as before';
  RETURN array_to_string(v_out, ' ');
END $$;

CREATE FUNCTION pg_temp.expect(p_what text, p_want text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_got text := pg_temp.badges();
BEGIN
  ASSERT v_got = p_want, format('%s: want %s, got %s', p_what, p_want, v_got);
END $$;

CREATE FUNCTION pg_temp.say(p_conv text, p_metadata jsonb DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO message (conversation_id, sender_id, content, created_at, metadata)
  VALUES (pg_temp.f(p_conv), pg_temp.f('them'), 'hello', clock_timestamp(), p_metadata);
$$;

CREATE FUNCTION pg_temp.join_both(p_key text, p_conv uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO fx VALUES (p_key, p_conv);
  INSERT INTO conversation_participant (conversation_id, player_id)
  VALUES (p_conv, pg_temp.f('me')), (p_conv, pg_temp.f('them'))
  ON CONFLICT DO NOTHING;
END $$;

DO $$
DECLARE v_p uuid[]; v_id uuid; v_raised boolean := false;
BEGIN
  SELECT array_agg(id) INTO v_p
    FROM (SELECT id FROM player WHERE NOT public.is_admin(id) ORDER BY id LIMIT 2) p;
  ASSERT array_length(v_p, 1) = 2, 'need two non-admin players';
  INSERT INTO fx VALUES ('me', v_p[1]), ('them', v_p[2]),
    ('tennis', (SELECT id FROM sport WHERE name = 'tennis')),
    ('pickleball', (SELECT id FROM sport WHERE name = 'pickleball'));
  ASSERT pg_temp.f('tennis') IS NOT NULL AND pg_temp.f('pickleball') IS NOT NULL, 'need both sports';
  DELETE FROM player_block WHERE player_id = ANY (v_p) OR blocked_player_id = ANY (v_p);
  DELETE FROM conversation_participant WHERE player_id = v_p[1];

  -- ── who can call it ───────────────────────────────────────────────────────
  ASSERT has_function_privilege('authenticated', 'public.get_unread_conversations_count_for_sport(uuid,uuid)', 'EXECUTE'),
    'signed-in players can call it';
  ASSERT NOT has_function_privilege('anon', 'public.get_unread_conversations_count_for_sport(uuid,uuid)', 'EXECUTE'),
    'guests cannot';
  ASSERT (SELECT count(*) FROM pg_proc WHERE proname = 'get_unread_conversations_count') = 1,
    'one old function, no overload';
  PERFORM pg_temp.expect('no chat', '0 0 0');
  BEGIN
    PERFORM public.get_unread_conversations_count_for_sport(v_p[2], NULL);
  EXCEPTION WHEN insufficient_privilege THEN v_raised := true;
  END;
  ASSERT v_raised, 'another player''s count is refused';

  -- ── one chat per way of carrying a sport ──────────────────────────────────
  INSERT INTO conversation (conversation_type, created_by, sport_id)
  VALUES ('group', v_p[1], pg_temp.f('pickleball')) RETURNING id INTO v_id;
  PERFORM pg_temp.join_both('pickle_group', v_id);
  PERFORM pg_temp.say('pickle_group');
  PERFORM pg_temp.expect('unread only in pickleball', '0 1 1');

  INSERT INTO conversation (conversation_type, created_by) VALUES ('group', v_p[1]) RETURNING id INTO v_id;
  PERFORM pg_temp.join_both('pickle_community', v_id);
  INSERT INTO network (name, network_type_id, created_by, conversation_id, sport_id)
  VALUES ('Badge test', (SELECT id FROM network_type WHERE name = 'community'), v_p[1], v_id, pg_temp.f('pickleball'));
  PERFORM pg_temp.say('pickle_community');
  PERFORM pg_temp.expect('a pickleball community', '0 2 2');

  INSERT INTO conversation (conversation_type, created_by) VALUES ('direct', v_p[1]) RETURNING id INTO v_id;
  PERFORM pg_temp.join_both('direct', v_id);
  PERFORM pg_temp.say('direct');
  PERFORM pg_temp.say('direct');
  PERFORM pg_temp.expect('a direct chat counts once, in both sports', '1 3 3');

  -- ── announcements: by audience, not by the chat ───────────────────────────
  PERFORM pg_temp.join_both('news', 'a11a0002-0000-4000-8000-000000000001');
  UPDATE conversation_participant SET last_read_at = clock_timestamp()
   WHERE conversation_id = pg_temp.f('news') AND player_id = v_p[1];
  DELETE FROM player_sport WHERE player_id = v_p[1] AND sport_id = pg_temp.f('pickleball');
  PERFORM pg_temp.say('news', jsonb_build_object('audience', jsonb_build_object('sport_id', pg_temp.f('pickleball'))));
  PERFORM pg_temp.expect('an announcement for players of a sport I do not play', '1 3 3');
  PERFORM pg_temp.say('news');
  PERFORM pg_temp.expect('an announcement for everyone', '2 4 4');

  -- ── muted, archived, read, blocked ────────────────────────────────────────
  UPDATE conversation_participant SET is_muted = true
   WHERE conversation_id = pg_temp.f('direct') AND player_id = v_p[1];
  PERFORM pg_temp.expect('a muted chat still counts', '2 4 4');
  UPDATE conversation_participant SET is_archived = true
   WHERE conversation_id = pg_temp.f('pickle_community') AND player_id = v_p[1];
  PERFORM pg_temp.expect('an archived chat does not', '2 3 3');
  -- Not mark_messages_as_read: its now() is frozen before these messages.
  UPDATE conversation_participant SET last_read_at = clock_timestamp()
   WHERE conversation_id = pg_temp.f('news') AND player_id = v_p[1];
  PERFORM pg_temp.expect('nor a chat I read', '1 2 2');
  INSERT INTO player_block (player_id, blocked_player_id) VALUES (v_p[1], v_p[2]);
  PERFORM pg_temp.expect('nor messages of someone I blocked', '0 0 0');

  RAISE NOTICE 'PASS: the chat badge follows the selected sport';
END $$;

ROLLBACK;
