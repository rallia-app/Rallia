-- What a deleted person leaves elsewhere: their e-mail address in lists and
-- delivery logs, their name in the notices and chats of other people. Found by
-- reading whole tables, so a job does it within ten minutes instead of the
-- person waiting. The old name and address are kept until then, and no longer.
ALTER TABLE private.account_cleanup
  ADD COLUMN old_email        text,
  ADD COLUMN old_names        text[],
  ADD COLUMN related_ids      uuid[],
  ADD COLUMN traces_erased_at timestamptz;
CREATE INDEX account_cleanup_traces_idx ON private.account_cleanup (requested_at) WHERE traces_erased_at IS NULL;

-- Whole names only, the longest first.
CREATE FUNCTION private.replace_names(p_text text, p_names text[], p_by text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
DECLARE
  v_name text;
BEGIN
  FOR v_name IN SELECT n FROM unnest(p_names) n WHERE length(n) > 1 ORDER BY length(n) DESC LOOP
    CONTINUE WHEN position(v_name IN p_text) = 0;
    p_text := regexp_replace(p_text, '(?<!\w)' || regexp_replace(v_name, '([][\\.^$*+?(){}|-])', '\\\1', 'g') || '(?!\w)', p_by, 'g');
  END LOOP;
  RETURN p_text;
END;
$function$;
REVOKE ALL ON FUNCTION private.replace_names(text, text[], text) FROM PUBLIC;

CREATE FUNCTION private.erase_account_traces(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  c         private.account_cleanup;
  v_id      text := p_user_id;
  v_address text := 'deleted-' || p_user_id || '@deleted.invalid';
  v_former  text := private.former_player_name(true);
  v_words   text[];
  v_like    text[];
  v_related text[];
  -- Personal details an admin entry may carry about the account itself.
  v_details text[] := ARRAY['email', 'phone', 'first_name', 'last_name', 'display_name', 'birth_date', 'bio', 'address',
                            'postal_code', 'city', 'latitude', 'longitude', 'location', 'profile_picture_url'];
BEGIN
  SELECT * INTO c FROM private.account_cleanup WHERE user_id = p_user_id AND traces_erased_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  v_words := COALESCE(c.old_names, '{}') || COALESCE(ARRAY[NULLIF(c.old_email, '')], '{}');
  v_words := array_remove(v_words, NULL);
  SELECT COALESCE(array_agg('%' || replace(replace(replace(w, '\', '\\'), '%', '\%'), '_', '\_') || '%'), '{}')
    INTO v_like FROM unnest(v_words) w WHERE length(w) > 1;
  v_related := COALESCE(c.related_ids, '{}')::text[];

  -- E-mail lists and delivery logs. The row of a mass e-mail stays, for its totals.
  UPDATE public.email_broadcast_recipient SET email = v_address
   WHERE (user_id = p_user_id OR (user_id IS NULL AND lower(email) = c.old_email)) AND email <> v_address;
  DELETE FROM public.digest_event
   WHERE user_id = p_user_id OR (user_id IS NULL AND lower(payload #>> '{data,to,0}') = c.old_email);
  UPDATE public.revenuecat_event_log SET payload = payload #- '{event,subscriber_attributes}'
   WHERE app_user_id = v_id AND payload #> '{event,subscriber_attributes}' IS NOT NULL;
  UPDATE public.invitation SET email = NULL, phone = NULL,
         status = CASE WHEN status IN ('pending', 'sent') THEN 'cancelled' ELSE status END
   WHERE (invited_user_id = p_user_id OR lower(email) = c.old_email) AND (email IS NOT NULL OR phone IS NOT NULL);

  -- Forms filled in on the website with the same address.
  DELETE FROM public.waitlist_signup WHERE lower(email) = c.old_email;
  DELETE FROM public.beta_signup WHERE lower(email) = c.old_email;
  DELETE FROM public.player_interest WHERE lower(email) = c.old_email;
  DELETE FROM public.raffle_entry WHERE lower(email) = c.old_email;
  DELETE FROM public.match_interest WHERE lower(email) = c.old_email;
  DELETE FROM public.us_market_signup WHERE lower(email) = c.old_email;
  DELETE FROM public.organizer_demo_request WHERE lower(email) = c.old_email;
  DELETE FROM public.referral_invite WHERE lower(email) = c.old_email;
  UPDATE public.tennis_survey_response
     SET email = NULL, contact_consent = false, call_ok = false, ip_address = NULL, user_agent = NULL
   WHERE lower(email) = c.old_email;
  UPDATE public.match_smoke_test_lead SET email = NULL, phone = NULL WHERE lower(email) = c.old_email;

  -- Admin history: what was done stays, not who the person was.
  UPDATE public.admin_audit_log SET
         entity_name = CASE WHEN entity_name IS NOT NULL THEN v_former END,
         old_data = private.replace_names((old_data - v_details)::text, v_words, v_former)::jsonb,
         new_data = private.replace_names((new_data - v_details)::text, v_words, v_former)::jsonb,
         metadata = private.replace_names(metadata::text, v_words, v_former)::jsonb
   WHERE entity_id = p_user_id;
  UPDATE public.admin_alert SET
         title = private.replace_names(title, v_words, v_former),
         message = private.replace_names(message, v_words, v_former),
         metadata = private.replace_names(metadata::text, v_words, v_former)::jsonb
   WHERE (source_id = p_user_id OR concat(message, metadata::text) LIKE '%' || v_id || '%')
     AND concat_ws(' ', title, message, metadata::text) LIKE ANY (v_like);

  -- Notices other people received about the person, and cards Rallia posted in their chats.
  DELETE FROM public.notification n
   WHERE n.type = 'new_message' AND n.target_id = ANY (c.related_ids)
     AND btrim(n.payload ->> 'senderName') = ANY (c.old_names);
  UPDATE public.notification n SET
         title = private.replace_names(n.title, v_words, s.name),
         body = private.replace_names(n.body, v_words, s.name),
         payload = private.replace_names(n.payload::text, v_words, s.name)::jsonb
    FROM (SELECT o.id, private.former_player_name(public.lt_user_is_fr(o.user_id)) AS name
            FROM public.notification o
           WHERE concat_ws(' ', o.title, o.body, o.payload::text) LIKE ANY (v_like)
             AND (o.target_id = p_user_id OR o.target_id = ANY (c.related_ids) OR o.payload::text LIKE '%' || v_id || '%'
                  OR o.payload ->> 'matchId' = ANY (v_related) OR o.payload ->> 'tournamentId' = ANY (v_related)
                  OR o.payload ->> 'leagueId' = ANY (v_related))) s
   WHERE n.id = s.id;
  UPDATE public.message m SET
         content = private.replace_names(m.content, v_words, v_former),
         metadata = private.replace_names(m.metadata::text, v_words, v_former)::jsonb
   WHERE m.conversation_id = ANY (c.related_ids)
     AND (m.sender_id = 'a11a0000-0000-4000-8000-000000000001' OR m.metadata ->> 'posted_by' = 'system')
     AND concat_ws(' ', m.content, m.metadata::text) LIKE ANY (v_like);

  -- The sign-in service writes the address in its own log.
  BEGIN
    DELETE FROM auth.audit_log_entries
     WHERE payload ->> 'actor_id' = v_id OR payload #>> '{traits,user_id}' = v_id;
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE WARNING '[erase_account_traces] the sign-in log cannot be written here';
  END;

  UPDATE private.account_cleanup
     SET traces_erased_at = now(), old_email = NULL, old_names = NULL, related_ids = NULL
   WHERE user_id = p_user_id;
END;
$function$;
REVOKE ALL ON FUNCTION private.erase_account_traces(uuid) FROM PUBLIC;

-- One account that fails is tried again at the next run, and does not stop the others.
CREATE FUNCTION private.erase_pending_account_traces()
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_user uuid;
BEGIN
  FOR v_user IN SELECT user_id FROM private.account_cleanup WHERE traces_erased_at IS NULL ORDER BY requested_at LIMIT 20 LOOP
    BEGIN
      PERFORM private.erase_account_traces(v_user);
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING '[erase_pending_account_traces] % : %', v_user, SQLERRM;
      UPDATE private.account_cleanup SET last_error = left('traces: ' || SQLERRM, 500) WHERE user_id = v_user;
    END;
  END LOOP;
END;
$function$;
REVOKE ALL ON FUNCTION private.erase_pending_account_traces() FROM PUBLIC;
SELECT cron.schedule('erase-deleted-account-traces', '*/10 * * * *', 'SELECT private.erase_pending_account_traces();');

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

  -- What the traces are searched by, until they are erased.
  INSERT INTO private.account_cleanup (user_id, old_email, old_names, related_ids)
  SELECT p.id, lower(p.email),
         (SELECT array_agg(DISTINCT btrim(n)) FROM unnest(ARRAY[p.first_name || ' ' || p.last_name, p.display_name, p.first_name]) n WHERE btrim(n) <> ''),
         ARRAY(SELECT conversation_id FROM public.conversation_participant WHERE player_id = p.id
               UNION SELECT id FROM public.conversation WHERE created_by = p.id
               UNION SELECT network_id FROM public.network_member WHERE player_id = p.id
               UNION SELECT match_id FROM public.match_participant WHERE player_id = p.id
               UNION SELECT id FROM public.match WHERE created_by = p.id
               UNION SELECT tournament_id FROM public.tournament_registrations WHERE p.id IN (user_id, partner_user_id)
               UNION SELECT id FROM public.tournaments WHERE organizer_id = p.id
               UNION SELECT league_id FROM public.league_members WHERE user_id = p.id
               UNION SELECT id FROM public.leagues WHERE organizer_id = p.id)
    FROM public.profile p WHERE p.id = p_user_id
  ON CONFLICT (user_id) DO NOTHING;

  PERFORM private.close_account(p_user_id);
  -- After the name is gone, so that no new notice carries it.
  SELECT * INTO v_games FROM private.clear_upcoming_quick_games(p_user_id);
  PERFORM private.leave_all_networks(p_user_id);
  PERFORM private.erase_account_records(p_user_id);
  PERFORM private.request_account_cleanup();

  RETURN jsonb_build_object('ok', true, 'mode', 'anonymized',
                            'games_cancelled', v_games.cancelled, 'games_left', v_games.left_games);
END;
$function$;

-- A one-to-one chat also closes when the other person deleted their account.
CREATE OR REPLACE FUNCTION private.direct_chat_closed(p_conversation_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (
    SELECT 1
      FROM public.conversation c
      JOIN public.conversation_participant cp ON cp.conversation_id = c.id
      JOIN public.player_block b
        ON (b.player_id = cp.player_id AND b.blocked_player_id = auth.uid())
        OR (b.player_id = auth.uid() AND b.blocked_player_id = cp.player_id)
     WHERE c.id = p_conversation_id
       AND c.conversation_type = 'direct'
  ) OR EXISTS (
    SELECT 1
      FROM public.conversation c
      JOIN public.conversation_participant cp ON cp.conversation_id = c.id
      JOIN public.profile p ON p.id = cp.player_id
     WHERE c.id = p_conversation_id
       AND c.conversation_type = 'direct'
       AND p.account_status = 'deleted'
  );
$function$;

-- Accounts already closed: what is left about them goes too.
DO $do$
BEGIN
  PERFORM private.erase_account_records(id) FROM public.profile WHERE account_status = 'deleted';
END $do$;
