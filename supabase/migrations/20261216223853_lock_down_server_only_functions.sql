-- Server-only SECURITY DEFINER functions: only service_role (edge functions) may call them.
-- Cron jobs run as postgres and definer callers run as the owner, so neither needs a grant.
DO $$
DECLARE
  fn regprocedure;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.prokind = 'f'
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
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', fn);
  END LOOP;
END
$$;

-- Signed-in clients still call these; nobody calls them signed out.
DO $$
DECLARE
  fn regprocedure;
BEGIN
  FOR fn IN
    SELECT p.oid::regprocedure
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.prokind = 'f'
      AND p.proname IN ('insert_notification', 'insert_notifications', 'tournament_series_champions')
  LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', fn);
  END LOOP;
END
$$;
