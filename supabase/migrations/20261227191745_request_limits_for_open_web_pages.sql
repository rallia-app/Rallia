-- Counts requests to the website's open routes (donations, address search) per visitor and time window.
CREATE TABLE private.request_count (
  bucket       text        NOT NULL,
  visitor      text        NOT NULL,
  window_start timestamptz NOT NULL,
  used         integer     NOT NULL DEFAULT 1,
  PRIMARY KEY (bucket, visitor, window_start)
);
REVOKE ALL ON private.request_count FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.take_request_slot(p_bucket text, p_visitor text, p_limit integer, p_window_seconds integer)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
AS $$
  -- A refused request writes nothing.
  WITH taken AS (
    INSERT INTO private.request_count AS c (bucket, visitor, window_start)
    SELECT p_bucket, p_visitor,
           to_timestamp(floor(extract(epoch FROM clock_timestamp()) / p_window_seconds) * p_window_seconds)
     WHERE p_limit > 0
    ON CONFLICT (bucket, visitor, window_start) DO UPDATE SET used = c.used + 1 WHERE c.used < p_limit
    RETURNING 1
  )
  SELECT EXISTS (SELECT 1 FROM taken);
$$;
REVOKE ALL ON FUNCTION public.take_request_slot(text, text, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.take_request_slot(text, text, integer, integer) TO service_role;

SELECT cron.schedule('clean-up-request-counts', '40 4 * * *',
  $$DELETE FROM private.request_count WHERE window_start < now() - interval '2 days'$$);
