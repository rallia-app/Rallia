/**
 * Types for the send-notification Edge Function
 */

// Notification types (must match database enum)
export type NotificationType =
  | 'match_invitation'
  | 'match_join_request'
  | 'match_join_accepted'
  | 'match_join_rejected'
  | 'match_player_joined'
  | 'match_cancelled'
  | 'match_updated'
  | 'match_starting_soon'
  | 'match_check_in_available'
  | 'match_new_available'
  | 'player_kicked'
  | 'player_left'
  | 'new_message'
  | 'chat'
  | 'rating_verified'
  | 'reminder'
  | 'payment'
  | 'support'
  | 'system'
  | 'feedback_request'
  | 'feedback_reminder'
  | 'score_confirmation'
  // Community notifications
  | 'community_join_request'
  | 'community_join_accepted'
  | 'community_join_rejected'
  // Reference request notifications
  | 'reference_request_received'
  | 'reference_request_accepted'
  | 'reference_request_declined'
  | 'reference_request_dismissed'
  // Organization staff notifications
  | 'booking_created'
  | 'booking_cancelled_by_player'
  | 'booking_modified'
  | 'new_member_joined'
  | 'member_left'
  | 'member_role_changed'
  | 'payment_received'
  | 'payment_failed'
  | 'refund_processed'
  | 'daily_summary'
  | 'weekly_report'
  // Organization member notifications
  | 'booking_confirmed'
  | 'booking_reminder'
  | 'booking_cancelled_by_org'
  | 'membership_approved'
  | 'org_announcement'
  // Match discovery notifications
  | 'match_spot_opened'
  | 'court_booking_nudge'
  | 'recurring_court_opened'
  | 'match_last_minute_spots'
  | 'match_unfilled_recovery'
  | 'play_rhythm_nudge'
  | 'nearby_match_available'
  // Match time-suggestion (counter-proposal) flow
  | 'match_time_suggested'
  | 'match_time_suggestion_accepted'
  | 'match_time_suggestion_declined'
  // Doubles tournament partner flow
  | 'tournament_partner_registered'
  | 'tournament_partner_withdrew'
  // Tournament lifecycle
  | 'tournament_invitation'
  | 'tournament_registration_received'
  | 'tournament_registration_approved'
  | 'tournament_registration_removed'
  | 'tournament_bracket_published'
  | 'tournament_registration_open'
  | 'tournament_registration_closing_soon'
  | 'tournament_match_completed'
  | 'tournament_match_ready'
  | 'tournament_deadline_changed'
  | 'tournament_round_deadline_soon'
  | 'tournament_deadline_extended'
  | 'tournament_match_walkover'
  | 'tournament_match_cancelled'
  | 'tournament_dispute_escalated'
  | 'tournament_updated'
  | 'tournament_cancelled'
  | 'tournament_completed'
  | 'tournament_pool_eliminated'
  | 'tournament_action_required'
  | 'payouts_setup_required'
  | 'session_published'
  | 'session_confirm_reminder'
  | 'season_closed'
  | 'league_invitation'
  | 'league_member_request'
  | 'league_member_approved'
  // Moderation
  | 'account_suspended';

// Organization notification types (subset for org-specific handling)
export type OrgNotificationType =
  | 'booking_created'
  | 'booking_cancelled_by_player'
  | 'booking_modified'
  | 'new_member_joined'
  | 'member_left'
  | 'member_role_changed'
  | 'payment_received'
  | 'payment_failed'
  | 'refund_processed'
  | 'daily_summary'
  | 'weekly_report'
  | 'booking_confirmed'
  | 'booking_reminder'
  | 'booking_cancelled_by_org'
  | 'membership_approved'
  | 'org_announcement';

// List of organization notification types for checking
export const ORG_NOTIFICATION_TYPES: OrgNotificationType[] = [
  'booking_created',
  'booking_cancelled_by_player',
  'booking_modified',
  'new_member_joined',
  'member_left',
  'member_role_changed',
  'payment_received',
  'payment_failed',
  'refund_processed',
  'daily_summary',
  'weekly_report',
  'booking_confirmed',
  'booking_reminder',
  'booking_cancelled_by_org',
  'membership_approved',
  'org_announcement',
];

export type DeliveryChannel = 'email' | 'push' | 'sms';

export type DeliveryStatus =
  | 'pending'
  | 'success'
  | 'failed'
  | 'skipped_preference'
  | 'skipped_missing_contact';

export type NotificationPriority = 'low' | 'normal' | 'high' | 'urgent';

/**
 * Notification record from database trigger
 */
export interface NotificationRecord {
  id: string;
  user_id: string;
  type: NotificationType;
  target_id: string | null;
  title: string;
  body: string | null;
  payload: Record<string, unknown>;
  priority: NotificationPriority;
  scheduled_at: string | null;
  expires_at: string | null;
  read_at: string | null;
  organization_id: string | null;
  created_at: string;
  updated_at: string;
}

/**
 * User contact info for delivery
 */
export interface UserContactInfo {
  email: string | null;
  phone: string | null;
  phone_verified: boolean;
  expo_push_token: string | null;
  push_notifications_enabled: boolean;
  preferred_locale: string;
  account_status: string | null;
  /** 'ok', 'bouncing' or 'complained' (set by resend-webhook). */
  email_status: string;
  /** App heartbeat, written every ~2 min while foregrounded. */
  last_seen_at: string | null;
}

/**
 * Notification preference from database
 */
export interface NotificationPreference {
  notification_type: NotificationType;
  channel: DeliveryChannel;
  enabled: boolean;
}

/**
 * Delivery attempt record to insert
 */
export interface DeliveryAttemptInsert {
  notification_id: string;
  attempt_number: number;
  channel: DeliveryChannel;
  status: DeliveryStatus;
  error_message?: string | null;
  provider_response?: Record<string, unknown> | null;
}

/**
 * Result of a delivery attempt
 */
export interface DeliveryResult {
  channel: DeliveryChannel;
  status: DeliveryStatus;
  errorMessage?: string;
  providerResponse?: Record<string, unknown>;
}

/**
 * Default preferences for each notification type
 */
export const DEFAULT_PREFERENCES: Record<NotificationType, Record<DeliveryChannel, boolean>> = {
  match_invitation: { email: true, push: true, sms: false },
  match_join_request: { email: true, push: true, sms: false },
  match_join_accepted: { email: true, push: true, sms: false },
  match_join_rejected: { email: true, push: true, sms: false },
  match_player_joined: { email: false, push: true, sms: false },
  match_cancelled: { email: true, push: true, sms: true },
  match_updated: { email: false, push: true, sms: false },
  match_starting_soon: { email: false, push: true, sms: true },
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
  player_left: { email: false, push: true, sms: false },
  chat: { email: false, push: true, sms: false },
  new_message: { email: false, push: true, sms: false },
  rating_verified: { email: true, push: true, sms: false },
  reminder: { email: false, push: true, sms: false },
  payment: { email: true, push: true, sms: false },
  support: { email: true, push: false, sms: false },
  system: { email: true, push: false, sms: false },
  feedback_request: { email: true, push: true, sms: false },
  feedback_reminder: { email: true, push: true, sms: false },
  score_confirmation: { email: true, push: true, sms: false },
  // Reference request notifications
  reference_request_received: { email: false, push: true, sms: false },
  reference_request_accepted: { email: false, push: true, sms: false },
  reference_request_declined: { email: false, push: true, sms: false },
  reference_request_dismissed: { email: false, push: true, sms: false },
  // Community notifications
  community_join_request: { email: false, push: true, sms: false },
  community_join_accepted: { email: false, push: true, sms: false },
  community_join_rejected: { email: false, push: true, sms: false },
  // Organization staff notifications - email only by default
  booking_created: { email: true, push: false, sms: false },
  booking_cancelled_by_player: { email: true, push: false, sms: false },
  booking_modified: { email: true, push: false, sms: false },
  new_member_joined: { email: true, push: false, sms: false },
  member_left: { email: true, push: false, sms: false },
  member_role_changed: { email: true, push: false, sms: false },
  payment_received: { email: true, push: false, sms: false },
  payment_failed: { email: true, push: false, sms: true },
  refund_processed: { email: true, push: false, sms: false },
  daily_summary: { email: false, push: false, sms: false },
  weekly_report: { email: true, push: false, sms: false },
  // Organization member notifications
  booking_confirmed: { email: true, push: false, sms: false },
  booking_reminder: { email: true, push: false, sms: true },
  booking_cancelled_by_org: { email: true, push: false, sms: true },
  membership_approved: { email: true, push: false, sms: false },
  org_announcement: { email: true, push: false, sms: false },
  // Match time suggestion — push always on; email matches the high-signal
  // invitation defaults so it lands beside them in the recipient's inbox.
  match_time_suggested: { email: true, push: true, sms: false },
  match_time_suggestion_accepted: { email: true, push: true, sms: false },
  match_time_suggestion_declined: { email: false, push: true, sms: false },
  // Doubles tournament partner flow
  tournament_partner_registered: { email: false, push: true, sms: false },
  tournament_partner_withdrew: { email: false, push: true, sms: false },
  tournament_invitation: { email: true, push: true, sms: false },
  tournament_registration_received: { email: false, push: true, sms: false },
  tournament_registration_approved: { email: false, push: true, sms: false },
  tournament_registration_removed: { email: false, push: true, sms: false },
  tournament_bracket_published: { email: false, push: true, sms: false },
  tournament_registration_open: { email: false, push: true, sms: false },
  tournament_registration_closing_soon: { email: false, push: true, sms: false },
  tournament_match_completed: { email: false, push: true, sms: false },
  tournament_match_ready: { email: false, push: true, sms: false },
  tournament_deadline_changed: { email: false, push: true, sms: false },
  tournament_round_deadline_soon: { email: false, push: true, sms: false },
  tournament_deadline_extended: { email: false, push: true, sms: false },
  tournament_match_walkover: { email: false, push: true, sms: false },
  tournament_match_cancelled: { email: false, push: true, sms: false },
  tournament_dispute_escalated: { email: false, push: true, sms: false },
  tournament_updated: { email: false, push: true, sms: false },
  tournament_cancelled: { email: true, push: true, sms: false },
  tournament_completed: { email: false, push: true, sms: false },
  tournament_pool_eliminated: { email: false, push: true, sms: false },
  tournament_action_required: { email: true, push: true, sms: false },
  payouts_setup_required: { email: true, push: true, sms: false },
  session_published: { email: true, push: true, sms: false },
  session_confirm_reminder: { email: false, push: true, sms: false },
  season_closed: { email: true, push: true, sms: false },
  league_invitation: { email: true, push: true, sms: false },
  league_member_request: { email: false, push: true, sms: false },
  league_member_approved: { email: true, push: true, sms: false },
  account_suspended: { email: true, push: false, sms: false },
};

/**
 * Organization info for branded emails
 */
export interface OrganizationInfo {
  id: string;
  name: string;
  email: string | null;
  website: string | null;
}

/**
 * Check if a notification type is an organization notification
 */
export function isOrgNotification(type: NotificationType): type is OrgNotificationType {
  return ORG_NOTIFICATION_TYPES.includes(type as OrgNotificationType);
}
