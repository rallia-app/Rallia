/**
 * Channels each notification kind uses until the player chooses otherwise.
 * The only list: the app settings, the web admin and the send-notification
 * Edge Function all read it. Keep this file free of imports so Deno can load it.
 */
export const NOTIFICATION_DEFAULTS = {
  // Match types - email and push on, sms off by default
  match_invitation: { email: true, push: true, sms: false },
  match_join_request: { email: true, push: true, sms: false },
  match_join_accepted: { email: true, push: true, sms: false },
  match_join_rejected: { email: true, push: true, sms: false },
  match_player_joined: { email: false, push: true, sms: false }, // Push only for player joins
  match_cancelled: { email: true, push: true, sms: true }, // SMS for cancellations
  match_updated: { email: false, push: true, sms: false },
  match_starting_soon: { email: false, push: true, sms: true }, // SMS for reminders
  match_check_in_available: { email: true, push: true, sms: false },
  match_new_available: { email: false, push: true, sms: false },
  match_spot_opened: { email: false, push: true, sms: false },
  court_booking_nudge: { email: false, push: true, sms: false },
  recurring_court_opened: { email: false, push: true, sms: false },
  match_last_minute_spots: { email: false, push: true, sms: false },
  match_unfilled_recovery: { email: false, push: true, sms: false },
  play_rhythm_nudge: { email: false, push: true, sms: false },
  nearby_match_available: { email: false, push: true, sms: false },
  player_kicked: { email: true, push: true, sms: false },
  player_left: { email: false, push: true, sms: false }, // Push only for player leaves
  match_completed: { email: true, push: true, sms: false },
  // Social types - push only by default
  chat: { email: false, push: true, sms: false },
  new_message: { email: false, push: true, sms: false },
  friend_request: { email: true, push: true, sms: false },
  rating_verified: { email: true, push: true, sms: false },
  account_suspended: { email: true, push: false, sms: false },
  // Community types
  community_join_request: { email: true, push: true, sms: false },
  community_join_accepted: { email: true, push: true, sms: false },
  community_join_rejected: { email: true, push: true, sms: false },
  network_deleted: { email: true, push: true, sms: false },
  // Reference request types
  reference_request_received: { email: true, push: true, sms: false },
  reference_request_accepted: { email: true, push: true, sms: false },
  reference_request_declined: { email: true, push: true, sms: false },
  reference_request_dismissed: { email: false, push: true, sms: false },
  // System types - email only by default
  reminder: { email: false, push: true, sms: false },
  payment: { email: true, push: true, sms: false },
  support: { email: true, push: false, sms: false },
  system: { email: true, push: false, sms: false },
  // Feedback types - both email and push for feedback reminders
  feedback_request: { email: true, push: true, sms: false },
  feedback_reminder: { email: true, push: true, sms: false },
  score_confirmation: { email: true, push: true, sms: false },
  // Organization staff notifications - email only by default
  booking_created: { email: true, push: false, sms: false },
  booking_cancelled_by_player: { email: true, push: false, sms: false },
  booking_modified: { email: true, push: false, sms: false },
  new_member_joined: { email: true, push: false, sms: false },
  member_left: { email: true, push: false, sms: false },
  member_role_changed: { email: true, push: false, sms: false },
  payment_received: { email: true, push: false, sms: false },
  payment_failed: { email: true, push: false, sms: true }, // SMS for payment failures
  refund_processed: { email: true, push: false, sms: false },
  daily_summary: { email: false, push: false, sms: false }, // Opt-in
  weekly_report: { email: true, push: false, sms: false },
  // Organization member notifications - email only by default
  booking_confirmed: { email: true, push: false, sms: false },
  booking_reminder: { email: true, push: false, sms: true }, // SMS for reminders
  booking_cancelled_by_org: { email: true, push: false, sms: true }, // SMS for cancellations
  membership_approved: { email: true, push: false, sms: false },
  org_announcement: { email: true, push: false, sms: false },
  admin_broadcast: { email: true, push: false, sms: false }, // broadcasts are email-only
  // Program notifications
  program_registration_confirmed: { email: true, push: true, sms: false },
  program_registration_cancelled: { email: true, push: true, sms: true }, // SMS for cancellations
  program_session_reminder: { email: false, push: true, sms: true }, // SMS for reminders
  program_session_cancelled: { email: true, push: true, sms: true }, // SMS for cancellations
  program_waitlist_promoted: { email: true, push: true, sms: false },
  program_payment_due: { email: true, push: true, sms: false },
  program_payment_received: { email: true, push: false, sms: false },
  // Morning digest email — opt-in by default; user can disable via the
  // unsubscribe link in the footer or the in-app notification preferences.
  morning_digest: { email: true, push: false, sms: false },
  // Check-in reminder: every 3 days while the check-in is overdue.
  availability_refresh_reminder: { email: false, push: false, sms: false },
  // Stripe JIT reimbursement notifications — money matters, push always on,
  // email for the high-priority "set up payouts" prompt so it's not missed.
  payouts_setup_required: { email: true, push: true, sms: false },
  payouts_released: { email: false, push: true, sms: false },
  payouts_expired_refunded: { email: true, push: true, sms: false },
  reimbursement_received: { email: false, push: true, sms: false },
  reimbursement_all_received: { email: false, push: true, sms: false },
  // Match time suggestion — push always on; email matches the high-signal
  // match_invitation / match_join_request defaults so it lands beside them.
  match_time_suggested: { email: true, push: true, sms: false },
  match_time_suggestion_accepted: { email: true, push: true, sms: false },
  match_time_suggestion_declined: { email: false, push: true, sms: false },
  tournament_partner_registered: { email: false, push: true, sms: false },
  tournament_partner_withdrew: { email: false, push: true, sms: false },
  // Leagues & Tournaments: e-mail for what a player must not miss (removed, cancelled, decided)
  tournament_registration_received: { email: false, push: true, sms: false },
  tournament_invitation: { email: true, push: true, sms: false },
  tournament_registration_approved: { email: true, push: true, sms: false },
  tournament_registration_removed: { email: true, push: true, sms: false },
  tournament_bracket_published: { email: false, push: true, sms: false },
  tournament_registration_open: { email: false, push: true, sms: false },
  tournament_registration_closing_soon: { email: false, push: true, sms: false },
  tournament_match_completed: { email: false, push: true, sms: false },
  tournament_match_ready: { email: false, push: true, sms: false },
  tournament_deadline_changed: { email: false, push: true, sms: false },
  tournament_round_deadline_soon: { email: false, push: true, sms: false },
  tournament_deadline_extended: { email: false, push: true, sms: false },
  tournament_match_walkover: { email: true, push: true, sms: false },
  tournament_match_cancelled: { email: false, push: true, sms: false },
  tournament_dispute_escalated: { email: true, push: true, sms: false },
  tournament_updated: { email: false, push: true, sms: false },
  tournament_cancelled: { email: true, push: true, sms: false },
  tournament_completed: { email: false, push: true, sms: false },
  tournament_pool_eliminated: { email: false, push: true, sms: false },
  tournament_action_required: { email: true, push: true, sms: false },
  session_score_contested: { email: true, push: true, sms: false },
  session_published: { email: true, push: true, sms: false },
  session_confirm_reminder: { email: false, push: true, sms: false },
  season_closed: { email: true, push: true, sms: false },
  session_cancelled: { email: true, push: true, sms: false },
  season_cancelled: { email: true, push: true, sms: false },
  league_invitation: { email: true, push: true, sms: false },
  league_member_request: { email: false, push: true, sms: false },
  league_member_approved: { email: true, push: true, sms: false },
  league_member_rejected: { email: true, push: true, sms: false },
  season_member_removed: { email: true, push: true, sms: false },
} satisfies Record<string, { email: boolean; push: boolean; sms: boolean }>;

/** Every notification kind that has a default. */
export type NotificationKind = keyof typeof NOTIFICATION_DEFAULTS;

/** Kinds that stay in the app's notification list, whatever the player's settings say. */
export const BELL_ONLY_KINDS: readonly string[] = [
  'availability_refresh_reminder',
] satisfies NotificationKind[];
