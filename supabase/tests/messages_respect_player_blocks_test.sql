-- Covers *_messages_respect_player_blocks: a blocked pair cannot write to each
-- other in their direct chat, and in shared chats the one who blocked gets no
-- notice, unread count or preview from the other. Planning a drawn game stays open.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/messages_respect_player_blocks_test.sql
--
-- One transaction, ROLLBACK at the end. Every check is recorded, so one run
-- lists all failures. Non-admin players only.

BEGIN;

CREATE TEMP TABLE fx (k text PRIMARY KEY, id uuid) ON COMMIT DROP;
CREATE TEMP TABLE res (n serial, name text, ok boolean) ON COMMIT DROP;
CREATE FUNCTION pg_temp.f(p text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM fx WHERE k = p $$;
CREATE FUNCTION pg_temp.ck(p_name text, p_ok boolean) RETURNS void LANGUAGE sql AS $$
  INSERT INTO res (name, ok) VALUES (p_name, COALESCE(p_ok, false));
$$;
CREATE FUNCTION pg_temp.as_user(p uuid) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true)::void;
$$;

-- Runs one statement as a signed-in player. Returns 'ok:<rows>' or the SQLSTATE.
CREATE FUNCTION pg_temp.try(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_n bigint; v_out text;
BEGIN
  PERFORM pg_temp.as_user(pg_temp.f(p_who));
  BEGIN
    SET LOCAL ROLE authenticated;
    EXECUTE p_sql;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    v_out := 'ok:' || v_n;
  EXCEPTION WHEN OTHERS THEN
    v_out := SQLSTATE || ' ' || SQLERRM;
  END;
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
  RETURN v_out;
END $$;

-- Sends as the app does. The clock is explicit: now() is frozen in a transaction.
CREATE FUNCTION pg_temp.say(p_who text, p_conv text, p_text text) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.try(p_who, format(
    'INSERT INTO message (conversation_id, sender_id, content, created_at) VALUES (%L, %L, %L, clock_timestamp())',
    pg_temp.f(p_conv), pg_temp.f(p_who), p_text));
$$;

CREATE FUNCTION pg_temp.notices(p_who text, p_conv text) RETURNS int LANGUAGE sql AS $$
  SELECT count(*)::int FROM notification
   WHERE user_id = pg_temp.f(p_who) AND type = 'new_message' AND target_id = pg_temp.f(p_conv);
$$;

CREATE FUNCTION pg_temp.total(p_who text) RETURNS int LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.as_user(pg_temp.f(p_who));
  RETURN public.get_total_unread_count(pg_temp.f(p_who));
END $$;
CREATE FUNCTION pg_temp.chats(p_who text) RETURNS int LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.as_user(pg_temp.f(p_who));
  RETURN public.get_unread_conversations_count(pg_temp.f(p_who));
END $$;

-- The inbox row, from both list functions. They must always agree.
CREATE FUNCTION pg_temp.row(p_who text, p_conv text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_a jsonb; v_b jsonb;
BEGIN
  PERFORM pg_temp.as_user(pg_temp.f(p_who));
  SELECT to_jsonb(r) INTO v_a
    FROM public.get_player_conversations_optimized(pg_temp.f(p_who)) r WHERE r.id = pg_temp.f(p_conv);
  SELECT to_jsonb(r) INTO v_b
    FROM public.get_player_conversations_filtered(pg_temp.f(p_who), p_limit => 500) r
   WHERE r.id = pg_temp.f(p_conv);
  ASSERT v_a IS NOT DISTINCT FROM v_b, 'the two inbox functions disagree';
  RETURN v_a;
END $$;

CREATE FUNCTION pg_temp.mk_chat(p_key text, p_type text, VARIADIC p_who text[]) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_id uuid;
BEGIN
  -- As the server: a signed-in request cannot backdate joined_at.
  PERFORM set_config('request.jwt.claims', '', true);
  INSERT INTO conversation (conversation_type, created_by, created_at)
  VALUES (p_type::conversation_type, pg_temp.f(p_who[1]), now() - interval '10 days') RETURNING id INTO v_id;
  INSERT INTO conversation_participant (conversation_id, player_id, joined_at)
  SELECT v_id, pg_temp.f(w), now() - interval '10 days' FROM unnest(p_who) w;
  INSERT INTO fx VALUES (p_key, v_id);
END $$;

-- ── fixtures ────────────────────────────────────────────────────────────────
-- A drawn tournament of four: a and b meet, c plays elsewhere, org only runs it.
DO $$
DECLARE v_p uuid[]; v_t tournaments; v_ver int; v_tm tournament_matches; v_a uuid; v_b uuid;
BEGIN
  SELECT array_agg(id) INTO v_p FROM (
    SELECT ps.player_id AS id FROM player_sport ps
      JOIN sport s ON s.id = ps.sport_id JOIN profile pr ON pr.id = ps.player_id
     WHERE s.name = 'tennis' AND ps.is_active AND NOT pr.is_demo AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 5) t;
  ASSERT array_length(v_p, 1) = 5, 'need five non-admin tennis players';
  DELETE FROM player_block WHERE player_id = ANY (v_p) OR blocked_player_id = ANY (v_p);
  DELETE FROM player_favorite WHERE player_id = ANY (v_p) OR favorite_player_id = ANY (v_p);
  DELETE FROM conversation_participant WHERE player_id = ANY (v_p);

  INSERT INTO admin (id, role) VALUES (v_p[5], 'support');
  PERFORM pg_temp.as_user(v_p[5]);
  SELECT * INTO v_t FROM tournament_create('Blocks', (SELECT id FROM sport WHERE name = 'tennis'),
    4::smallint, now() + interval '1 day', now() + interval '20 days', p_visibility => 'public');
  DELETE FROM admin WHERE id = v_p[5];
  PERFORM tournament_open_registration(v_t.id, v_t.version);
  FOR i IN 1..4 LOOP
    PERFORM pg_temp.as_user(v_p[i]);
    PERFORM tournament_register(v_t.id, NULL);
  END LOOP;
  PERFORM pg_temp.as_user(v_p[5]);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM tournament_close_registration(v_t.id, v_ver);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM tournament_generate_bracket(v_t.id, v_ver);

  SELECT * INTO v_tm FROM tournament_matches
   WHERE tournament_id = v_t.id AND player1_registration_id IS NOT NULL AND player2_registration_id IS NOT NULL
   ORDER BY id LIMIT 1;
  SELECT user_id INTO v_a FROM tournament_registrations WHERE id = v_tm.player1_registration_id;
  SELECT user_id INTO v_b FROM tournament_registrations WHERE id = v_tm.player2_registration_id;
  INSERT INTO fx VALUES ('a', v_a), ('b', v_b), ('org', v_p[5]), ('tm', v_tm.id), ('t', v_t.id),
    ('c', (SELECT p FROM unnest(v_p[1:4]) p WHERE p NOT IN (v_a, v_b) ORDER BY p LIMIT 1)),
    ('pairing', public.lt_get_or_create_tournament_round_chat_unchecked(v_tm.id)),
    ('event', (SELECT id FROM conversation WHERE tournament_id = v_t.id AND tournament_pool_number IS NULL));
END $$;

SELECT pg_temp.mk_chat('direct', 'direct', 'b', 'a');
SELECT pg_temp.mk_chat('group', 'group_chat', 'c', 'a', 'b');
SELECT pg_temp.mk_chat('game', 'match', 'c', 'a', 'b');
SELECT pg_temp.mk_chat('noisy', 'community', 'c', 'a', 'b');

-- Older history: b wrote in the direct chat, a answered, with a card on top.
INSERT INTO message (id, conversation_id, sender_id, content, created_at)
VALUES ('b10c0000-0000-4000-8000-000000000001', pg_temp.f('direct'), pg_temp.f('b'), 'old from b', now() - interval '3 days'),
       ('b10c0000-0000-4000-8000-000000000002', pg_temp.f('direct'), pg_temp.f('a'), 'old from a', now() - interval '2 days'),
       ('b10c0000-0000-4000-8000-000000000003', pg_temp.f('group'), pg_temp.f('b'), 'group from b', now() - interval '3 days'),
       ('b10c0000-0000-4000-8000-000000000004', pg_temp.f('group'), pg_temp.f('c'), 'group from c', now() - interval '2 days'),
       ('b10c0000-0000-4000-8000-000000000005', pg_temp.f('game'), pg_temp.f('c'), 'game from c', now() - interval '2 days'),
       ('b10c0000-0000-4000-8000-000000000006', pg_temp.f('event'), pg_temp.f('c'), 'event from c', now() - interval '1 minute'),
       ('b10c0000-0000-4000-8000-000000000008', pg_temp.f('direct'), pg_temp.f('b'), 'old from b, to clear', now() - interval '3 days');
INSERT INTO message (id, conversation_id, sender_id, content, message_type, metadata, created_at)
VALUES ('b10c0000-0000-4000-8000-000000000007', pg_temp.f('direct'), pg_temp.f('a'), 'card', 'match_organizer',
        jsonb_build_object('kind', 'match_organizer', 'silent', true, 'options', '[]'::jsonb,
          'participant_ids', jsonb_build_array(pg_temp.f('a'), pg_temp.f('b'))), now() - interval '2 days');
INSERT INTO player_favorite (player_id, favorite_player_id)
VALUES (pg_temp.f('a'), pg_temp.f('b')), (pg_temp.f('b'), pg_temp.f('a')), (pg_temp.f('a'), pg_temp.f('c'));
DELETE FROM notification WHERE user_id IN (SELECT id FROM fx);
UPDATE conversation_participant SET last_read_at = now() - interval '5 days'
 WHERE player_id IN (SELECT id FROM fx);

-- ── before the block, everything is open ────────────────────────────────────
SELECT pg_temp.ck('setup: b writes to a', pg_temp.say('b', 'direct', 'hello') = 'ok:1');
SELECT pg_temp.ck('setup: a is notified', pg_temp.notices('a', 'direct') = 1);
SELECT pg_temp.ck('setup: a has unread in the direct chat', (pg_temp.row('a', 'direct') ->> 'unread_count')::int = 3);
DELETE FROM notification WHERE user_id IN (SELECT id FROM fx);

SELECT pg_temp.ck('setup: a blocks b', pg_temp.try('a', format(
  'INSERT INTO player_block (player_id, blocked_player_id) VALUES (%L, %L)', pg_temp.f('a'), pg_temp.f('b'))) = 'ok:1');

-- ── favourites ──────────────────────────────────────────────────────────────
SELECT pg_temp.ck('favourite: blocking removes it, wherever it is done from', NOT EXISTS (
  SELECT 1 FROM player_favorite WHERE player_id = pg_temp.f('a') AND favorite_player_id = pg_temp.f('b')));
SELECT pg_temp.ck('favourite: a''s other favourites stay', EXISTS (
  SELECT 1 FROM player_favorite WHERE player_id = pg_temp.f('a') AND favorite_player_id = pg_temp.f('c')));
SELECT pg_temp.ck('favourite: b keeps theirs, or they would notice', EXISTS (
  SELECT 1 FROM player_favorite WHERE player_id = pg_temp.f('b') AND favorite_player_id = pg_temp.f('a')));

-- ── direct chat ─────────────────────────────────────────────────────────────
SELECT pg_temp.ck('direct: b cannot write to a', pg_temp.say('b', 'direct', 'let me in') LIKE '42501%');
SELECT pg_temp.ck('direct: a cannot write to b', pg_temp.say('a', 'direct', 'go away') LIKE '42501%');
SELECT pg_temp.ck('direct: the refusal reads like any other',
  pg_temp.say('b', 'direct', 'x') = '42501 new row violates row-level security policy for table "message"');
SELECT pg_temp.ck('direct: b cannot see the block',
  pg_temp.try('b', 'SELECT 1 FROM player_block') = 'ok:0');
SELECT pg_temp.ck('direct: a gets no notice', pg_temp.notices('a', 'direct') = 0);
SELECT pg_temp.ck('direct: nothing left unread from b', (pg_temp.row('a', 'direct') ->> 'unread_count')::int = 0);
SELECT pg_temp.ck('direct: still in a''s inbox', pg_temp.row('a', 'direct') IS NOT NULL);
SELECT pg_temp.ck('direct: a still reads the history', pg_temp.try('a', format(
  'SELECT 1 FROM message WHERE conversation_id = %L AND id::text LIKE ''b10c%%''', pg_temp.f('direct'))) = 'ok:4');
SELECT pg_temp.ck('direct: b still reads the history', pg_temp.try('b', format(
  'SELECT 1 FROM message WHERE conversation_id = %L AND id::text LIKE ''b10c%%''', pg_temp.f('direct'))) = 'ok:4');
SELECT pg_temp.ck('direct: b cannot write by editing an old message', pg_temp.try('b',
  'UPDATE message SET content = ''edited'' WHERE id = ''b10c0000-0000-4000-8000-000000000001''') LIKE '42501%');
SELECT pg_temp.ck('direct: b cannot move a message in from another chat', pg_temp.try('b', format(
  'UPDATE message SET conversation_id = %L WHERE id = ''b10c0000-0000-4000-8000-000000000003''', pg_temp.f('direct'))) LIKE '42501%');
SELECT pg_temp.ck('direct: b can still delete their own message', pg_temp.try('b',
  'UPDATE message SET deleted_at = now(), content = '''' WHERE id = ''b10c0000-0000-4000-8000-000000000008''') = 'ok:1');
SELECT pg_temp.ck('direct: a "deleted" message cannot carry text', pg_temp.try('b',
  'UPDATE message SET deleted_at = now(), content = ''hi'' WHERE id = ''b10c0000-0000-4000-8000-000000000001''') LIKE '42501%');
SELECT pg_temp.ck('direct: b cannot react', pg_temp.try('b', format(
  'INSERT INTO message_reaction (message_id, player_id, emoji) VALUES (''b10c0000-0000-4000-8000-000000000002'', %L, ''🙏'')', pg_temp.f('b'))) LIKE '42501%');
SELECT pg_temp.ck('direct: b cannot vote on an old card', pg_temp.try('b', format(
  'INSERT INTO match_time_vote (message_id, player_id, option_index) VALUES (''b10c0000-0000-4000-8000-000000000007'', %L, 0)', pg_temp.f('b'))) LIKE '42501%');
SELECT pg_temp.ck('direct: b cannot propose a time on an old card', pg_temp.try('b',
  'SELECT match_organizer_add_custom_option(''b10c0000-0000-4000-8000-000000000007'', now() + interval ''2 days'', NULL, ''Call me'')')
  = 'P0001 CARD_NOT_FOUND');
SELECT pg_temp.ck('direct: b cannot turn an old card into a game', pg_temp.try('b', format(
  'SELECT create_casual_match((SELECT id FROM sport WHERE name = ''tennis''), now() + interval ''2 days'', ARRAY[%L, %L]::uuid[], p_source_message_id => ''b10c0000-0000-4000-8000-000000000007'', p_option_index => 0)',
  pg_temp.f('a'), pg_temp.f('b'))) = 'P0001 OPTION_NOT_AGREED');
SELECT pg_temp.ck('direct: and a hears nothing of it', pg_temp.notices('a', 'direct') = 0);
SELECT pg_temp.ck('direct: b cannot turn the chat into a group', pg_temp.try('b', format(
  'UPDATE conversation SET conversation_type = ''group_chat'' WHERE id = %L', pg_temp.f('direct'))) = 'ok:0');
SELECT pg_temp.mk_chat('direct2', 'direct', 'b', 'a');
SELECT pg_temp.ck('direct: a second direct chat is closed too', pg_temp.say('b', 'direct2', 'hi') LIKE '42501%');
SELECT pg_temp.mk_chat('other', 'direct', 'b', 'c');
SELECT pg_temp.ck('direct: b still writes to someone else', pg_temp.say('b', 'other', 'hi') = 'ok:1');

-- ── shared chats: b stays and writes, a hears nothing ───────────────────────
DO $$
DECLARE k text; v jsonb; v_total int; v_chats int; v_c int;
BEGIN
  FOREACH k IN ARRAY ARRAY['group', 'game', 'event'] LOOP
    v_total := pg_temp.total('a'); v_chats := pg_temp.chats('a');
    v_c := COALESCE((pg_temp.row('c', k) ->> 'unread_count')::int, 0);
    PERFORM pg_temp.ck(k || ': b can still write', pg_temp.say('b', k, 'secret from b') = 'ok:1');
    PERFORM pg_temp.ck(k || ': a gets no notice', pg_temp.notices('a', k) = 0);
    PERFORM pg_temp.ck(k || ': c is notified as usual', pg_temp.notices('c', k) = 1);
    PERFORM pg_temp.ck(k || ': a''s unread total does not move', pg_temp.total('a') = v_total AND pg_temp.chats('a') = v_chats);
    PERFORM pg_temp.ck(k || ': c''s unread grows', (pg_temp.row('c', k) ->> 'unread_count')::int = v_c + 1);
    v := pg_temp.row('a', k);
    PERFORM pg_temp.ck(k || ': a''s inbox previews the last visible message', v ->> 'last_message_content' = k || ' from c');
    PERFORM pg_temp.ck(k || ': c''s inbox previews b', pg_temp.row('c', k) ->> 'last_message_content' = 'secret from b');
    PERFORM pg_temp.ck(k || ': the row still reaches a, to show as hidden', pg_temp.try('a', format(
      'SELECT 1 FROM message WHERE conversation_id = %L AND content = ''secret from b''', pg_temp.f(k))) = 'ok:1');
    PERFORM pg_temp.ck(k || ': a can still write', pg_temp.say('a', k, 'from a') = 'ok:1');
    PERFORM pg_temp.ck(k || ': b hears a as before', pg_temp.notices('b', k) = 1
      AND pg_temp.row('b', k) ->> 'last_message_content' = 'from a');
  END LOOP;
END $$;

-- Only the blocked person ever wrote here: the chat stays listed, without their words.
SELECT pg_temp.ck('noisy: b writes', pg_temp.say('b', 'noisy', 'only me here') = 'ok:1');
SELECT pg_temp.ck('noisy: still listed for a, text withheld', pg_temp.row('a', 'noisy') ->> 'last_message_content' = ''
  AND (pg_temp.row('a', 'noisy') -> 'last_message_meta' ->> 'hidden')::boolean
  AND pg_temp.row('a', 'noisy') ->> 'last_message_sender_first_name' IS NULL
  AND (pg_temp.row('a', 'noisy') ->> 'unread_count')::int = 0);

-- ── a drawn game can still be planned ───────────────────────────────────────
DO $$
DECLARE v_card uuid; v_was int;
BEGIN
  PERFORM pg_temp.ck('pairing: b can write', pg_temp.say('b', 'pairing', 'when?') = 'ok:1');
  PERFORM pg_temp.ck('pairing: a can write', pg_temp.say('a', 'pairing', 'saturday') = 'ok:1');
  PERFORM pg_temp.ck('pairing: a gets no notice of b''s text', pg_temp.notices('a', 'pairing') = 0);
  PERFORM pg_temp.ck('pairing: b posts a card of times', pg_temp.try('b', format(
    'INSERT INTO message (conversation_id, sender_id, content, message_type, metadata, created_at) VALUES (%L, %L, ''card from b'', ''match_organizer'', %L, clock_timestamp())',
    pg_temp.f('pairing'), pg_temp.f('b'), jsonb_build_object('kind', 'match_organizer', 'options', '[]'::jsonb,
      'participant_ids', jsonb_build_array(pg_temp.f('a'), pg_temp.f('b'))))) = 'ok:1');
  PERFORM pg_temp.ck('pairing: a is notified of the card', pg_temp.notices('a', 'pairing') = 1);
  SELECT id INTO v_card FROM message WHERE conversation_id = pg_temp.f('pairing') AND content = 'card from b';
  PERFORM pg_temp.ck('pairing: the card counts as unread and previews',
    pg_temp.row('a', 'pairing') ->> 'last_message_content' = 'card from b');
  PERFORM pg_temp.ck('pairing: b proposes a time', pg_temp.try('b', format(
    'SELECT match_organizer_add_custom_option(%L, now() + interval ''2 days'', NULL, ''Parc'')', v_card)) = 'ok:1');
  PERFORM pg_temp.ck('pairing: a is notified of the proposal', pg_temp.notices('a', 'pairing') = 2);
  PERFORM pg_temp.ck('pairing: a votes for it', pg_temp.try('a', format(
    'INSERT INTO match_time_vote (message_id, player_id, option_index) VALUES (%L, %L, 0)', v_card, pg_temp.f('a'))) = 'ok:1');
  PERFORM pg_temp.ck('pairing: and creates the game', pg_temp.try('a', format(
    'SELECT create_casual_match((SELECT id FROM sport WHERE name = ''tennis''), now() + interval ''2 days'', ARRAY[%L, %L]::uuid[], p_source_message_id => %L, p_option_index => 0, p_location_name => ''Parc'')',
    pg_temp.f('a'), pg_temp.f('b'), v_card)) = 'ok:1');
  PERFORM pg_temp.ck('pairing: with both players in', (
    SELECT count(*) FROM match_participant mp JOIN tournament_matches tm ON tm.match_id = mp.match_id
     WHERE tm.id = pg_temp.f('tm') AND mp.status = 'joined') = 2);
END $$;

-- Outside a drawn game, a card from b is a message like any other.
SELECT pg_temp.ck('group: a card from b does not notify a', pg_temp.try('b', format(
  'INSERT INTO message (conversation_id, sender_id, content, message_type, metadata) VALUES (%L, %L, ''c'', ''match_organizer'', ''{}'')',
  pg_temp.f('group'), pg_temp.f('b'))) = 'ok:1' AND pg_temp.notices('a', 'group') = 0);

-- The Rallia account carries planning notices, so blocking it silences nothing.
DO $$
DECLARE v_sys uuid := 'a11a0000-0000-4000-8000-000000000001'; v_was int;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM player WHERE id = v_sys) THEN RETURN; END IF;
  INSERT INTO player_block (player_id, blocked_player_id) VALUES (pg_temp.f('c'), v_sys);
  v_was := pg_temp.notices('c', 'game');
  INSERT INTO message (conversation_id, sender_id, content, created_at)
  VALUES (pg_temp.f('game'), v_sys, 'court booked', clock_timestamp());
  PERFORM pg_temp.ck('system: Rallia''s own messages still arrive', pg_temp.notices('c', 'game') = v_was + 1
    AND pg_temp.row('c', 'game') ->> 'last_message_content' = 'court booked');
END $$;

-- ── unblocking restores it all ──────────────────────────────────────────────
SELECT pg_temp.ck('unblock: a unblocks b', pg_temp.try('a', format(
  'DELETE FROM player_block WHERE blocked_player_id = %L', pg_temp.f('b'))) = 'ok:1');
DELETE FROM notification WHERE user_id IN (SELECT id FROM fx);
SELECT pg_temp.ck('unblock: b writes again', pg_temp.say('b', 'direct', 'thanks') = 'ok:1');
SELECT pg_temp.ck('unblock: a answers', pg_temp.say('a', 'direct', 'ok') = 'ok:1');
SELECT pg_temp.ck('unblock: a is notified again', pg_temp.notices('a', 'direct') = 1);
SELECT pg_temp.ck('unblock: b''s words are back in the inbox',
  pg_temp.row('a', 'noisy') ->> 'last_message_content' = 'only me here');

DO $$
DECLARE r record; v_bad int;
BEGIN
  FOR r IN SELECT * FROM res WHERE NOT ok ORDER BY n LOOP RAISE NOTICE 'FAILED  %', r.name; END LOOP;
  SELECT count(*) INTO v_bad FROM res WHERE NOT ok;
  RAISE NOTICE '% checks, % failed', (SELECT count(*) FROM res), v_bad;
  ASSERT v_bad = 0, v_bad || ' checks failed';
END $$;

ROLLBACK;
