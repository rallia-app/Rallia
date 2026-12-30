-- Takes the lock at once or not at all, so it cannot deadlock with a player's request.
DO $$
BEGIN
  FOR i IN 1..300 LOOP
    BEGIN
      LOCK TABLE public.player IN ACCESS EXCLUSIVE MODE NOWAIT;
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(0.1);
    END;
  END LOOP;
  RAISE EXCEPTION 'table still busy after 30 seconds, run it again';
END $$;

-- Deleting an account always anonymizes it: the games, chats and groups other
-- people share with it stay. Still refused while the person is in, or
-- organizes, an active tournament or league ('blocked').

-- Past games and chats read the name through this row, emptied by the deletion:
-- hidden, every app version showed the other person as nobody.
ALTER POLICY "Players can view other players" ON public.player USING (
  EXISTS (SELECT 1 FROM public.profile
           WHERE profile.id = player.id AND profile.account_status IN ('active', 'deleted')));

CREATE OR REPLACE FUNCTION public.account_deletion_blockers(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH c AS (
    SELECT
      (SELECT count(*) FROM public.tournaments t
         WHERE t.organizer_id = p_user_id)                                   AS organized_tournaments,
      (SELECT count(*) FROM public.leagues l
         WHERE l.organizer_id = p_user_id)                                   AS organized_leagues,
      (SELECT count(*) FROM public.tournaments t
         WHERE t.organizer_id = p_user_id
           AND t.status IN ('registration_open', 'registration_closed', 'in_progress'))
      + (SELECT count(*) FROM public.leagues l
         WHERE l.organizer_id = p_user_id
           AND l.status IN ('active', 'paused'))                             AS active_organized_events,
      (SELECT count(*) FROM public.tournament_registrations r
         WHERE r.user_id = p_user_id OR r.partner_user_id = p_user_id)       AS tournament_registrations,
      (SELECT count(*) FROM public.tournament_registrations r
         JOIN public.tournaments t ON t.id = r.tournament_id
         WHERE (r.user_id = p_user_id OR r.partner_user_id = p_user_id)
           AND r.status IN ('registered', 'pending', 'waitlisted', 'payment_pending')
           AND t.status IN ('registration_open', 'registration_closed', 'in_progress')) AS active_tournament_registrations,
      (SELECT count(*) FROM public.league_members m
         WHERE m.user_id = p_user_id)                                        AS league_memberships,
      (SELECT count(*) FROM public.league_members m
         JOIN public.leagues l ON l.id = m.league_id
         WHERE m.user_id = p_user_id
           AND m.status IN ('active', 'pending')
           AND l.status IN ('active', 'paused'))                            AS active_league_memberships,
      (SELECT count(*) FROM public.season_members s
         WHERE s.user_id = p_user_id)                                        AS season_memberships,
      (SELECT count(*) FROM public.session_presence s
         WHERE s.user_id = p_user_id)                                        AS session_presences,
      (SELECT count(*) FROM public.tournament_invite_links i
         WHERE i.created_by = p_user_id)
      + (SELECT count(*) FROM public.league_invite_links i
         WHERE i.created_by = p_user_id)                                     AS invite_links_created,
      (SELECT count(*) FROM public.tournament_co_organizers co
         WHERE co.added_by = p_user_id)                                      AS co_organizers_added,
      (SELECT count(*) FROM public.tournament_match_scores s
         WHERE s.submitted_by = p_user_id)
      + (SELECT count(*) FROM public.session_match_scores s
         WHERE s.submitted_by = p_user_id)                                   AS scores_submitted,
      (SELECT count(*) FROM public.leagues_tournaments_audit a
         WHERE a.actor_id = p_user_id)                                       AS audit_entries,
      (SELECT count(*) FROM public.lt_registration_payment p
         WHERE p.payer_user_id = p_user_id OR p.organizer_id = p_user_id)    AS payments
  )
  SELECT jsonb_build_object(
    'ok', (organized_tournaments + organized_leagues + tournament_registrations
           + league_memberships + season_memberships + session_presences
           + invite_links_created + co_organizers_added + scores_submitted
           + audit_entries + payments) = 0,
    'mode', CASE
      WHEN active_organized_events + active_tournament_registrations
           + active_league_memberships > 0 THEN 'blocked'
      ELSE 'anonymize'
    END,
    'organized_tournaments',           organized_tournaments,
    'organized_leagues',               organized_leagues,
    'active_organized_events',         active_organized_events,
    'tournament_registrations',        tournament_registrations,
    'active_tournament_registrations', active_tournament_registrations,
    'league_memberships',              league_memberships,
    'active_league_memberships',       active_league_memberships,
    'season_memberships',              season_memberships,
    'session_presences',               session_presences,
    'invite_links_created',            invite_links_created,
    'co_organizers_added',             co_organizers_added,
    'scores_submitted',                scores_submitted,
    'audit_entries',                   audit_entries,
    'payments',                        payments
  )
  FROM c;
$function$;

CREATE FUNCTION private.former_player_name(p_fr boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ SELECT CASE WHEN p_fr THEN 'Ancien joueur' ELSE 'Former player' END; $function$;
REVOKE ALL ON FUNCTION private.former_player_name(boolean) FROM PUBLIC;

-- Upcoming games of a suspended or closed account. Same body as before, plus the
-- notice to the waitlist and the name of a closed account.
CREATE OR REPLACE FUNCTION private.clear_upcoming_quick_games(p_player_id uuid, OUT cancelled integer, OUT left_games integer)
 RETURNS record
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  g        record;
  m        record;
  r        record;
  v_name   text;
  v_closed boolean;
  v_who    text;
  v_spots  integer;
  v_fr     boolean;
  v_date   text;
  v_place  text;
  v_payload jsonb;
BEGIN
  cancelled := 0;
  left_games := 0;
  SELECT COALESCE(NULLIF(first_name, ''), NULLIF(display_name, '')), account_status = 'deleted' INTO v_name, v_closed
    FROM public.profile WHERE id = p_player_id;

  UPDATE public.match_recurrence SET stopped_at = now(), updated_at = now()
   WHERE created_by = p_player_id AND stopped_at IS NULL;

  FOR g IN SELECT * FROM private.upcoming_quick_games(p_player_id) ORDER BY match_id LOOP
    SELECT mt.id, mt.match_date, mt.start_time, mt.format, mt.created_by,
           COALESCE(s.name, 'Rallia') AS sport_name,
           COALESCE(f.name, mt.location_name) AS place
      INTO m
      FROM public.match mt
      LEFT JOIN public.sport s ON s.id = mt.sport_id
      LEFT JOIN public.facility f ON f.id = mt.facility_id
     WHERE mt.id = g.match_id;

    IF g.is_host THEN
      UPDATE public.match SET cancelled_at = now() WHERE id = m.id AND cancelled_at IS NULL;
      CONTINUE WHEN NOT FOUND;
      cancelled := cancelled + 1;
    ELSE
      UPDATE public.match_participant
         SET status = CASE g.participant_status
                        WHEN 'pending' THEN 'declined'
                        WHEN 'requested' THEN 'cancelled'
                        ELSE 'left' END::public.match_participant_status_enum,
             updated_at = now()
       WHERE match_id = m.id AND player_id = p_player_id;
      -- Nobody was counting on a request, an invitation or a waitlist spot.
      CONTINUE WHEN g.participant_status <> 'joined';
      left_games := left_games + 1;
    END IF;

    SELECT CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END - count(*) INTO v_spots
      FROM public.match_participant WHERE match_id = m.id AND status = 'joined';

    FOR r IN
      SELECT player_id FROM public.match_participant
       WHERE match_id = m.id AND status = 'joined' AND player_id <> p_player_id
    LOOP
      v_fr := public.lt_user_is_fr(r.player_id);
      v_who := CASE WHEN v_closed THEN private.former_player_name(v_fr) ELSE COALESCE(v_name, CASE WHEN v_fr THEN 'Un joueur' ELSE 'A player' END) END;
      v_date := CASE WHEN v_fr THEN to_char(m.match_date, 'DD/MM') ELSE to_char(m.match_date, 'FMMon FMDD') END;
      v_place := CASE WHEN m.place IS NULL THEN '' WHEN v_fr THEN ' à ' || m.place ELSE ' at ' || m.place END;
      v_payload := jsonb_build_object(
        'matchId', m.id, 'matchDate', to_char(m.match_date, 'YYYY-MM-DD'),
        'startTime', to_char(m.start_time, 'HH24:MI'), 'sportName', m.sport_name,
        'locationName', m.place, 'playerName', CASE WHEN v_closed THEN v_who ELSE v_name END, 'spotsLeft', v_spots);

      INSERT INTO public.notification (user_id, type, target_id, title, body, payload, priority)
      SELECT r.player_id,
             CASE WHEN g.is_host THEN 'match_cancelled' ELSE 'player_left' END::public.notification_type_enum,
             m.id,
             CASE
               WHEN g.is_host AND v_fr THEN 'Ta partie de ' || lower(m.sport_name) || ' a été annulée'
               WHEN g.is_host THEN 'Your ' || lower(m.sport_name) || ' game was cancelled'
               WHEN v_fr THEN v_who || ' a quitté ta partie'
               ELSE v_who || ' left your game' END,
             CASE
               WHEN g.is_host AND v_fr THEN 'La partie de ' || lower(m.sport_name) || ' du ' || v_date || v_place
                 || ' a été annulée. Trouve-toi une autre partie près de chez toi.'
               WHEN g.is_host THEN 'The ' || lower(m.sport_name) || ' game on ' || v_date || v_place
                 || ' was cancelled. Tap to find another game near you.'
               WHEN v_fr THEN 'Ta partie de ' || lower(m.sport_name) || ' du ' || v_date || v_place
                 || ' a maintenant une place libre. Invite un ami?'
               ELSE 'Your ' || lower(m.sport_name) || ' game on ' || v_date || v_place
                 || ' now has an open spot. Invite a friend?' END,
             v_payload,
             CASE WHEN g.is_host THEN 'urgent' ELSE 'high' END::public.notification_priority_enum;
    END LOOP;

    -- Same notice as a normal departure for the people waiting for a place.
    IF NOT g.is_host AND v_spots > 0 THEN
      INSERT INTO public.notification (user_id, type, target_id, title, body, payload, priority)
      SELECT w.player_id, 'match_spot_opened', m.id,
             CASE WHEN w.fr THEN format('Une place s''est libérée en %s', lower(m.sport_name))
                  ELSE format('A spot opened in a %s game', lower(m.sport_name)) END,
             CASE WHEN w.fr THEN format('Une place vient de se libérer le %s à %s%s. Prends-la vite!',
                                        private.notice_day(m.match_date, true), to_char(m.start_time, 'HH24:MI'), ' à ' || m.place)
                  ELSE format('A spot just opened on %s at %s%s. Tap to claim it before it''s gone.',
                              private.notice_day(m.match_date, false), to_char(m.start_time, 'HH24:MI'), ' at ' || m.place) END,
             jsonb_strip_nulls(jsonb_build_object(
               'matchId', m.id, 'matchDate', to_char(m.match_date, 'YYYY-MM-DD'),
               'startTime', to_char(m.start_time, 'HH24:MI'), 'sportName', lower(m.sport_name), 'locationName', m.place)),
             'high'
        FROM (SELECT mp.player_id, public.lt_user_is_fr(mp.player_id) AS fr
                FROM public.match_participant mp
               WHERE mp.match_id = m.id AND mp.status = 'waitlisted' AND mp.player_id <> p_player_id) w;
    END IF;
  END LOOP;
END;
$function$;

-- Every request of a session that outlived its account is refused.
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
  IF EXISTS (SELECT 1 FROM public.profile p WHERE p.id = v_uid AND p.account_status = 'deleted') THEN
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

-- Groups follow the rule of a normal departure: without a moderator left, every
-- remaining member becomes one.
CREATE FUNCTION private.leave_all_networks(p_user_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  UPDATE public.network_member nm SET role = 'moderator', updated_at = now()
   WHERE nm.status = 'active' AND nm.player_id <> p_user_id AND nm.role <> 'moderator'
     AND nm.network_id IN (
       SELECT mine.network_id
         FROM public.network_member mine
         JOIN public.network n ON n.id = mine.network_id
         JOIN public.network_type nt ON nt.id = n.network_type_id AND nt.name = 'player_group'
        WHERE mine.player_id = p_user_id AND mine.status = 'active' AND mine.role = 'moderator'
          AND NOT EXISTS (SELECT 1 FROM public.network_member o
                           WHERE o.network_id = mine.network_id AND o.player_id <> p_user_id
                             AND o.status = 'active' AND o.role = 'moderator'));
  DELETE FROM public.network_member WHERE player_id = p_user_id;
$function$;
REVOKE ALL ON FUNCTION private.leave_all_networks(uuid) FROM PUBLIC;

-- Who the person is, and their sign-in.
CREATE FUNCTION private.close_account(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_address text := 'deleted-' || p_user_id || '@deleted.invalid';
BEGIN
  -- One field holds the whole name: screens that show only the first name get it too.
  UPDATE public.profile SET
    first_name = private.former_player_name(true),
    last_name = NULL,
    display_name = NULL,
    email = v_address,
    email_status = 'bouncing',
    email_verified = false,
    phone = NULL,
    phone_verified = false,
    profile_picture_url = NULL,
    birth_date = NULL,
    bio = NULL,
    referral_code = NULL,
    referral_target_id = NULL,
    utm_source = NULL,
    utm_medium = NULL,
    utm_campaign = NULL,
    utm_content = NULL,
    utm_term = NULL,
    last_active_at = NULL,
    account_status = 'deleted',
    is_active = false
  WHERE id = p_user_id;

  UPDATE public.player SET
    gender = NULL,
    playing_hand = NULL,
    address = NULL,
    postal_code = NULL,
    city = NULL,
    province = NULL,
    latitude = NULL,
    longitude = NULL,
    last_seen_at = NULL,
    expo_push_token = NULL,
    push_notifications_enabled = false,
    notification_match_requests = false,
    notification_messages = false,
    notification_reminders = false,
    is_certified_organizer = false,
    certified_organizer_notes = NULL
  WHERE id = p_user_id;

  -- A plain date: the sign-in service cannot read 'infinity'.
  UPDATE auth.users SET
    email = v_address,
    phone = NULL,
    email_change = '',
    phone_change = '',
    encrypted_password = '',
    raw_user_meta_data = '{}'::jsonb,
    raw_app_meta_data = '{}'::jsonb,
    last_sign_in_at = NULL,
    banned_until = now() + interval '100 years',
    updated_at = now()
  WHERE id = p_user_id;
  DELETE FROM auth.identities WHERE user_id = p_user_id;
  DELETE FROM auth.refresh_tokens WHERE user_id = p_user_id::text;
  DELETE FROM auth.sessions WHERE user_id = p_user_id;
  DELETE FROM auth.mfa_factors WHERE user_id = p_user_id;
  DELETE FROM auth.one_time_tokens WHERE user_id = p_user_id;
  DELETE FROM auth.flow_state WHERE user_id = p_user_id;
END;
$function$;
REVOKE ALL ON FUNCTION private.close_account(uuid) FROM PUBLIC;

-- Everything only about the person goes. What other people, a past event or a
-- payment still need stays, without free text or contact details.
-- supabase/tests/account_deletion_keeps_history_test.sql lists every table that
-- points to a person: a new one has to be sorted there.
CREATE FUNCTION private.erase_account_records(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_folder text := '%/' || p_user_id || '/%';
BEGIN
  -- Chats: announcements and cards posted by Rallia are not the person's words.
  DELETE FROM public.message m
   USING public.conversation c
   WHERE c.id = m.conversation_id AND m.sender_id = p_user_id
     AND c.conversation_type <> 'announcement'
     AND m.metadata ->> 'posted_by' IS DISTINCT FROM 'system';
  DELETE FROM public.message_reaction WHERE player_id = p_user_id;
  DELETE FROM public.match_time_vote WHERE player_id = p_user_id;
  -- In a one-to-one chat the row stays, so that the chat keeps the name of a former player.
  DELETE FROM public.conversation_participant cp
   USING public.conversation c
   WHERE c.id = cp.conversation_id AND cp.player_id = p_user_id AND c.conversation_type <> 'direct';
  UPDATE public.conversation_participant SET last_read_at = NULL WHERE player_id = p_user_id;
  DELETE FROM public.active_conversation WHERE player_id = p_user_id;

  -- Notices and mailings
  DELETE FROM public.notification WHERE user_id = p_user_id;
  DELETE FROM public.notification_preference WHERE user_id = p_user_id;
  DELETE FROM public.notification_email_throttle WHERE user_id = p_user_id;
  DELETE FROM public.digest_send_log WHERE user_id = p_user_id;
  DELETE FROM public.digest_event WHERE user_id = p_user_id;
  DELETE FROM public.player_push_device WHERE player_id = p_user_id;
  DELETE FROM public.player_sms_consent WHERE player_id = p_user_id;

  -- Player card, habits and contacts
  DELETE FROM public.player_availability WHERE player_id = p_user_id;
  DELETE FROM public.player_favorite WHERE player_id = p_user_id OR favorite_player_id = p_user_id;
  DELETE FROM public.player_block WHERE player_id = p_user_id OR blocked_player_id = p_user_id;
  DELETE FROM public.player_favorite_facility WHERE player_id = p_user_id;
  DELETE FROM public.shared_contact_list WHERE player_id = p_user_id;
  DELETE FROM public.player_check_in_preferences WHERE player_id = p_user_id;
  DELETE FROM public.player_weekly_checkin WHERE player_id = p_user_id;
  DELETE FROM public.player_streak WHERE player_id = p_user_id;
  DELETE FROM public.player_review_prompt WHERE player_id = p_user_id;
  DELETE FROM public.web_join WHERE player_id = p_user_id;
  DELETE FROM public.summer_league_interest WHERE player_id = p_user_id;
  DELETE FROM public.referral_invite WHERE referrer_id = p_user_id;
  DELETE FROM public.onboarding_analytics WHERE player_id = p_user_id;
  UPDATE public.screen_analytics SET player_id = NULL WHERE player_id = p_user_id;
  DELETE FROM private.event_link_opened WHERE player_id = p_user_id;

  -- Level and reputation of the person. What they said about others stays counted.
  DELETE FROM public.rating_reference_request WHERE requester_id = p_user_id;
  UPDATE public.rating_reference_request SET response_message = NULL
   WHERE referee_id = p_user_id AND response_message IS NOT NULL;
  DELETE FROM public.reference_request WHERE requester_id = p_user_id;
  UPDATE public.reference_request SET referee_comment = NULL
   WHERE referee_id = p_user_id AND referee_comment IS NOT NULL;
  DELETE FROM public.peer_rating_request WHERE requester_id = p_user_id;
  UPDATE public.peer_rating_request SET response_message = NULL
   WHERE evaluator_id = p_user_id AND response_message IS NOT NULL;
  -- Drops the player out of every sport-scoped search and suggestion.
  DELETE FROM public.player_sport WHERE player_id = p_user_id;
  DELETE FROM public.player_rating_score WHERE player_id = p_user_id;
  DELETE FROM public.player_rating_history WHERE player_id = p_user_id;
  DELETE FROM public.reputation_event WHERE player_id = p_user_id;
  DELETE FROM public.player_reputation WHERE player_id = p_user_id;

  -- Games: date, place, players, score and feedback stay.
  DELETE FROM public.match_recurrence WHERE created_by = p_user_id;
  DELETE FROM public.match_share WHERE shared_by = p_user_id;
  DELETE FROM public.match_time_suggestion WHERE suggester_id = p_user_id;
  -- An address typed by hand can be a home: the area is enough (about 1 km).
  UPDATE public.match SET notes = NULL, location_address = NULL,
         custom_latitude = round(custom_latitude::numeric, 2),
         custom_longitude = round(custom_longitude::numeric, 2)
   WHERE created_by = p_user_id
     AND (notes IS NOT NULL OR location_address IS NOT NULL OR custom_latitude IS NOT NULL);
  UPDATE public.match_participant SET cancellation_notes = NULL
   WHERE player_id = p_user_id AND cancellation_notes IS NOT NULL;
  UPDATE public.match_outcome_answer SET cancellation_notes = NULL
   WHERE player_id = p_user_id AND cancellation_notes IS NOT NULL;

  -- Tournaments and leagues: results, standings and payments stay.
  DELETE FROM public.tournament_waitlist WHERE user_id = p_user_id OR partner_user_id = p_user_id;
  DELETE FROM public.league_member_waitlist WHERE user_id = p_user_id;
  DELETE FROM public.tournament_co_organizers WHERE user_id = p_user_id;
  UPDATE public.tournament_phase_availability SET grid_snapshot = '{}'::jsonb WHERE player_id = p_user_id;
  UPDATE public.tournaments SET organizer_display_name = NULL
   WHERE organizer_id = p_user_id AND organizer_display_name IS NOT NULL;
  DELETE FROM public.player_stripe_account
   WHERE player_id = p_user_id
     AND NOT EXISTS (SELECT 1 FROM public.lt_registration_payment p WHERE p.organizer_id = p_user_id);

  -- Clubs, staff and coaches
  UPDATE public.instructor_profile i SET
    display_name = private.former_player_name(true), bio = NULL, avatar_url = NULL, email = NULL, phone = NULL,
    certifications = NULL, specializations = NULL, is_active = false
    FROM public.organization_member om
   WHERE om.id = i.organization_member_id AND om.user_id = p_user_id;
  DELETE FROM public.organization_notification_recipient WHERE user_id = p_user_id;
  DELETE FROM public.organization_player_block WHERE player_id = p_user_id;
  DELETE FROM public.organization_member WHERE user_id = p_user_id;
  UPDATE public.organization SET owner_id = NULL WHERE owner_id = p_user_id;
  DELETE FROM public.admin WHERE id = p_user_id;
  DELETE FROM public.program_waitlist WHERE player_id = p_user_id;
  UPDATE public.program_registration SET notes = NULL, emergency_contact_name = NULL, emergency_contact_phone = NULL
   WHERE player_id = p_user_id;
  UPDATE public.booking SET notes = NULL WHERE player_id = p_user_id AND notes IS NOT NULL;

  -- Pictures: their files are erased too.
  UPDATE public.network SET cover_image_url = NULL WHERE cover_image_url LIKE v_folder;
  UPDATE public.conversation SET picture_url = NULL WHERE picture_url LIKE v_folder;
  UPDATE public.tournaments SET logo_url = NULL WHERE logo_url LIKE v_folder;
  UPDATE public.leagues SET logo_url = NULL WHERE logo_url LIKE v_folder;
  UPDATE public.player_report SET evidence_urls = '{}' WHERE reporter_id = p_user_id AND evidence_urls <> '{}';
  UPDATE public.feedback f SET screenshot_urls = '{}'
    FROM public.feedback_sender fs
   WHERE fs.feedback_id = f.id AND fs.player_id = p_user_id;
  UPDATE public.feedback SET player_id = NULL WHERE player_id = p_user_id;
  DELETE FROM public.feedback_sender WHERE player_id = p_user_id;
  -- Club files stay with the club. A video kept outside our storage keeps its row until it is erased there.
  DELETE FROM public.file f
   WHERE f.uploaded_by = p_user_id AND f.storage_provider = 'supabase'
     AND NOT EXISTS (SELECT 1 FROM public.facility_file ff WHERE ff.file_id = f.id);
END;
$function$;
REVOKE ALL ON FUNCTION private.erase_account_records(uuid) FROM PUBLIC;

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

  RETURN jsonb_build_object('ok', true, 'mode', 'anonymized',
                            'games_cancelled', v_games.cancelled, 'games_left', v_games.left_games);
END;
$function$;
REVOKE ALL ON FUNCTION public.anonymize_account(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymize_account(uuid) TO service_role;

-- Accounts closed before this rule: same name, and a date the sign-in service can read.
UPDATE public.profile SET first_name = private.former_player_name(true), last_name = NULL, display_name = NULL
 WHERE account_status = 'deleted';
UPDATE auth.users SET banned_until = now() + interval '100 years' WHERE banned_until = 'infinity';
