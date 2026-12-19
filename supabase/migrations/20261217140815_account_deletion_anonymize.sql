-- Self-serve deletion for players with tournament/league history: anonymize
-- instead of refusing. Still blocked while the player is in, or organizes, an
-- active event. 'ok' keeps its old meaning (hard delete possible).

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
      WHEN (organized_tournaments + organized_leagues + tournament_registrations
            + league_memberships + season_memberships + session_presences
            + invite_links_created + co_organizers_added + scores_submitted
            + audit_entries + payments) = 0 THEN 'delete'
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

-- Keeps the profile/player rows that tournament and league records point to,
-- strips everything that identifies the person, and closes the login.
CREATE FUNCTION public.anonymize_account(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_mode text;
BEGIN
  v_mode := public.account_deletion_blockers(p_user_id) ->> 'mode';
  IF v_mode IS DISTINCT FROM 'anonymize' THEN
    RAISE EXCEPTION 'account % cannot be anonymized (mode %)', p_user_id, v_mode
      USING ERRCODE = 'P0001';
  END IF;

  -- Upcoming games: same outcome as a hard delete.
  DELETE FROM public.match
   WHERE created_by = p_user_id AND match_date >= current_date;
  DELETE FROM public.match_participant mp
   USING public.match m
   WHERE m.id = mp.match_id AND mp.player_id = p_user_id AND m.match_date >= current_date;
  DELETE FROM public.match_recurrence WHERE created_by = p_user_id;

  -- Personal and social data.
  DELETE FROM public.message WHERE sender_id = p_user_id;
  DELETE FROM public.message_reaction WHERE player_id = p_user_id;
  DELETE FROM public.conversation_participant WHERE player_id = p_user_id;
  DELETE FROM public.active_conversation WHERE player_id = p_user_id;
  DELETE FROM public.notification WHERE user_id = p_user_id;
  DELETE FROM public.notification_preference WHERE user_id = p_user_id;
  DELETE FROM public.notification_email_throttle WHERE user_id = p_user_id;
  DELETE FROM public.digest_send_log WHERE user_id = p_user_id;
  DELETE FROM public.player_availability WHERE player_id = p_user_id;
  DELETE FROM public.player_favorite WHERE player_id = p_user_id OR favorite_player_id = p_user_id;
  DELETE FROM public.player_block WHERE player_id = p_user_id OR blocked_player_id = p_user_id;
  DELETE FROM public.player_favorite_facility WHERE player_id = p_user_id;
  DELETE FROM public.shared_contact_list WHERE player_id = p_user_id;
  DELETE FROM public.player_check_in_preferences WHERE player_id = p_user_id;
  DELETE FROM public.player_weekly_checkin WHERE player_id = p_user_id;
  DELETE FROM public.player_streak WHERE player_id = p_user_id;
  DELETE FROM public.player_review_prompt WHERE player_id = p_user_id;
  DELETE FROM public.player_sms_consent WHERE player_id = p_user_id;
  DELETE FROM public.web_join WHERE player_id = p_user_id;
  DELETE FROM public.summer_league_interest WHERE player_id = p_user_id;
  DELETE FROM public.referral_invite WHERE referrer_id = p_user_id;
  DELETE FROM public.onboarding_analytics WHERE player_id = p_user_id;
  DELETE FROM public.network_member WHERE player_id = p_user_id;
  DELETE FROM public.tournament_waitlist WHERE user_id = p_user_id OR partner_user_id = p_user_id;
  DELETE FROM public.league_member_waitlist WHERE user_id = p_user_id;
  DELETE FROM public.tournament_co_organizers WHERE user_id = p_user_id;
  -- Drops the player out of every sport-scoped search and suggestion.
  DELETE FROM public.player_sport WHERE player_id = p_user_id;

  UPDATE public.profile SET
    first_name = 'Deleted',
    last_name = 'player',
    display_name = NULL,
    email = 'deleted-' || p_user_id || '@deleted.invalid',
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
    account_status = 'deleted',
    is_active = false
  WHERE id = p_user_id;

  UPDATE public.player SET
    address = NULL,
    postal_code = NULL,
    city = NULL,
    province = NULL,
    latitude = NULL,
    longitude = NULL,
    expo_push_token = NULL,
    push_notifications_enabled = false,
    notification_match_requests = false,
    notification_messages = false,
    notification_reminders = false,
    certified_organizer_notes = NULL
  WHERE id = p_user_id;

  UPDATE auth.users SET
    email = 'deleted-' || p_user_id || '@deleted.invalid',
    phone = NULL,
    raw_user_meta_data = '{}'::jsonb,
    banned_until = 'infinity'::timestamptz,
    updated_at = now()
  WHERE id = p_user_id;
  DELETE FROM auth.identities WHERE user_id = p_user_id;
  DELETE FROM auth.refresh_tokens WHERE user_id = p_user_id::text;
  DELETE FROM auth.sessions WHERE user_id = p_user_id;
  DELETE FROM auth.mfa_factors WHERE user_id = p_user_id;
  DELETE FROM auth.one_time_tokens WHERE user_id = p_user_id;

  RETURN jsonb_build_object('ok', true, 'mode', 'anonymized');
END;
$function$;

REVOKE ALL ON FUNCTION public.anonymize_account(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.anonymize_account(uuid) TO service_role;
