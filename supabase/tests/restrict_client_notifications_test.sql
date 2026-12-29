-- App clients notify only people they share a game with; server paths stay unrestricted.
BEGIN;

CREATE FUNCTION pg_temp.server_notify(p_user uuid) RETURNS integer
LANGUAGE sql SECURITY DEFINER AS $$
  SELECT count(*)::integer FROM public.insert_notifications(jsonb_build_array(jsonb_build_object(
    'user_id', p_user, 'type', 'nearby_match_available', 'title', 'server path')));
$$;
GRANT EXECUTE ON FUNCTION pg_temp.server_notify(uuid) TO authenticated;

DO $$
DECLARE
  v_match uuid;
  v_host uuid;
  v_player uuid;
  v_stranger uuid;
  v_row public.notification;
  v_count integer;
BEGIN
  IF has_function_privilege('anon', 'private.insert_notifications_unchecked(jsonb)', 'EXECUTE')
     OR has_function_privilege('anon', 'private.client_may_notify(uuid,text,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon can execute the private notification helpers';
  END IF;

  SELECT m.id, m.created_by, mp.player_id INTO v_match, v_host, v_player
  FROM public.match m
  JOIN public.match_participant mp ON mp.match_id = m.id AND mp.status = 'joined'
  WHERE mp.player_id <> m.created_by
    AND NOT EXISTS (SELECT 1 FROM public.admin a WHERE a.id IN (m.created_by, mp.player_id))
  LIMIT 1;
  IF v_match IS NULL THEN
    RAISE EXCEPTION 'fixture: no game with a host and a joined non-admin player';
  END IF;

  SELECT p.id INTO v_stranger
  FROM public.player p
  WHERE p.id NOT IN (v_host, v_player)
    AND NOT EXISTS (SELECT 1 FROM public.match_participant mp WHERE mp.match_id = v_match AND mp.player_id = p.id)
    AND NOT EXISTS (SELECT 1 FROM public.admin a WHERE a.id = p.id)
  LIMIT 1;

  PERFORM set_config('request.jwt.claims',
    json_build_object('sub', v_player::text, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;

  v_row := public.insert_notification(p_user_id => v_host, p_type => 'match_join_request'::public.notification_type_enum,
                                      p_target_id => v_match, p_title => 'ok');
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'FAIL: a player could not notify the host of their own game';
  END IF;

  v_row := public.insert_notification(p_user_id => v_stranger, p_type => 'match_join_request'::public.notification_type_enum,
                                      p_target_id => v_match, p_title => 'spoof');
  IF v_row.id IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: a player notified someone with no link to the game';
  END IF;

  v_row := public.insert_notification(p_user_id => v_host, p_type => 'org_announcement'::public.notification_type_enum,
                                      p_target_id => v_match, p_title => 'spoof');
  IF v_row.id IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: a player sent a notification type the app never sends';
  END IF;

  v_row := public.insert_notification(p_user_id => v_host, p_type => 'match_join_request',
                                      p_target_id => v_match, p_title => 'legacy overload');
  IF v_row.id IS NULL THEN
    RAISE EXCEPTION 'FAIL: the text overload refused a valid notification';
  END IF;

  SELECT count(*) INTO v_count FROM public.insert_notifications(jsonb_build_array(
    jsonb_build_object('user_id', v_host, 'type', 'match_player_joined', 'target_id', v_match, 'title', 'ok'),
    jsonb_build_object('user_id', v_stranger, 'type', 'match_player_joined', 'target_id', v_match, 'title', 'spoof'),
    jsonb_build_object('user_id', v_player, 'type', 'reminder', 'title', 'self')));
  IF v_count <> 2 THEN
    RAISE EXCEPTION 'FAIL: batch kept % notifications, expected 2 (host + self)', v_count;
  END IF;

  IF pg_temp.server_notify(v_stranger) <> 1 THEN
    RAISE EXCEPTION 'FAIL: a definer function called during a player request was refused';
  END IF;

  RESET ROLE;
  SET LOCAL ROLE service_role;
  SELECT count(*) INTO v_count FROM public.insert_notifications(jsonb_build_array(
    jsonb_build_object('user_id', v_stranger, 'type', 'nearby_match_available', 'title', 'edge function')));
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: service_role was refused';
  END IF;

  RESET ROLE;
  SELECT count(*) INTO v_count FROM public.insert_notifications(jsonb_build_array(
    jsonb_build_object('user_id', v_stranger, 'type', 'nearby_match_available', 'title', 'cron')));
  IF v_count <> 1 THEN
    RAISE EXCEPTION 'FAIL: postgres (cron, triggers) was refused';
  END IF;

  RAISE NOTICE 'PASS: players notify only people on their game; server paths unrestricted';
END $$;

ROLLBACK;
