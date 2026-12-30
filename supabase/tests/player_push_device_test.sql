-- Several phones per account, one account per phone, and a phone goes with its sign-in.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['ann','ben','boss']) n;
INSERT INTO public.admin (id, role) SELECT pg_temp.person('boss'), 'support';

CREATE TEMP TABLE sign_in (name text PRIMARY KEY, person text, id uuid DEFAULT gen_random_uuid());
INSERT INTO sign_in (name, person) VALUES ('ann phone','ann'), ('ann tablet','ann'), ('ann web','ann'), ('ben phone','ben'), ('boss phone','boss');
INSERT INTO auth.sessions (id, user_id, created_at, updated_at) SELECT id, pg_temp.person(person), now(), now() FROM sign_in;

-- What apps send, from one of these sign-ins.
CREATE FUNCTION pg_temp.app(p_sign_in text, p_set text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE s record;
BEGIN
  SELECT i.id, pg_temp.person(i.person) AS uid INTO s FROM sign_in i WHERE i.name = p_sign_in;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', s.uid, 'role', 'authenticated', 'session_id', s.id)::text, true);
  SET LOCAL ROLE authenticated;
  EXECUTE format('UPDATE public.player SET %s WHERE id = %L', p_set, s.uid);
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
END $$;
CREATE FUNCTION pg_temp.register(p_sign_in text, p_token text) RETURNS void LANGUAGE sql AS
$$ SELECT pg_temp.app(p_sign_in, format('expo_push_token = %L, push_notifications_enabled = true', p_token)) $$;
CREATE FUNCTION pg_temp.sign_out(p_sign_in text) RETURNS void LANGUAGE sql AS
$$ SELECT pg_temp.app(p_sign_in, 'expo_push_token = NULL, push_notifications_enabled = false') $$;
CREATE FUNCTION pg_temp.phones(p_who text, p_tokens text[]) RETURNS text LANGUAGE sql AS $$
  SELECT format('(SELECT COALESCE(array_agg(push_token ORDER BY push_token), ''{}'') = %L::text[] FROM public.player_push_device WHERE player_id = %L)',
                p_tokens, pg_temp.person(p_who)) $$;
CREATE FUNCTION pg_temp.push_on(p_who text, p_on boolean) RETURNS text LANGUAGE sql AS
$$ SELECT format('(SELECT push_notifications_enabled = %L FROM public.player WHERE id = %L)', p_on, pg_temp.person(p_who)) $$;

-- p_steps runs as setup, then p_state is looked at.
CREATE FUNCTION pg_temp.after(p_name text, p_steps text, p_state text) RETURNS void LANGUAGE sql AS
$$ SELECT pg_temp.works(p_name, 'server', 'SELECT 1', p_state, 'DO $q$ BEGIN ' || p_steps || ' END $q$') $$;

SELECT pg_temp.after('a phone and a tablet are both kept',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2');$$, pg_temp.phones('ann','{A1,A2}'));
SELECT pg_temp.after('opening the app again changes nothing',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann phone','A1');$$, pg_temp.phones('ann','{A1}'));
SELECT pg_temp.after('a new address of the same phone replaces the old one',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2'); PERFORM pg_temp.register('ann phone','A3');$$, pg_temp.phones('ann','{A2,A3}'));
SELECT pg_temp.after('signing out silences only that phone',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2'); PERFORM pg_temp.sign_out('ann phone');$$,
  pg_temp.phones('ann','{A2}') || ' AND ' || pg_temp.push_on('ann', true));
SELECT pg_temp.after('signing out of the last phone turns push off',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.sign_out('ann phone');$$,
  pg_temp.phones('ann','{}') || ' AND ' || pg_temp.push_on('ann', false));
SELECT pg_temp.after('a phone taken over leaves the first account',
  $$PERFORM pg_temp.register('ann phone','S'); PERFORM pg_temp.register('ben phone','S');$$,
  pg_temp.phones('ann','{}') || ' AND ' || pg_temp.phones('ben','{S}'));
SELECT pg_temp.after('signing out does not touch a phone someone else has now',
  $$PERFORM pg_temp.register('ann phone','S'); PERFORM pg_temp.register('ben phone','S'); PERFORM pg_temp.sign_out('ann phone');$$, pg_temp.phones('ben','{S}'));
SELECT pg_temp.after('a sign-in that ends takes its phone with it',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2'); DELETE FROM auth.sessions WHERE id = (SELECT id FROM sign_in WHERE name = 'ann phone');$$,
  pg_temp.phones('ann','{A2}'));
SELECT pg_temp.after('an ended sign-in cannot register again, and is not refused',
  $$DELETE FROM auth.sessions WHERE id = (SELECT id FROM sign_in WHERE name = 'ann phone'); PERFORM pg_temp.register('ann phone','A1');$$, pg_temp.phones('ann','{}'));

-- Phones saved before this table have no sign-in.
SELECT pg_temp.after('a phone saved before keeps getting pushes, then is taken over by its sign-in',
  $$UPDATE public.player SET expo_push_token = 'A1' WHERE id = pg_temp.person('ann'); PERFORM pg_temp.register('ann phone','A1');$$,
  pg_temp.phones('ann','{A1}') || ' AND EXISTS (SELECT 1 FROM public.player_push_device WHERE push_token = ''A1'' AND session_id IS NOT NULL)');
SELECT pg_temp.after('a phone saved before can still sign out',
  $$UPDATE public.player SET expo_push_token = 'A1' WHERE id = pg_temp.person('ann'); PERFORM pg_temp.sign_out('ann phone');$$, pg_temp.phones('ann','{}'));
SELECT pg_temp.after('signing out of a known phone keeps one saved before',
  $$UPDATE public.player SET expo_push_token = 'A1' WHERE id = pg_temp.person('ann'); PERFORM pg_temp.register('ann tablet','A2'); PERFORM pg_temp.sign_out('ann tablet');$$, pg_temp.phones('ann','{A1}'));

-- The server clears an account: suspension, deletion.
SELECT pg_temp.after('the server clears every phone',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2'); UPDATE public.player SET expo_push_token = NULL WHERE id = pg_temp.person('ann');$$, pg_temp.phones('ann','{}'));
SELECT pg_temp.after('deleting an account removes every phone',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2'); DELETE FROM auth.users WHERE id = pg_temp.person('ann');$$,
  $$NOT EXISTS (SELECT 1 FROM public.player_push_device WHERE push_token IN ('A1','A2'))$$);
SELECT pg_temp.after('erasing an account with history removes every phone',
  $$PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2');
    INSERT INTO public.leagues_tournaments_audit (scope, entity_id, action, actor_id) VALUES ((enum_range(NULL::public.audit_scope))[1], gen_random_uuid(), 'test', pg_temp.person('ann'));
    PERFORM public.anonymize_account(pg_temp.person('ann'));$$, pg_temp.phones('ann','{}'));

-- Admin alerts go to the same phones.
CREATE FUNCTION pg_temp.alerts(p_on boolean) RETURNS text LANGUAGE sql AS
$$ SELECT format('(SELECT is_active = %L FROM public.admin_device WHERE push_token = ''B'')', p_on) $$;
SELECT pg_temp.after(name, $$PERFORM pg_temp.register('boss phone','B'); INSERT INTO public.admin_device (admin_id, push_token, platform) VALUES (pg_temp.person('boss'), 'B', 'ios'); $$ || step, pg_temp.alerts(kept))
  FROM (VALUES ('an admin phone keeps its alerts', $$PERFORM pg_temp.register('boss phone','B');$$, true),
               ('they stop at sign-out', $$PERFORM pg_temp.sign_out('boss phone');$$, false),
               ('they stop when the sign-in ends', $$DELETE FROM auth.sessions WHERE id = (SELECT id FROM sign_in WHERE name = 'boss phone');$$, false),
               ('they stop when someone else takes the phone', $$PERFORM pg_temp.register('ben phone','B');$$, false),
               ('they stop when the phone lets go', $$PERFORM public.release_push_token('B');$$, false)) v(name, step, kept);

-- Who can do what.
SELECT pg_temp.works('a phone without a sign-in lets go of its account', 'guest', 'SELECT public.release_push_token(''A1'')', pg_temp.phones('ann','{A2}'),
  $s$DO $q$ BEGIN PERFORM pg_temp.register('ann phone','A1'); PERFORM pg_temp.register('ann tablet','A2'); END $q$ $s$);
SELECT pg_temp.refused(who || ' reads the phones', who, 'DO $q$ BEGIN IF EXISTS (SELECT 1 FROM public.player_push_device) THEN PERFORM set_config(''test.leak'', ''on'', true); END IF; END $q$',
  'current_setting(''test.leak'', true) = ''on''', $s$DO $q$ BEGIN PERFORM pg_temp.register('ann phone','A1'); END $q$ $s$) FROM unnest(ARRAY['ann','ben','guest']) who;
SELECT pg_temp.refused('a player registers a phone for someone else', 'ben', format('UPDATE public.player SET expo_push_token = ''X'' WHERE id = %L', pg_temp.person('ann')),
  $$EXISTS (SELECT 1 FROM public.player_push_device WHERE push_token = 'X')$$);

SELECT pg_temp.finish();
ROLLBACK;
