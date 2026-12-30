-- ============================================
-- Account deletion: no e-mail address, name or phone left anywhere, and the old chat is closed
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion_traces_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

CREATE TEMP TABLE t_p AS SELECT n, gen_random_uuid() AS id FROM generate_series(1, 3) n;
CREATE TEMP TABLE t_x (k text PRIMARY KEY, v uuid);
GRANT SELECT ON t_p, t_x TO authenticated, anon;
CREATE FUNCTION pg_temp.p(i int) RETURNS uuid LANGUAGE sql AS 'SELECT id FROM t_p WHERE n = i';
CREATE FUNCTION pg_temp.x(name text) RETURNS uuid LANGUAGE sql AS 'SELECT v FROM t_x WHERE k = name';
GRANT EXECUTE ON FUNCTION pg_temp.p(int), pg_temp.x(text) TO authenticated;

-- Every place of the database where a text matches, as table.column.
CREATE FUNCTION pg_temp.places(p_pattern text) RETURNS text[] LANGUAGE plpgsql AS $$
DECLARE r record; v_hit boolean; v_all text[] := '{}';
BEGIN
  FOR r IN SELECT a.attrelid::regclass AS tbl, a.attname
             FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
            WHERE c.relkind = 'r' AND c.relnamespace IN ('public'::regnamespace, 'private'::regnamespace, 'auth'::regnamespace)
              AND a.attnum > 0 AND NOT a.attisdropped
              AND a.atttypid IN ('text'::regtype, 'varchar'::regtype, 'jsonb'::regtype, 'json'::regtype, 'text[]'::regtype, 'tsvector'::regtype) LOOP
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %s WHERE %I::text ILIKE $1)', r.tbl, r.attname) INTO v_hit USING p_pattern;
    IF v_hit THEN v_all := v_all || (r.tbl || '.' || r.attname); END IF;
  END LOOP;
  RETURN v_all;
END $$;

INSERT INTO auth.users (id, email, phone, instance_id, aud, role, raw_user_meta_data)
SELECT id, CASE n WHEN 1 THEN 'Quillobert@Example.test' ELSE 'traces-' || n || '@example.test' END, CASE n WHEN 1 THEN '15145550177' END,
       '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
       CASE n WHEN 1 THEN '{"full_name": "Quillobert Vantressange"}' ELSE '{}' END::jsonb FROM t_p;
UPDATE profile p SET first_name = CASE n WHEN 1 THEN 'Quillobert' ELSE 'Autre' || n END, last_name = CASE n WHEN 1 THEN 'Vantressange' END,
       phone = CASE n WHEN 1 THEN '+15145550177' END, email = CASE n WHEN 1 THEN 'Quillobert@Example.test' ELSE p.email END,
       preferred_locale = CASE n WHEN 2 THEN 'fr-CA' ELSE 'en-CA' END::locale_enum
  FROM t_p WHERE p.id = t_p.id;
INSERT INTO player (id) SELECT id FROM t_p ON CONFLICT DO NOTHING;

-- 1. Traces, through the real chat and game triggers when there is one.
DO $$
DECLARE v_id uuid; v_m uuid; v_mail text := 'quillobert@example.test';
BEGIN
  INSERT INTO conversation (conversation_type, created_by) VALUES ('direct', pg_temp.p(1)) RETURNING id INTO v_id;
  INSERT INTO t_x VALUES ('chat', v_id);
  INSERT INTO conversation_participant (conversation_id, player_id) VALUES (v_id, pg_temp.p(1)), (v_id, pg_temp.p(2));
  INSERT INTO message (conversation_id, sender_id, content) VALUES (v_id, pg_temp.p(1), 'my number is 15145550177'), (v_id, pg_temp.p(2), 'ok');

  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, format, visibility, join_mode, location_type, location_name, is_auto_generated)
  VALUES ((SELECT id FROM sport ORDER BY name LIMIT 1), pg_temp.p(2), current_date - 5, '18:00', '19:00', 'America/Toronto', 'singles', 'public', 'direct', 'tbd', 'Parc', true)
  RETURNING id INTO v_m;
  INSERT INTO t_x VALUES ('game', v_m);
  INSERT INTO match_participant (match_id, player_id, status) VALUES (v_m, pg_temp.p(1), 'joined');
  SELECT id INTO v_id FROM conversation WHERE match_id = v_m;
  IF v_id IS NULL THEN
    INSERT INTO conversation (conversation_type, created_by, match_id) VALUES ('match', pg_temp.p(2), v_m) RETURNING id INTO v_id;
    INSERT INTO conversation_participant (conversation_id, player_id) VALUES (v_id, pg_temp.p(1)), (v_id, pg_temp.p(2));
  END IF;
  INSERT INTO message (conversation_id, sender_id, content, message_type, metadata) VALUES
    (v_id, 'a11a0000-0000-4000-8000-000000000001', '✅ Quillobert booked Court 3', 'court_booked', '{"booked_by": "Quillobert", "court_label": "Court 3"}');
  INSERT INTO notification (user_id, type, target_id, title, body, payload) VALUES
    (pg_temp.p(2), 'match_player_joined', v_m, 'Quillobert s''est joint à ta partie', 'Quillobert Vantressange joue avec toi', jsonb_build_object('matchId', v_m, 'playerName', 'Quillobert')),
    (pg_temp.p(3), 'match_join_request', gen_random_uuid(), 'Quillobert Vantressange wants to join', NULL, jsonb_build_object('playerUserId', pg_temp.p(1), 'playerName', 'Quillobert Vantressange')),
    (pg_temp.p(3), 'match_join_request', gen_random_uuid(), 'Quillobertine wants to join', NULL, jsonb_build_object('matchId', v_m, 'playerName', 'Quillobertine'));

  WITH b AS (INSERT INTO email_broadcast (subject, body, audience) VALUES ('s', 'b', '{}') RETURNING id)
  INSERT INTO email_broadcast_recipient (broadcast_id, user_id, email)
  SELECT b.id, u, e FROM b, (VALUES (pg_temp.p(1), 'Quillobert@Example.test'), (NULL, v_mail), (pg_temp.p(2), 'traces-2@example.test')) x(u, e);
  INSERT INTO digest_event (user_id, resend_id, event_type, occurred_at, payload) VALUES
    (pg_temp.p(1), 'r1', 'email.opened', now(), jsonb_build_object('data', jsonb_build_object('to', jsonb_build_array(v_mail)))),
    (NULL, 'r2', 'email.delivered', now(), jsonb_build_object('data', jsonb_build_object('to', jsonb_build_array('Quillobert@example.test')))),
    (NULL, 'r3', 'email.delivered', now(), jsonb_build_object('data', jsonb_build_object('to', jsonb_build_array('traces-2@example.test'))));
  INSERT INTO invitation (email, token, source, inviter_id, role, expires_at)
  SELECT e, gen_random_uuid()::text, (enum_range(NULL::invite_source_enum))[1], i, (enum_range(NULL::app_role_enum))[1], now() + interval '3 days'
    FROM (VALUES (v_mail, pg_temp.p(2)), ('someone@example.test', pg_temp.p(1))) x(e, i);
  INSERT INTO waitlist_signup (email, name) VALUES (v_mail, 'Quillobert');
  INSERT INTO raffle_entry (email) VALUES (v_mail);
  INSERT INTO referral_invite (referrer_id, email) VALUES (pg_temp.p(2), v_mail);
  INSERT INTO match_interest (match_id, email, name, locale) VALUES (v_m, v_mail, 'Quillobert', 'fr-CA');
  INSERT INTO tennis_survey_response (survey_slug, survey_version, answers, email, contact_consent, call_ok) VALUES ('s', 1, '{}', v_mail, true, true);
  INSERT INTO revenuecat_event_log (event_id, event_type, app_user_id, payload)
  VALUES ('f19', 'TEST', pg_temp.p(1)::text, jsonb_build_object('event', jsonb_build_object('id', 'f19', 'subscriber_attributes', jsonb_build_object('$email', jsonb_build_object('value', v_mail)))));
  INSERT INTO admin_audit_log (action_type, entity_type, entity_id, entity_name, old_data, metadata)
  VALUES ('update', 'player', pg_temp.p(1), 'Quillobert Vantressange', jsonb_build_object('email', v_mail, 'phone', '+15145550177', 'is_active', true), '{"note": "asked by Quillobert"}');
  INSERT INTO admin_alert (alert_type, title, message, severity, source_type, source_id) VALUES ('user_activity', 'Report', 'Report on Quillobert Vantressange', 'info', 'player', pg_temp.p(1));
  INSERT INTO auth.audit_log_entries (instance_id, id, payload, created_at)
  VALUES ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), json_build_object('action', 'login', 'actor_id', pg_temp.p(1), 'actor_username', v_mail), now());
  INSERT INTO auth.identities (provider_id, user_id, identity_data, provider) VALUES (pg_temp.p(1)::text, pg_temp.p(1), jsonb_build_object('email', v_mail), 'google');
  ASSERT cardinality(pg_temp.places('%quillobert@example.test%')) >= 14, 'fixture: the address is all over the place';
END $$;

-- 2. Before the deletion the chat works; after it, nobody can write in it.
DO $$
DECLARE v_refused boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.p(2), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  INSERT INTO message (conversation_id, sender_id, content) VALUES (pg_temp.x('chat'), pg_temp.p(2), 'still here');
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);

  PERFORM anonymize_account(pg_temp.p(1));

  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.p(2), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    INSERT INTO message (conversation_id, sender_id, content) VALUES (pg_temp.x('chat'), pg_temp.p(2), 'anyone?');
  EXCEPTION WHEN insufficient_privilege THEN v_refused := true;
  END;
  ASSERT v_refused, 'nobody is there to read it';
  ASSERT (SELECT other_participant_first_name = 'Ancien joueur' AND other_participant_last_name IS NULL
            FROM get_player_conversations_optimized(pg_temp.p(2)) c WHERE c.id = pg_temp.x('chat')), 'the chat list says who it was';
  UPDATE message SET deleted_at = now(), content = '' WHERE conversation_id = pg_temp.x('chat') AND sender_id = pg_temp.p(2) AND content = 'ok';
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
  ASSERT (SELECT deleted_at IS NOT NULL FROM message WHERE conversation_id = pg_temp.x('chat') AND content = ''), 'their own message can still be removed';
END $$;

-- 3. The job erases every trace, then forgets what it searched for.
DO $$
DECLARE v_left text[];
BEGIN
  ASSERT (SELECT old_email = 'quillobert@example.test' AND traces_erased_at IS NULL FROM private.account_cleanup WHERE user_id = pg_temp.p(1)), 'waiting for the job';
  PERFORM private.erase_pending_account_traces();
  ASSERT (SELECT traces_erased_at IS NOT NULL AND old_email IS NULL AND old_names IS NULL AND related_ids IS NULL
            FROM private.account_cleanup WHERE user_id = pg_temp.p(1)), 'job done: ' || COALESCE((SELECT last_error FROM private.account_cleanup WHERE user_id = pg_temp.p(1)), '-');

  v_left := pg_temp.places('%quillobert@example.test%');
  ASSERT v_left = '{}', 'address left in: ' || array_to_string(v_left, ', ');
  v_left := pg_temp.places('%5145550177%');
  ASSERT v_left = '{}', 'phone left in: ' || array_to_string(v_left, ', ');
  v_left := pg_temp.places('%vantressange%');
  ASSERT v_left = '{}', 'last name left in: ' || array_to_string(v_left, ', ');
  ASSERT (SELECT count(*) = 1 FROM notification WHERE title = 'Quillobertine wants to join'), 'someone with a longer name is not touched';
  DELETE FROM notification WHERE title = 'Quillobertine wants to join';
  v_left := pg_temp.places('%quillobert%');
  ASSERT v_left = '{}', 'first name left in: ' || array_to_string(v_left, ', ');

  ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = pg_temp.p(2) AND title = 'Ancien joueur s''est joint à ta partie'
            AND body = 'Ancien joueur joue avec toi' AND payload ->> 'playerName' = 'Ancien joueur'), 'a French notice';
  ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = pg_temp.p(3) AND title = 'Former player wants to join'), 'an English notice';
  ASSERT (SELECT count(*) = 1 FROM message WHERE content = '✅ Ancien joueur booked Court 3' AND metadata ->> 'booked_by' = 'Ancien joueur'), 'a card in a chat';
  ASSERT (SELECT count(*) = 3 AND count(DISTINCT email) = 2 FROM email_broadcast_recipient r
           WHERE r.user_id IN (pg_temp.p(1), pg_temp.p(2)) OR email LIKE 'deleted-' || pg_temp.p(1) || '%'), 'the totals of a mass e-mail stay';
  ASSERT EXISTS (SELECT 1 FROM digest_event WHERE resend_id = 'r3'), 'the log of the others stays';
  ASSERT (SELECT status = 'cancelled' FROM invitation WHERE inviter_id = pg_temp.p(2)), 'an invitation to the old address is cancelled';
  ASSERT (SELECT email = 'someone@example.test' FROM invitation WHERE inviter_id = pg_temp.p(1)), 'an invitation they sent stays, and does not block';
  ASSERT (SELECT entity_name = 'Ancien joueur' AND old_data = '{"is_active": true}' FROM admin_audit_log WHERE entity_id = pg_temp.p(1) AND action_type = 'update'), 'admin history without the person';
END $$;

ROLLBACK;
