-- Chat notices are high-priority pushes, and nothing else about them changed:
-- muted, silent, blocked and already-open chats still notify nobody, and
-- announcements keep their normal priority.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/chat_notification_priority_test.sql
--
-- One transaction, ROLLBACK at the end.

BEGIN;

DO $$
DECLARE
  v_p     uuid[];
  v_chat  uuid;
  v_news  uuid;
  v_n     int;
  v_row   notification;
BEGIN
  SELECT array_agg(id) INTO v_p FROM (
    SELECT p.id FROM player p JOIN profile pr ON pr.id = p.id
     WHERE NOT pr.is_demo AND NOT public.is_admin(p.id)
     ORDER BY p.id LIMIT 5) t;
  ASSERT array_length(v_p, 1) = 5, 'need five non-admin players';
  DELETE FROM player_block WHERE player_id = ANY (v_p) OR blocked_player_id = ANY (v_p);
  DELETE FROM active_conversation WHERE player_id = ANY (v_p);

  -- 1 writes, 2 listens, 3 muted the chat, 4 blocked 1, 5 has the chat open.
  INSERT INTO conversation (conversation_type, created_by) VALUES ('group_chat', v_p[1]) RETURNING id INTO v_chat;
  INSERT INTO conversation_participant (conversation_id, player_id, is_muted)
  SELECT v_chat, p, p = v_p[3] FROM unnest(v_p) p;
  INSERT INTO player_block (player_id, blocked_player_id) VALUES (v_p[4], v_p[1]);
  INSERT INTO active_conversation (player_id, conversation_id, active_at) VALUES (v_p[5], v_chat, now());

  INSERT INTO message (conversation_id, sender_id, content) VALUES (v_chat, v_p[1], 'on my way');

  SELECT count(*) INTO v_n FROM notification WHERE target_id = v_chat;
  ASSERT v_n = 1, format('only the listening player is notified, got %s', v_n);
  SELECT * INTO v_row FROM notification WHERE target_id = v_chat;
  ASSERT v_row.user_id = v_p[2], 'the wrong player was notified';
  ASSERT v_row.type = 'new_message', 'the type must not change';
  ASSERT v_row.priority = 'high', format('expected a high priority, got %s', v_row.priority);
  ASSERT v_row.read_at IS NOT NULL, 'chat notices stay out of the bell count';

  INSERT INTO message (conversation_id, sender_id, content, metadata)
  VALUES (v_chat, v_p[1], 'quiet card', '{"silent": true}');
  SELECT count(*) INTO v_n FROM notification WHERE target_id = v_chat;
  ASSERT v_n = 1, 'a silent message must notify nobody';

  -- Announcements reach everyone at once and are not urgent.
  SELECT id INTO v_news FROM conversation WHERE conversation_type = 'announcement' LIMIT 1;
  ASSERT v_news IS NOT NULL, 'the announcement channel must exist';
  UPDATE announcement_fanout_job SET status = 'done' WHERE status = 'pending';
  DELETE FROM notification WHERE target_id = v_news;
  INSERT INTO conversation_participant (conversation_id, player_id) VALUES (v_news, v_p[2])
  ON CONFLICT DO NOTHING;
  UPDATE conversation_participant SET is_muted = false WHERE conversation_id = v_news AND player_id = v_p[2];
  INSERT INTO message (conversation_id, sender_id, content) VALUES (v_news, v_p[1], 'news');
  PERFORM public.process_announcement_fanout(100000);
  ASSERT EXISTS (SELECT 1 FROM notification WHERE target_id = v_news), 'the announcement must go out';
  ASSERT NOT EXISTS (SELECT 1 FROM notification WHERE target_id = v_news AND priority <> 'normal'),
    'announcements keep their normal priority';

  RAISE NOTICE 'PASS: chat notices are high priority, for the same players as before';
END $$;

-- A request to join a community: high for its moderators, nobody else is told,
-- and the answer keeps its normal priority.
DO $$
DECLARE v_p uuid[]; v_net uuid; v_member uuid; v_row notification;
BEGIN
  SELECT array_agg(id) INTO v_p FROM (
    SELECT p.id FROM player p JOIN profile pr ON pr.id = p.id
     WHERE NOT pr.is_demo AND NOT public.is_admin(p.id)
     ORDER BY p.id LIMIT 3) t;
  INSERT INTO network (name, network_type_id, created_by, is_private)
  SELECT 'Priority test', id, v_p[1], false FROM network_type WHERE name = 'community' RETURNING id INTO v_net;
  INSERT INTO network_member (network_id, player_id, status, role)
  VALUES (v_net, v_p[1], 'active', 'moderator'), (v_net, v_p[2], 'active', 'member')
  ON CONFLICT (network_id, player_id) DO UPDATE SET status = EXCLUDED.status, role = EXCLUDED.role;
  DELETE FROM notification WHERE target_id = v_net;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[3], 'role', 'authenticated')::text, true);
  v_member := request_to_join_community(v_net);
  ASSERT (SELECT count(*) FROM notification WHERE target_id = v_net) = 1, 'only the moderator is told';
  SELECT * INTO v_row FROM notification WHERE target_id = v_net;
  ASSERT v_row.user_id = v_p[1] AND v_row.type = 'community_join_request', 'the moderator gets the request';
  ASSERT v_row.priority = 'high', format('expected a high priority request, got %s', v_row.priority);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[1], 'role', 'authenticated')::text, true);
  PERFORM approve_community_member(v_net, v_member);
  ASSERT (SELECT priority FROM notification WHERE target_id = v_net AND type = 'community_join_accepted') = 'normal',
    'the answer keeps its normal priority';
  RAISE NOTICE 'PASS: a community request is high priority, its answer is not';
END $$;

ROLLBACK;
