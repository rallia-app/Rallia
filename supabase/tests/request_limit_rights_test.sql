-- The website counts requests to its open routes; nobody but the server can use or read the counter.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person('player');

SELECT pg_temp.refused(who || ' uses the counter', who, $$SELECT take_request_slot('places', 'v', 5, 600)$$, 'EXISTS (SELECT 1 FROM private.request_count)') FROM unnest(ARRAY['guest','player']) who;
INSERT INTO private.request_count (bucket, visitor, window_start) VALUES ('seen', 'v', now());
SELECT pg_temp.reads(who || ' reads the counter', who, 'SELECT * FROM private.request_count', 0) FROM unnest(ARRAY['guest','player']) who;

-- One long window, so the test never crosses into the next one.
CREATE FUNCTION pg_temp.asks(p_bucket text, p_visitor text, p_limit integer, p_times integer) RETURNS integer LANGUAGE sql AS $$
  SELECT count(*) FILTER (WHERE public.take_request_slot(p_bucket, p_visitor, p_limit, 1000000000))::int FROM generate_series(1, p_times) $$;
CREATE FUNCTION pg_temp.is_equal(p_name text, p_got integer, p_want integer) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_got = p_want THEN RAISE NOTICE 'ok   %', p_name; ELSE RAISE EXCEPTION '%: got %, wanted %', p_name, p_got, p_want; END IF;
END $$;

SELECT pg_temp.is_equal('only the first five of eight requests pass', pg_temp.asks('t', 'a', 5, 8), 5);
SELECT pg_temp.is_equal('still refused afterwards', pg_temp.asks('t', 'a', 5, 1), 0);
SELECT pg_temp.is_equal('refused requests are not written', (SELECT used FROM private.request_count WHERE bucket = 't' AND visitor = 'a'), 5);
SELECT pg_temp.is_equal('another visitor has their own count', pg_temp.asks('t', 'b', 5, 5), 5);
SELECT pg_temp.is_equal('another route has its own count', pg_temp.asks('u', 'a', 5, 5), 5);
SELECT pg_temp.is_equal('a limit of zero lets nothing through', pg_temp.asks('z', 'a', 0, 2), 0);
UPDATE private.request_count SET window_start = window_start - interval '1 day' WHERE bucket = 't' AND visitor = 'a';
SELECT pg_temp.is_equal('a new window starts from zero', pg_temp.asks('t', 'a', 5, 6), 5);

SELECT pg_temp.finish();
ROLLBACK;
