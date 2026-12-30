-- The deletion itself: what will happen is shown first with a token, then the
-- person confirms that exact result. A confirmed deletion that has to wait, or
-- fails, is tried again every five minutes and nothing is left half done.

-- ---------------------------------------------------------------- what an organizer is still owed
CREATE FUNCTION private.lt_organizer_owed(p_organizer_id uuid)
 RETURNS TABLE(currency text, cents bigint, entries integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT p.currency::text, sum(public.lt_unpaid_share_cents(p))::bigint, count(*)::integer
    FROM public.lt_registration_payment p
    LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
    LEFT JOIN public.tournaments t ON t.id = r.tournament_id
    LEFT JOIN public.season_members m ON m.id = p.season_user_id
    LEFT JOIN public.seasons s ON s.id = p.season_id
   WHERE p.organizer_id = p_organizer_id
     AND public.lt_unpaid_share_cents(p) > 0
     -- Going back to the player instead.
     AND COALESCE(t.status::text, s.status::text) <> 'cancelled' AND t.cancelled_at IS NULL
     AND NOT (COALESCE(r.status::text, m.status::text) = 'disqualified' AND r.forfeited_at IS NULL)
     AND private.lt_refund_granted_cents(p) = 0
   GROUP BY p.currency;
$function$;
REVOKE ALL ON FUNCTION private.lt_organizer_owed(uuid) FROM PUBLIC;

-- Entries can be sold before the bank details are complete: both are needed to be paid.
CREATE FUNCTION private.lt_payout_ready(p_organizer_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.player_stripe_account a
                  WHERE a.player_id = p_organizer_id AND a.onboarding_completed AND a.payouts_enabled);
$function$;
REVOKE ALL ON FUNCTION private.lt_payout_ready(uuid) FROM PUBLIC;

-- ---------------------------------------------------------------- a suspended person does not come back
-- Only a fingerprint made with a secret key is kept: without the key, it cannot
-- be turned back into an address or compared with a list of addresses.
CREATE TABLE private.blocked_signup (
  fingerprint   bytea PRIMARY KEY,
  blocked_until timestamptz
);
ALTER TABLE private.blocked_signup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.blocked_signup FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON TABLE private.blocked_signup IS 'Fingerprints of the e-mail addresses of suspended people whose account was deleted. No end date: suspended for good.';

SELECT vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'blocked_signup_key',
                           'Key of the fingerprints in private.blocked_signup. Changing it lets everyone back in.')
 WHERE NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'blocked_signup_key');

CREATE FUNCTION private.email_fingerprint(p_email text)
 RETURNS bytea
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE
  v_email  text := lower(btrim(p_email));
  v_name   text := split_part(v_email, '@', 1);
  v_domain text := split_part(v_email, '@', 2);
  v_key    text;
BEGIN
  -- Gmail delivers all of these to the same box.
  IF v_domain IN ('gmail.com', 'googlemail.com') THEN
    v_email := replace(split_part(v_name, '+', 1), '.', '') || '@gmail.com';
  END IF;
  SELECT decrypted_secret INTO v_key FROM vault.decrypted_secrets WHERE name = 'blocked_signup_key' LIMIT 1;
  RETURN extensions.hmac(v_email, v_key, 'sha256');
END;
$function$;
REVOKE ALL ON FUNCTION private.email_fingerprint(text) FROM PUBLIC;

-- Runs before the account is closed, while the addresses are still there. The
-- one given by Google or Apple can differ from the one of the account.
CREATE FUNCTION private.block_signup_if_suspended(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_until timestamptz;
BEGIN
  SELECT max(COALESCE(b.expires_at, 'infinity')) INTO v_until
    FROM public.player_ban b
   WHERE b.player_id = p_user_id AND b.is_active AND b.enforced
     AND (b.expires_at IS NULL OR b.expires_at > now());
  IF v_until IS NULL THEN RETURN; END IF;

  INSERT INTO private.blocked_signup (fingerprint, blocked_until)
  SELECT DISTINCT private.email_fingerprint(e), NULLIF(v_until, 'infinity')
    FROM (SELECT u.email::text AS e FROM auth.users u WHERE u.id = p_user_id
          UNION SELECT p.email FROM public.profile p WHERE p.id = p_user_id
          UNION SELECT i.identity_data ->> 'email' FROM auth.identities i WHERE i.user_id = p_user_id) a
   WHERE e LIKE '%@%'
  ON CONFLICT (fingerprint) DO UPDATE SET blocked_until =
    CASE WHEN blocked_signup.blocked_until IS NULL OR excluded.blocked_until IS NULL THEN NULL
         ELSE GREATEST(blocked_signup.blocked_until, excluded.blocked_until) END;
END;
$function$;
REVOKE ALL ON FUNCTION private.block_signup_if_suspended(uuid) FROM PUBLIC;

-- Code, Google and Apple sign-ups all create this row.
CREATE FUNCTION private.refuse_blocked_signup()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF EXISTS (SELECT 1 FROM private.blocked_signup)
     AND EXISTS (SELECT 1 FROM private.blocked_signup b
                  WHERE b.fingerprint = private.email_fingerprint(NEW.email)
                    AND (b.blocked_until IS NULL OR b.blocked_until > now())) THEN
    -- PT403: the sign-in server passes this message on, where any other code reads as a server fault.
    RAISE EXCEPTION USING ERRCODE = 'PT403', MESSAGE = 'SIGNUP_BLOCKED';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION private.refuse_blocked_signup() FROM PUBLIC;
CREATE TRIGGER refuse_blocked_signup
  BEFORE INSERT OR UPDATE OF email ON auth.users
  FOR EACH ROW WHEN (NEW.email IS NOT NULL AND NEW.email NOT LIKE 'deleted-%@deleted.invalid')
  EXECUTE FUNCTION private.refuse_blocked_signup();

-- For a suspension given by mistake: the address is typed again, never listed.
CREATE FUNCTION public.admin_unblock_signup(p_email text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM private.assert_admin();
  DELETE FROM private.blocked_signup WHERE fingerprint = private.email_fingerprint(p_email);
  RETURN FOUND;
END;
$function$;
REVOKE ALL ON FUNCTION public.admin_unblock_signup(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_unblock_signup(text) TO authenticated;

-- ---------------------------------------------------------------- what will happen
-- Does it for real, reads the result, and undoes everything: the amounts shown
-- are the ones of the deletion itself. The token stands for this exact answer.
CREATE FUNCTION public.account_deletion_plan(p_user_id uuid DEFAULT auth.uid())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_plan   jsonb;
  v_events jsonb;
  v_credit integer;
BEGIN
  IF p_user_id IS NULL OR (auth.uid() IS NOT NULL AND auth.uid() <> p_user_id) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'FORBIDDEN';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('account_deletion'));
  v_credit := public.player_credit_available_cents(p_user_id);
  BEGIN
    v_events := private.leave_active_events(p_user_id);
    v_plan := jsonb_build_object(
      'events', v_events,
      -- Counted in: credit a refund would have given back.
      'credit_cents', v_credit + COALESCE((SELECT sum((e ->> 'credit_cents')::bigint) FROM jsonb_array_elements(v_events) e
                                            WHERE e ->> 'action' = 'leave' AND NOT (e ->> 'to_partner')::boolean), 0),
      'owed', COALESCE((SELECT jsonb_agg(jsonb_build_object('cents', o.cents, 'currency', o.currency) ORDER BY o.currency)
                          FROM private.lt_organizer_owed(p_user_id) o), '[]'),
      'payout_ready', private.lt_payout_ready(p_user_id),
      'payment_in_progress', EXISTS (SELECT 1 FROM private.payments_in_progress(p_user_id)));
    RAISE EXCEPTION USING ERRCODE = 'RL001', MESSAGE = 'undo';
  EXCEPTION WHEN SQLSTATE 'RL001' THEN
    NULL;
  END;

  RETURN v_plan || jsonb_build_object('token', md5(v_plan::text));
END;
$function$;
REVOKE ALL ON FUNCTION public.account_deletion_plan(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.account_deletion_plan(uuid) TO authenticated, service_role;

-- ---------------------------------------------------------------- doing it
CREATE FUNCTION private.run_account_deletion(p_user_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  PERFORM 1 FROM public.profile WHERE id = p_user_id FOR UPDATE;

  -- The reaper asks Stripe within five minutes: paid, or cancelled there.
  UPDATE public.lt_registration_payment SET expires_at = now()
   WHERE id IN (SELECT private.payments_in_progress(p_user_id)) AND (expires_at IS NULL OR expires_at > now());
  IF EXISTS (SELECT 1 FROM private.payments_in_progress(p_user_id)) THEN
    RETURN false;
  END IF;

  PERFORM private.leave_active_events(p_user_id);
  PERFORM private.block_signup_if_suspended(p_user_id);
  PERFORM public.anonymize_account(p_user_id);
  DELETE FROM private.account_deletion_request WHERE user_id = p_user_id;
  RETURN true;
END;
$function$;
REVOKE ALL ON FUNCTION private.run_account_deletion(uuid) FROM PUBLIC;

-- An attempt that fails is undone whole and noted, never lost.
CREATE FUNCTION private.try_account_deletion(p_user_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_done  boolean := false;
  v_error text;
BEGIN
  BEGIN
    v_done := private.run_account_deletion(p_user_id);
  EXCEPTION WHEN OTHERS THEN
    v_error := SQLERRM;
    RAISE WARNING '[account deletion] % : %', p_user_id, v_error;
  END;
  UPDATE private.account_deletion_request
     SET attempts = attempts + 1, last_attempt_at = now(), last_error = left(v_error, 500)
   WHERE user_id = p_user_id;
  RETURN v_done;
END;
$function$;
REVOKE ALL ON FUNCTION private.try_account_deletion(uuid) FROM PUBLIC;

-- result: 'deleted'; 'pending', accepted and finished by the server; 'confirm',
-- nothing done because this result was never shown to the person.
CREATE FUNCTION public.request_account_deletion(p_user_id uuid, p_token text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_status text;
  v_plan   jsonb;
  v_shown  boolean;
BEGIN
  -- One deletion at a time: two co-organizers of each other's event would wait on each other.
  PERFORM pg_advisory_xact_lock(hashtext('account_deletion'));
  SELECT account_status::text INTO v_status FROM public.profile WHERE id = p_user_id FOR UPDATE;
  IF v_status IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'P0002', MESSAGE = 'ACCOUNT_NOT_FOUND';
  ELSIF v_status = 'deleted' THEN
    RETURN jsonb_build_object('result', 'deleted');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM private.account_deletion_request WHERE user_id = p_user_id) THEN
    v_plan := public.account_deletion_plan(p_user_id);
    -- Without a token (app versions before this one): only what needs no warning about events.
    v_shown := COALESCE(p_token = v_plan ->> 'token',
                        v_plan -> 'events' = '[]' AND NOT (v_plan ->> 'payment_in_progress')::boolean);
    IF NOT v_shown THEN
      RETURN jsonb_build_object('result', 'confirm', 'plan', v_plan);
    END IF;
    INSERT INTO private.account_deletion_request (user_id) VALUES (p_user_id);
  END IF;

  RETURN jsonb_build_object('result', CASE WHEN private.try_account_deletion(p_user_id) THEN 'deleted' ELSE 'pending' END);
END;
$function$;
REVOKE ALL ON FUNCTION public.request_account_deletion(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.request_account_deletion(uuid, text) TO service_role;

CREATE FUNCTION private.finish_account_deletions()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_user uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('account_deletion'));
  FOR v_user IN SELECT user_id FROM private.account_deletion_request ORDER BY attempts, requested_at LIMIT 20 LOOP
    PERFORM private.try_account_deletion(v_user);
  END LOOP;
  DELETE FROM private.blocked_signup WHERE blocked_until < now();
END;
$function$;
REVOKE ALL ON FUNCTION private.finish_account_deletions() FROM PUBLIC;
SELECT cron.schedule('finish-account-deletions', '3-59/5 * * * *', 'SELECT private.finish_account_deletions();');

-- Same as before, plus the account whose deletion is confirmed and still waiting.
CREATE OR REPLACE FUNCTION public.refuse_suspended_accounts()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RETURN;
  END IF;

  -- A sign-in stays readable for up to an hour after the account is closed.
  IF EXISTS (SELECT 1 FROM public.profile p WHERE p.id = v_uid AND p.account_status = 'deleted')
     OR EXISTS (SELECT 1 FROM private.account_deletion_request q WHERE q.user_id = v_uid) THEN
    RAISE SQLSTATE 'PGRST' USING
      MESSAGE = json_build_object(
        'code', 'ACCOUNT_DELETED',
        'message', 'This account has been deleted',
        'details', NULL, 'hint', NULL)::text,
      DETAIL = json_build_object('status', 401, 'headers', json_build_object())::text;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.player_ban b
     WHERE b.player_id = v_uid AND b.is_active AND b.enforced
       AND (b.expires_at IS NULL OR b.expires_at > now())
  ) THEN
    RETURN;
  END IF;

  -- The app still has to be able to show the reason.
  IF current_setting('request.path', true) = '/rpc/get_my_suspension' THEN
    RETURN;
  END IF;

  RAISE SQLSTATE 'PGRST' USING
    MESSAGE = json_build_object(
      'code', 'ACCOUNT_SUSPENDED',
      'message', 'ACCOUNT_SUSPENDED',
      'details', NULL, 'hint', NULL)::text,
    DETAIL = json_build_object('status', 403, 'headers', json_build_object())::text;
END;
$function$;

-- ---------------------------------------------------------------- the team sees what is left
-- Same as 20261227235708, plus the last two alerts.
CREATE OR REPLACE FUNCTION public.lt_money_watchlist()
 RETURNS TABLE(key text, kind text, title text, detail text, remind boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH unpaid AS (
        SELECT p.*, public.lt_unpaid_share_cents(p) AS share_cents
          FROM lt_registration_payment p
         WHERE public.lt_unpaid_share_cents(p) > 0
    )
    SELECT 'payout_blocked:' || c.event_id || ':' || c.organizer_onboarded,
           'payout_blocked',
           'Organizer not paid for more than 3 days: ' || c.event_name,
           format('Entries: %s. Total: %s %s, due since %s. ',
                  count(*), to_char(sum(c.organizer_amount_cents) / 100.0, 'FM999999990.00'),
                  c.currency, to_char(min(c.due_at), 'YYYY-MM-DD'))
           || CASE WHEN c.organizer_onboarded
                   THEN 'The payout has not gone through yet. Check the organizer''s balance in Stripe.'
                   ELSE 'The organizer''s payment account is not complete. Ask them to finish it in the app.'
              END,
           true
      FROM lt_release_candidates() c
      JOIN lt_registration_payment d ON d.id = c.payment_id
     WHERE c.due_at < now() - interval '3 days'
       -- Held on purpose: the dispute has its own alert.
       AND d.dispute_status IS DISTINCT FROM 'open'
       -- Nobody left to ask: see the deleted organizers below.
       AND (private.lt_payout_ready(c.organizer_id)
            OR NOT EXISTS (SELECT 1 FROM profile o WHERE o.id = c.organizer_id AND o.account_status = 'deleted'))
     GROUP BY c.event_id, c.event_name, c.organizer_onboarded, c.currency
    UNION ALL
    SELECT 'event_not_closed:' || t.id, 'event_not_closed',
           CASE WHEN t.status = 'archived' THEN 'Tournament archived with unpaid money: '
                ELSE 'Tournament over but never completed: ' END || t.name,
           format('Entries: %s. Total: %s %s, waiting for the organizer. Planned end: %s. '
                  || CASE WHEN t.status = 'archived' THEN 'Unarchive the tournament to release it.'
                          ELSE 'They are paid only once the tournament is completed.' END,
                  count(*), to_char(sum(u.share_cents) / 100.0, 'FM999999990.00'), u.currency,
                  to_char(t.end_date, 'YYYY-MM-DD')),
           true
      FROM unpaid u
      JOIN tournament_registrations r ON r.id = u.tournament_registration_id
      JOIN tournaments t ON t.id = r.tournament_id
     WHERE t.end_date < now() - interval '7 days'
       AND (t.status IN ('registration_open', 'registration_closed', 'in_progress')
            OR (t.status = 'archived' AND t.cancelled_at IS NULL))
     GROUP BY t.id, t.name, t.status, t.end_date, u.currency
    UNION ALL
    SELECT 'event_not_closed:' || s.id, 'event_not_closed',
           'League season over but never closed: ' || l.name || ' · ' || s.name,
           format('Entries: %s. Total: %s %s, waiting for the organizer. Planned end: %s. They are paid only once the season is closed.',
                  count(*), to_char(sum(u.share_cents) / 100.0, 'FM999999990.00'), u.currency,
                  to_char(s.end_date, 'YYYY-MM-DD')),
           true
      FROM unpaid u
      JOIN seasons s ON s.id = u.season_id
      JOIN leagues l ON l.id = s.league_id
     WHERE s.status = 'open' AND s.end_date < current_date - 7
     GROUP BY s.id, s.name, l.name, s.end_date, u.currency
    UNION ALL
    -- The refund job reports its own failures; this covers the job not running.
    SELECT 'late_refund:' || p.id, 'late_refund',
           'Player charged without a place, not refunded yet',
           format('%s %s owed back since %s. Payment %s, Stripe %s.',
                  to_char(p.amount_charged_cents / 100.0, 'FM999999990.00'), p.currency,
                  to_char(p.refund_due_at, 'YYYY-MM-DD HH24:MI') || ' UTC', p.id, p.stripe_payment_intent_id),
           true
      FROM lt_registration_payment p
     WHERE p.refund_due_at < now() - interval '1 hour'
       AND p.status IN ('failed', 'cancelled')
       AND NOT EXISTS (SELECT 1 FROM lt_payment_alert a
                        WHERE a.key = 'late_refund:' || p.id
                          AND a.last_seen_at > now() - interval '1 hour')
    UNION ALL
    -- An organizer who left without a payout account: the money stays theirs.
    SELECT 'owed_to_deleted_organizer:' || pr.id || ':' || o.currency, 'owed_to_deleted_organizer',
           'Money owed to an organizer who deleted their account',
           format('%s %s for %s entries, never paid out: their payment account was not complete. Pay them another way, or reach them from Stripe. Account %s, person %s.',
                  to_char(o.cents / 100.0, 'FM999999990.00'), o.currency, o.entries, COALESCE(a.stripe_account_id, 'none'), pr.id),
           true
      FROM profile pr
      LEFT JOIN player_stripe_account a ON a.player_id = pr.id
      CROSS JOIN LATERAL private.lt_organizer_owed(pr.id) o
     WHERE pr.account_status = 'deleted' AND NOT private.lt_payout_ready(pr.id)
    UNION ALL
    SELECT 'account_deletion_waiting:' || q.user_id, 'account_deletion_waiting',
           'Account deletion not finished after an hour',
           format('Asked on %s UTC, tried %s times. %s. The person has no access any more. Person %s.',
                  to_char(q.requested_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI'), q.attempts,
                  COALESCE('Last error: ' || q.last_error, 'A payment is still under way'), q.user_id),
           true
      FROM private.account_deletion_request q
     WHERE q.requested_at < now() - interval '1 hour'
    UNION ALL
    SELECT 'account_files_waiting:' || c.user_id, 'account_files_waiting',
           'Files of a deleted account not erased after a day',
           format('Tried %s times. %s. Person %s.', c.attempts, COALESCE('Last error: ' || c.last_error, 'Files are left'), c.user_id),
           true
      FROM private.account_cleanup c
     WHERE c.done_at IS NULL AND c.requested_at < now() - interval '1 day';
$function$;

-- ---------------------------------------------------------------- proof videos kept at Backblaze
CREATE FUNCTION public.deleted_account_videos(p_user_id uuid)
 RETURNS TABLE(file_id uuid, storage_key text)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT f.id, f.storage_key
    FROM public.file f
   WHERE f.uploaded_by = p_user_id AND f.storage_provider = 'backblaze'
     AND NOT EXISTS (SELECT 1 FROM public.facility_file ff WHERE ff.file_id = f.id)
     AND EXISTS (SELECT 1 FROM public.profile p WHERE p.id = p_user_id AND p.account_status = 'deleted');
$function$;
REVOKE ALL ON FUNCTION public.deleted_account_videos(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.deleted_account_videos(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.record_account_cleanup(p_user_id uuid, p_error text DEFAULT NULL)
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
                    AND NOT EXISTS (SELECT 1 FROM public.deleted_account_files(p_user_id, 1))
                    AND NOT EXISTS (SELECT 1 FROM public.deleted_account_videos(p_user_id)) THEN now() END
  WHERE user_id = p_user_id AND done_at IS NULL
  RETURNING done_at IS NOT NULL;
$function$;

-- Accounts already closed whose video is still there.
UPDATE private.account_cleanup c SET done_at = NULL
 WHERE done_at IS NOT NULL AND EXISTS (SELECT 1 FROM public.deleted_account_videos(c.user_id));
