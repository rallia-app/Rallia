-- A player's push address and an organizer's certification note are for the server only.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['player','other']) n;
UPDATE player SET expo_push_token = 'ExponentPushToken[first]', push_notifications_enabled = true, certified_organizer_notes = 'internal note'
 WHERE id = pg_temp.person('player');

CREATE FUNCTION pg_temp.peek(p_table text, p_cols text) RETURNS text LANGUAGE sql AS $$
  SELECT format('DO $q$ BEGIN IF EXISTS (SELECT 1 FROM %s WHERE %s) THEN PERFORM set_config(''test.leak'', ''on'', true); END IF; END $q$', p_table, p_cols) $$;
SELECT pg_temp.refused(who || ' reads a push address', who, pg_temp.peek('player', 'expo_push_token IS NOT NULL'), 'current_setting(''test.leak'', true) = ''on''') FROM unnest(ARRAY['other','guest']) who;
SELECT pg_temp.refused('another player reads the certification note', 'other', pg_temp.peek('player', 'certified_organizer_notes IS NOT NULL'), 'current_setting(''test.leak'', true) = ''on''');
SELECT pg_temp.works('installed apps still read whole player rows', 'other',
  format('DO $q$ BEGIN PERFORM * FROM player WHERE id = %L; IF NOT FOUND THEN RAISE EXCEPTION ''row hidden''; END IF; END $q$', pg_temp.person('player')), 'true')
 WHERE has_column_privilege('authenticated', 'public.player', 'expo_push_token', 'SELECT');


-- The values move to a table only the server reads --------------------------
SELECT to_regclass('public.player_private') IS NOT NULL AS stored \gset
\if :stored
CREATE FUNCTION pg_temp.stored(p_who text, p_what text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM public.player_private WHERE player_id = %L AND %s)', pg_temp.person(p_who), p_what) $$;
SELECT pg_temp.refused(who || ' reads the private table', who, pg_temp.peek('public.player_private', 'true'), 'current_setting(''test.leak'', true) = ''on''') FROM unnest(ARRAY['player','other','guest']) who;
SELECT pg_temp.refused('another player replaces a push address', 'other', format('UPDATE player SET expo_push_token = ''ExponentPushToken[theirs]'' WHERE id = %L', pg_temp.person('player')), pg_temp.stored('player', 'expo_push_token = ''ExponentPushToken[theirs]'''));
SELECT pg_temp.refused('a player writes over their certification note', 'player', format('UPDATE player SET certified_organizer_notes = ''mine'' WHERE id = %L', pg_temp.person('player')), pg_temp.stored('player', 'certified_organizer_notes IS DISTINCT FROM ''internal note'''));
SELECT pg_temp.works('an installed app registers its push address', 'player', format('UPDATE player SET expo_push_token = ''ExponentPushToken[second]'', push_notifications_enabled = true WHERE id = %L', pg_temp.person('player')),
  pg_temp.stored('player', 'expo_push_token = ''ExponentPushToken[second]'' AND certified_organizer_notes = ''internal note''') || format(' AND (SELECT expo_push_token IS NULL AND push_notifications_enabled FROM player WHERE id = %L)', pg_temp.person('player')));
SELECT pg_temp.works('a player turns push off', 'player', format('UPDATE player SET expo_push_token = NULL, push_notifications_enabled = false WHERE id = %L', pg_temp.person('player')), pg_temp.stored('player', 'expo_push_token IS NULL'));
SELECT pg_temp.works('another change leaves the push address alone', 'player', format('UPDATE player SET last_seen_at = now() WHERE id = %L', pg_temp.person('player')), pg_temp.stored('player', 'expo_push_token = ''ExponentPushToken[first]'''));
SELECT pg_temp.works('the server reads the push address', 'server', format('DO $q$ BEGIN PERFORM 1 FROM public.player_private WHERE player_id = %L AND expo_push_token IS NOT NULL; IF NOT FOUND THEN RAISE EXCEPTION ''not found''; END IF; END $q$', pg_temp.person('player')), 'true');
SELECT pg_temp.works('the server clears a dead push address', 'server', 'UPDATE public.player_private SET expo_push_token = NULL WHERE expo_push_token = ''ExponentPushToken[first]''', pg_temp.stored('player', 'expo_push_token IS NULL'));
SELECT pg_temp.works('the server certifies with a note', 'server', format('UPDATE player SET is_certified_organizer = true, certified_organizer_notes = ''seen in person'' WHERE id = %L', pg_temp.person('other')), pg_temp.stored('other', 'certified_organizer_notes = ''seen in person'''));
SELECT pg_temp.works('a new row is stored the same way', 'server', format('DELETE FROM player WHERE id = %1$L; INSERT INTO player (id, expo_push_token) VALUES (%1$L, ''ExponentPushToken[new]'')', pg_temp.person('other')),
  pg_temp.stored('other', 'expo_push_token = ''ExponentPushToken[new]''') || format(' AND (SELECT expo_push_token IS NULL FROM player WHERE id = %L)', pg_temp.person('other')));
SELECT pg_temp.works('erasing an account erases them', 'server', format('SELECT public.anonymize_account(%L)', pg_temp.person('player')), pg_temp.stored('player', 'expo_push_token IS NULL AND certified_organizer_notes IS NULL'),
  format('INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id) VALUES ((enum_range(NULL::audit_scope))[1], gen_random_uuid(), ''test'', %L)', pg_temp.person('player')));
\endif

SELECT pg_temp.finish();
ROLLBACK;
