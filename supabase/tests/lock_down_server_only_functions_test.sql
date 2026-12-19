-- ============================================
-- Server-only functions are locked down (20261216223853_lock_down_server_only_functions).
--
-- Checks the grants, and that a direct call as anon or authenticated is refused
-- while service_role and the definer callers keep working.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres --        -v ON_ERROR_STOP=1 -f supabase/tests/lock_down_server_only_functions_test.sql
-- ============================================

BEGIN;

DO $$
DECLARE
  fn regprocedure;
  bad text := '';
  n int := 0;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f'
      AND p.proname = ANY (ARRAY[
    '_lt_assign_seed_ranks',
    '_lt_seed_default_deadlines',
    '_lt_stamp_seed_ranks',
    'admin_certify_organizer',
    'assert_caller_plays_sport',
    'count_checkin_window_committed_matches',
    'count_player_sessions_for_week',
    'expire_stale_match_invites',
    'get_admin_push_tokens',
    'get_discovery_fatigue',
    'get_match_duration_types',
    'get_match_type_types',
    'get_morning_digest_eligible_users',
    'get_participants_for_check_in_reminder',
    'get_participants_for_feedback_reminder',
    'get_participants_for_initial_feedback_notification',
    'get_participants_for_match_starting_soon',
    'get_player_groups',
    'get_playing_hand_types',
    'get_rating_systems_for_sport',
    'is_enrolled_season_member',
    'lt_booking_is_firm',
    'lt_cancel_refund_candidates',
    'lt_close_due_session_confirmations',
    'lt_close_due_tournament_registrations',
    'lt_ensure_pool_room',
    'lt_ensure_ranking_season',
    'lt_expire_stale_registration_payments',
    'lt_league_promote_waitlist_head',
    'lt_lift_expired_suspensions',
    'lt_notify_pool_forfeit',
    'lt_nudge_tournament_gates',
    'lt_order_avoid_repeat',
    'lt_phase_grid_avail',
    'lt_registration_display_name',
    'lt_registration_result',
    'lt_release_candidates',
    'lt_reputation_targets',
    'lt_restore_window_open',
    'lt_send_session_confirm_reminders',
    'lt_side_signals',
    'lt_tournament_ranking_multiplier',
    'lt_tournament_seed_order',
    'lt_user_acted',
    'lt_user_is_fr',
    'momentum_enabled_for',
    'player_credit_available_cents',
    'player_current_week_start',
    'players_needing_streak_reset',
    'send_pending_invite_reminders',
    'session_attach_match_pre_play',
    'snapshot_cleanup_expired',
    'snapshot_compat_supply',
    'snapshot_discovery_fatigue',
    'snapshot_prewarm_facility_ids',
    'sport_ranked_board',
    'tournament_attach_match_pre_play',
    'tournament_my_result',
    'tournament_ranked_board'
        ])
  LOOP
    n := n + 1;
    IF has_function_privilege('anon', fn, 'execute')
       OR has_function_privilege('authenticated', fn, 'execute')
       OR NOT has_function_privilege('service_role', fn, 'execute') THEN
      bad := bad || fn::text || ' ';
    END IF;
  END LOOP;
  ASSERT n >= 59, format('expected at least 59 server-only functions, found %s', n);
  ASSERT bad = '', 'server-only functions with wrong grants: ' || bad;
END
$$;

DO $$
DECLARE
  fn regprocedure;
  bad text := '';
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proname IN ('insert_notification', 'insert_notifications', 'tournament_series_champions')
  LOOP
    IF has_function_privilege('anon', fn, 'execute')
       OR NOT has_function_privilege('authenticated', fn, 'execute')
       OR NOT has_function_privilege('service_role', fn, 'execute') THEN
      bad := bad || fn::text || ' ';
    END IF;
  END LOOP;
  ASSERT bad = '', 'signed-in-only grants wrong: ' || bad;
END
$$;

-- Direct calls are refused for anon and authenticated.
SET LOCAL ROLE anon;
DO $$
BEGIN
  PERFORM public.get_morning_digest_eligible_users(0);
  RAISE EXCEPTION 'anon should not call get_morning_digest_eligible_users';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END
$$;
DO $$
BEGIN
  PERFORM public.insert_notifications('[]'::jsonb);
  RAISE EXCEPTION 'anon should not call insert_notifications';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END
$$;
RESET ROLE;

SET LOCAL ROLE authenticated;
DO $$
BEGIN
  PERFORM * FROM public.lt_release_candidates();
  RAISE EXCEPTION 'authenticated should not call lt_release_candidates';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END
$$;
-- Still allowed for signed-in clients.
DO $$
BEGIN
  PERFORM public.insert_notifications('[]'::jsonb);
END
$$;
RESET ROLE;

-- service_role (edge functions) still works.
SET LOCAL ROLE service_role;
DO $$
BEGIN
  PERFORM * FROM public.lt_release_candidates();
  PERFORM public.get_morning_digest_eligible_users(0);
END
$$;
RESET ROLE;

ROLLBACK;
