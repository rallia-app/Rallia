-- The address on a profile is always the one used to sign in.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['player','moved']) n;
UPDATE auth.users SET email = 'new.address@example.test' WHERE id = pg_temp.person('moved');
CREATE FUNCTION pg_temp.has(p_who text, p_email text) RETURNS text LANGUAGE sql AS $$ SELECT format('EXISTS (SELECT 1 FROM profile WHERE id = %L AND email = %L)', pg_temp.person(p_who), p_email) $$;
CREATE FUNCTION pg_temp.own(p_who text) RETURNS text LANGUAGE sql STABLE AS $$ SELECT email::text FROM auth.users WHERE id = pg_temp.person(p_who) $$;

SELECT pg_temp.refused('a player puts another address on their profile', 'player', format('UPDATE profile SET email = %L WHERE id = %L', e, pg_temp.person('player')), pg_temp.has('player', e)) FROM unnest(ARRAY['someone.else@example.test','new.address@example.test']) e;
SELECT pg_temp.refused('a player without a profile creates it with another address', 'player',
  format('INSERT INTO profile (id, email, first_name) VALUES (%L, ''someone.else@example.test'', ''x'')', pg_temp.person('player')), pg_temp.has('player', 'someone.else@example.test'),
  format('SET LOCAL session_replication_role = replica; DELETE FROM profile WHERE id = %L; SET LOCAL session_replication_role = origin', pg_temp.person('player')));
SELECT pg_temp.works('a player without a profile creates it', 'player',
  format('INSERT INTO profile (id, email, first_name) VALUES (%L, %L, ''x'')', pg_temp.person('player'), pg_temp.own('player')), pg_temp.has('player', pg_temp.own('player')),
  format('SET LOCAL session_replication_role = replica; DELETE FROM profile WHERE id = %L; SET LOCAL session_replication_role = origin', pg_temp.person('player')));
SELECT pg_temp.works('a player saves their profile as the app does', 'player', format('UPDATE profile SET email = %L, first_name = ''New'' WHERE id = %L', pg_temp.own('player'), pg_temp.person('player')),
  pg_temp.has('player', pg_temp.own('player')) || ' AND EXISTS (SELECT 1 FROM profile WHERE first_name = ''New'')');
SELECT pg_temp.works('a player whose sign-in address changed saves their profile', 'moved', format('UPDATE profile SET email = ''new.address@example.test'' WHERE id = %L', pg_temp.person('moved')), pg_temp.has('moved', 'new.address@example.test'));
SELECT pg_temp.works('a player edits something else', 'moved', format('UPDATE profile SET first_name = ''New'' WHERE id = %L', pg_temp.person('moved')), 'EXISTS (SELECT 1 FROM profile WHERE first_name = ''New'')');
SELECT pg_temp.works('the server writes an address', 'server', format('UPDATE profile SET email = ''anon@example.test'' WHERE id = %L', pg_temp.person('player')), pg_temp.has('player', 'anon@example.test'));

SELECT pg_temp.finish();
ROLLBACK;
