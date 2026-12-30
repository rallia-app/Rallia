-- The files of a deleted account are erased after the account, by the server,
-- and tried again every hour until none is left. The website and the app only
-- close the account: both get the same result.

CREATE TABLE private.account_cleanup (
  user_id         uuid PRIMARY KEY REFERENCES public.profile(id) ON DELETE CASCADE,
  requested_at    timestamptz NOT NULL DEFAULT now(),
  attempts        integer NOT NULL DEFAULT 0,
  last_attempt_at timestamptz,
  last_error      text,
  done_at         timestamptz
);
CREATE INDEX account_cleanup_pending_idx ON private.account_cleanup (requested_at) WHERE done_at IS NULL;
ALTER TABLE private.account_cleanup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.account_cleanup FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON TABLE private.account_cleanup IS 'Deleted accounts whose files still have to be erased.';

-- Asks the server to erase what is pending. Sent once the transaction is saved.
CREATE FUNCTION private.request_account_cleanup()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_url text;
  v_key text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM private.account_cleanup WHERE done_at IS NULL) THEN
    RETURN;
  END IF;
  SELECT decrypted_secret INTO v_url FROM vault.decrypted_secrets WHERE name = 'supabase_functions_url' LIMIT 1;
  SELECT decrypted_secret INTO v_key FROM vault.decrypted_secrets WHERE name = 'service_role_key' LIMIT 1;
  IF v_url IS NULL OR v_key IS NULL THEN
    RAISE WARNING '[request_account_cleanup] vault secrets missing';
    RETURN;
  END IF;
  PERFORM net.http_post(
    url := v_url || '/functions/v1/clean-deleted-accounts',
    body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', v_key),
    timeout_milliseconds := 60000
  );
END;
$function$;
REVOKE ALL ON FUNCTION private.request_account_cleanup() FROM PUBLIC;

-- Least tried first, so that one account that keeps failing does not hold the others.
CREATE FUNCTION public.pending_account_cleanups(p_limit integer DEFAULT 20)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT user_id FROM private.account_cleanup
   WHERE done_at IS NULL ORDER BY attempts, requested_at LIMIT p_limit;
$function$;
REVOKE ALL ON FUNCTION public.pending_account_cleanups(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.pending_account_cleanups(integer) TO service_role;

-- Files are stored under a folder named after the person, in every bucket but the clubs' ones.
CREATE FUNCTION public.deleted_account_files(p_user_id uuid, p_limit integer DEFAULT 500)
 RETURNS TABLE(bucket_id text, name text)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT o.bucket_id, o.name
    FROM storage.objects o
   WHERE o.name OPERATOR(pg_catalog.~>=~) (p_user_id::text || '/')
     AND o.name OPERATOR(pg_catalog.~<~) (p_user_id::text || '0')
     AND o.bucket_id NOT IN ('facility-images', 'facility-files')
     AND EXISTS (SELECT 1 FROM public.profile p WHERE p.id = p_user_id AND p.account_status = 'deleted')
   ORDER BY o.bucket_id, o.name
   LIMIT p_limit;
$function$;
REVOKE ALL ON FUNCTION public.deleted_account_files(uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deleted_account_files(uuid, integer) TO service_role;

-- True when nothing is left; otherwise the account stays pending.
CREATE FUNCTION public.record_account_cleanup(p_user_id uuid, p_error text DEFAULT NULL)
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  UPDATE private.account_cleanup SET
    attempts = attempts + 1,
    last_attempt_at = now(),
    last_error = left(p_error, 500),
    done_at = CASE WHEN p_error IS NULL
                    AND NOT EXISTS (SELECT 1 FROM public.deleted_account_files(p_user_id, 1)) THEN now() END
  WHERE user_id = p_user_id AND done_at IS NULL
  RETURNING done_at IS NOT NULL;
$function$;
REVOKE ALL ON FUNCTION public.record_account_cleanup(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_account_cleanup(uuid, text) TO service_role;

CREATE OR REPLACE FUNCTION public.anonymize_account(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
  v_games  record;
BEGIN
  SELECT account_status::text INTO v_status FROM public.profile WHERE id = p_user_id FOR UPDATE;
  IF v_status = 'deleted' THEN
    RETURN jsonb_build_object('ok', true, 'mode', 'anonymized', 'already', true);
  END IF;
  IF public.account_deletion_blockers(p_user_id) ->> 'mode' IS DISTINCT FROM 'anonymize' THEN
    RAISE EXCEPTION 'account % is in an active event', p_user_id USING ERRCODE = 'P0001';
  END IF;

  PERFORM private.close_account(p_user_id);
  -- After the name is gone, so that no new notice carries it.
  SELECT * INTO v_games FROM private.clear_upcoming_quick_games(p_user_id);
  PERFORM private.leave_all_networks(p_user_id);
  PERFORM private.erase_account_records(p_user_id);
  INSERT INTO private.account_cleanup (user_id) VALUES (p_user_id) ON CONFLICT (user_id) DO NOTHING;
  PERFORM private.request_account_cleanup();

  RETURN jsonb_build_object('ok', true, 'mode', 'anonymized',
                            'games_cancelled', v_games.cancelled, 'games_left', v_games.left_games);
END;
$function$;

SELECT cron.schedule('clean-deleted-accounts', '20 * * * *', 'SELECT private.request_account_cleanup();');

-- Accounts already closed left files behind.
INSERT INTO private.account_cleanup (user_id)
SELECT id FROM public.profile WHERE account_status = 'deleted' ON CONFLICT (user_id) DO NOTHING;
