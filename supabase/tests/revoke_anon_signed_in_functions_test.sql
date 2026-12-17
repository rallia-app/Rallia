-- ============================================
-- Signed-in-only functions refuse anon (20261216233027_revoke_anon_signed_in_functions).
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/revoke_anon_signed_in_functions_test.sql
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
    'accept_match_time_suggestion',
      'accept_policy_consent',
      'admin_certify_network',
      'admin_clear_rating_ceiling',
      'admin_delete_network',
      'approve_community_member',
      'archive_utm_campaign',
      'check_player_meets_community_rating',
      'create_casual_match',
      'create_utm_campaign',
      'get_admin_network_detail',
      'get_admin_networks',
      'get_admin_setting',
      'get_audit_log_stats',
      'get_auto_invite_funnel',
      'get_ban_statistics',
      'get_certification_funnel',
      'get_check_in_context',
      'get_compat_supply_snapshot',
      'get_engagement_distribution',
      'get_feature_adoption',
      'get_feedback_sentiment',
      'get_invitation_clicks_timeseries',
      'get_invitation_stats',
      'get_invitation_top_targets',
      'get_match_fill_analytics',
      'get_match_quality_analytics',
      'get_network_growth',
      'get_network_match_integration',
      'get_network_pulse',
      'get_network_size_distribution',
      'get_onboarding_funnel',
      'get_or_create_tournament_round_chat',
      'get_peer_rating_activity',
      'get_pending_community_members',
      'get_pending_reports_count',
      'get_player_communities',
      'get_player_match_history',
      'get_player_played_games',
      'get_player_reputation_breakdown',
      'get_rating_score_referees',
      'get_referral_leaderboard',
      'get_report_types',
      'get_report_volume',
      'get_reputation_distribution',
      'get_reputation_events',
      'get_reputation_summary',
      'get_resolution_metrics',
      'get_retention_cohort',
      'get_screen_analytics',
      'get_session_metrics',
      'get_sport_activity_comparison',
      'get_sport_distribution',
      'get_sport_popularity',
      'get_top_network_activity',
      'get_tournament_co_organizers',
      'get_user_demographics',
      'get_user_growth_trend',
      'get_utm_signup_stats',
      'get_utm_totals_with_comparison',
      'league_accept_invite',
      'league_approve_member',
      'league_close',
      'league_create',
      'league_get_by_invite_token',
      'league_invite_get_or_create',
      'league_invite_members',
      'league_invite_reset',
      'league_join',
      'league_join_via_invite',
      'league_leave',
      'league_pause',
      'league_reinstate_member',
      'league_remove_member',
      'league_resume',
      'league_revoke_invite',
      'league_suspend_member',
      'league_update',
      'list_utm_campaigns',
      'log_referral_click',
      'lt_event_earnings',
      'lt_pairing_score_context',
      'lt_regenerate_system_organizer_card',
      'lt_run_session_sheet',
      'mark_message_as_delivered',
      'match_organizer_add_custom_option',
      'match_organizer_options',
      'record_review_prompt_shown',
      'record_weekly_checkin',
      'refer_player_to_community',
      'reject_community_member',
      'request_to_join_community',
      'resolve_invitation_targets',
      'review_prompt_eligibility',
      'season_begin_paid_enrollment',
      'season_cancel',
      'season_close',
      'season_create',
      'season_enroll',
      'season_fee_quote',
      'season_open',
      'season_remove_member',
      'season_request_refund',
      'season_update',
      'season_withdraw',
      'seed_org_notification_defaults',
      'session_attach_match',
      'session_cancel',
      'session_confirm_presence',
      'session_create',
      'session_generate_sheet',
      'session_publish',
      'session_publish_sheet',
      'session_record_score',
      'session_regenerate_sheet',
      'session_remind_pending',
      'session_set_match_lock',
      'session_swap_player',
      'session_withdraw_member',
      'set_profile_utm',
      'submit_match_result_for_match',
      'tournament_accept_invite',
      'tournament_add_co_organizer',
      'tournament_approve_registration',
      'tournament_archive',
      'tournament_attach_match',
      'tournament_begin_paid_registration',
      'tournament_cancel',
      'tournament_close_registration',
      'tournament_create',
      'tournament_extend_match_deadline',
      'tournament_forfeit_registration',
      'tournament_generate_bracket',
      'tournament_generate_knockout',
      'tournament_generate_pools',
      'tournament_get_by_invite_token',
      'tournament_invite_get_or_create',
      'tournament_invite_players',
      'tournament_invite_reset',
      'tournament_join_via_invite',
      'tournament_open_registration',
      'tournament_preview_bracket',
      'tournament_preview_pools',
      'tournament_register',
      'tournament_remove_co_organizer',
      'tournament_remove_registration',
      'tournament_reopen_registration',
      'tournament_request_refund',
      'tournament_result_for_share',
      'tournament_revoke_invite',
      'tournament_seed_suggestions',
      'tournament_set_round_deadlines',
      'tournament_set_seeding_mode',
      'tournament_set_seeds',
      'tournament_unarchive',
      'tournament_update',
      'tournament_withdraw',
      'update_admin_setting',
      'withdraw_match_time_suggestion'
    ])
  LOOP
    n := n + 1;
    IF has_function_privilege('anon', fn, 'execute')
       OR NOT has_function_privilege('authenticated', fn, 'execute')
       OR NOT has_function_privilege('service_role', fn, 'execute') THEN
      bad := bad || fn::text || ' ';
    END IF;
  END LOOP;
  ASSERT n >= 159, format('expected at least 159 functions, found %s', n);
  ASSERT bad = '', 'signed-in-only functions with wrong grants: ' || bad;
END
$$;

-- Guest-facing reads stay open.
DO $$
BEGIN
  ASSERT has_function_privilege('anon', 'public.search_facilities_nearby'::regproc, 'execute'), 'guest court search must stay open';
  ASSERT has_function_privilege('anon', 'public.league_waitlist_position'::regproc, 'execute'), 'league_waitlist_position stays open';
END
$$;

SET LOCAL ROLE anon;
DO $$
BEGIN
  PERFORM * FROM public.get_audit_log_stats(7);
  RAISE EXCEPTION 'anon should not call get_audit_log_stats';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END
$$;
RESET ROLE;

ROLLBACK;
