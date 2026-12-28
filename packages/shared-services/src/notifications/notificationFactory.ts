/**
 * Notification Factory
 * Provides type-safe builders for creating notifications.
 * Handles template generation, priority assignment, and i18n support.
 */

import { supabase } from '../supabase';
import { createTranslator, normalizeLocale, defaultLocale } from '@rallia/shared-translations';
import type { Locale } from '@rallia/shared-translations';
import type {
  ExtendedNotificationTypeEnum,
  NotificationPriorityEnum,
  Notification,
  MatchFormatEnum,
} from '@rallia/shared-types';

/**
 * Payload types for different notification categories
 */
export interface MatchNotificationPayload {
  matchId: string;
  matchDate?: string;
  startTime?: string;
  sportName?: string;
  locationName?: string;
  locationAddress?: string;
  latitude?: number;
  longitude?: number;
  playerName?: string;
  playerAvatarUrl?: string;
  hostName?: string;
  spotsLeft?: number | string;
  totalSpots?: number;
  timeUntil?: string;
  updatedFields?: string[];
  matchDurationMinutes?: number;
  /** Suggested start time used by match_time_suggestion notifications. */
  suggestedStartTime?: string;
  /** Optional free-text note attached to a time suggestion. */
  suggestionNote?: string;
}

export interface PlayerNotificationPayload {
  playerId: string;
  playerName: string;
  profilePictureUrl?: string;
  sportName?: string;
  matchId?: string;
  matchDate?: string;
}

export interface MessageNotificationPayload {
  conversationId: string;
  senderName: string;
  messagePreview?: string;
}

export interface RatingNotificationPayload {
  sportName: string;
  ratingSystemName: string;
  ratingValue: string;
}

export interface FeedbackNotificationPayload {
  matchId: string;
  sportName?: string;
  playerName?: string;
  opponentNames?: string; // Pre-formatted: "John" or "John, Jane, and Mike"
  matchDate?: string;
  format?: MatchFormatEnum;
}

export interface ReferenceRequestNotificationPayload {
  requestId: string;
  playerName: string;
  sportName: string;
  ratingLabel?: string;
  playerRatingScoreId?: string;
}

/**
 * Payment / reimbursement notifications from the retired court-fee reimbursement
 * flow. The emitters were removed, but the notification_type_enum values can't be
 * dropped from Postgres, so these payload/template entries stay as dormant config
 * (also renders any historical notifications still in the table).
 */
export interface ReimbursementNotificationPayload {
  matchId?: string;
  fromPlayerId?: string;
  /** Always integer cents — formatters render via Intl.NumberFormat */
  amountCents?: number;
  /** True when the player is the recipient of an expired-refund notification */
  asPlayer?: boolean;
}

/**
 * Union type for all notification payloads
 */
export type NotificationPayload =
  | MatchNotificationPayload
  | PlayerNotificationPayload
  | MessageNotificationPayload
  | RatingNotificationPayload
  | FeedbackNotificationPayload
  | ReferenceRequestNotificationPayload
  | ReimbursementNotificationPayload
  | Record<string, unknown>;

/**
 * Format a human-readable time until a future date
 * Examples: "in 15 minutes", "in 2 hours", "tomorrow at 3:00 PM"
 */
export function formatTimeUntil(targetDate: Date, locale: string = 'en-US'): string {
  const now = new Date();
  const diffMs = targetDate.getTime() - now.getTime();

  if (diffMs < 0) {
    return 'now';
  }

  const diffMinutes = Math.floor(diffMs / (1000 * 60));
  const diffHours = Math.floor(diffMs / (1000 * 60 * 60));
  const diffDays = Math.floor(diffMs / (1000 * 60 * 60 * 24));

  if (diffMinutes < 60) {
    return locale.startsWith('fr')
      ? `dans ${diffMinutes} minute${diffMinutes > 1 ? 's' : ''}`
      : `in ${diffMinutes} minute${diffMinutes > 1 ? 's' : ''}`;
  }

  if (diffHours < 24) {
    return locale.startsWith('fr')
      ? `dans ${diffHours} heure${diffHours > 1 ? 's' : ''}`
      : `in ${diffHours} hour${diffHours > 1 ? 's' : ''}`;
  }

  if (diffDays === 1) {
    const timeStr = targetDate.toLocaleTimeString(locale, {
      hour: 'numeric',
      minute: '2-digit',
    });
    return locale.startsWith('fr') ? `demain à ${timeStr}` : `tomorrow at ${timeStr}`;
  }

  // More than 1 day away
  return targetDate.toLocaleDateString(locale, {
    weekday: 'short',
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  });
}

// Cache for user locales to avoid repeated DB calls
const userLocaleCache = new Map<string, { locale: Locale; timestamp: number }>();
const LOCALE_CACHE_TTL = 5 * 60 * 1000; // 5 minutes

/**
 * Fetch user's preferred locale from the database
 * Uses a short-lived cache to avoid repeated DB calls
 */
async function getUserLocale(userId: string): Promise<Locale> {
  // Check cache first
  const cached = userLocaleCache.get(userId);
  if (cached && Date.now() - cached.timestamp < LOCALE_CACHE_TTL) {
    return cached.locale;
  }

  try {
    const { data, error } = await supabase
      .from('profile')
      .select('preferred_locale')
      .eq('id', userId)
      .single();

    if (error || !data?.preferred_locale) {
      return defaultLocale;
    }

    const locale = normalizeLocale(data.preferred_locale);

    // Cache the result
    userLocaleCache.set(userId, { locale, timestamp: Date.now() });

    return locale;
  } catch {
    return defaultLocale;
  }
}

/**
 * Fetch locales for multiple users at once
 * Returns a map of userId -> locale
 */
async function getUserLocales(userIds: string[]): Promise<Map<string, Locale>> {
  const result = new Map<string, Locale>();
  const uncachedUserIds: string[] = [];

  // Check cache first
  for (const userId of userIds) {
    const cached = userLocaleCache.get(userId);
    if (cached && Date.now() - cached.timestamp < LOCALE_CACHE_TTL) {
      result.set(userId, cached.locale);
    } else {
      uncachedUserIds.push(userId);
    }
  }

  // Fetch uncached locales from database
  if (uncachedUserIds.length > 0) {
    try {
      const { data, error } = await supabase
        .from('profile')
        .select('id, preferred_locale')
        .in('id', uncachedUserIds);

      if (!error && data) {
        for (const profile of data) {
          const locale = normalizeLocale(profile.preferred_locale);
          result.set(profile.id, locale);
          userLocaleCache.set(profile.id, { locale, timestamp: Date.now() });
        }
      }
    } catch {
      // Ignore errors, use default locale
    }
  }

  // Set default for any missing users
  for (const userId of userIds) {
    if (!result.has(userId)) {
      result.set(userId, defaultLocale);
    }
  }

  return result;
}

/**
 * Get translated title for a notification type
 */
function getTranslatedTitle(
  type: ExtendedNotificationTypeEnum,
  locale: Locale,
  payload?: NotificationPayload
): string {
  // Normalize payload to ensure sport names are lowercase
  const normalizedPayload = normalizePayload(payload);
  const t = createTranslator(locale);
  const translationKey = `notifications.messages.${type}.title`;
  const translated = t(translationKey, normalizedPayload as Record<string, string | number>);

  // If translation key was returned (not found), fall back to hardcoded templates
  if (translated === translationKey) {
    return interpolateTemplate(TITLE_TEMPLATES[type] ?? 'Notification', normalizedPayload);
  }

  // Ensure all variables are interpolated (safety check in case translation system missed some)
  return interpolateTemplate(translated, normalizedPayload);
}

/**
 * Get translated body for a notification type
 */
function getTranslatedBody(
  type: ExtendedNotificationTypeEnum,
  locale: Locale,
  payload?: NotificationPayload
): string {
  // Normalize payload to ensure sport names are lowercase
  const normalizedPayload = normalizePayload(payload);

  // Format date and startTime with locale-aware formatting
  const payloadWithFormattedValues = normalizedPayload
    ? {
        ...normalizedPayload,
        matchDate: formatDateForNotification(
          (normalizedPayload as Record<string, unknown>).matchDate as string | undefined,
          locale
        ),
        startTime: formatStartTimeWithPrefix(
          (normalizedPayload as Record<string, unknown>).startTime as string | undefined,
          locale
        ),
        locationName: formatLocationNameWithPrefix(
          (normalizedPayload as Record<string, unknown>).locationName as string | undefined,
          locale
        ),
        // {amount} from amountCents (Stripe JIT reimbursement notifications)
        amount: formatCurrencyFromCents(
          (normalizedPayload as Record<string, unknown>).amountCents as number | undefined,
          locale
        ),
      }
    : normalizedPayload;

  const t = createTranslator(locale);

  // Use body_full variant when game is full (spotsLeft === 0)
  let bodySuffix = 'body';
  if (type === 'match_player_joined') {
    const spots = (payloadWithFormattedValues as Record<string, unknown>)?.spotsLeft;
    if (spots === '0' || spots === 0) {
      bodySuffix = 'body_full';
    }
  }

  const translationKey = `notifications.messages.${type}.${bodySuffix}`;
  const translated = t(
    translationKey,
    payloadWithFormattedValues as Record<string, string | number>
  );

  // If translation key was returned (not found), fall back to hardcoded templates
  if (translated === translationKey) {
    return interpolateTemplate(BODY_TEMPLATES[type] ?? '', payloadWithFormattedValues);
  }

  // Ensure all variables are interpolated (safety check in case translation system missed some)
  return interpolateTemplate(translated, payloadWithFormattedValues);
}

/**
 * Input for creating a notification
 */
export interface CreateNotificationInput {
  /** Type of notification */
  type: ExtendedNotificationTypeEnum;
  /** User ID to send notification to */
  userId: string;
  /** Optional target entity ID (match, player, conversation, etc.) */
  targetId?: string;
  /** Title override (uses template if not provided) */
  title?: string;
  /** Body override (uses template if not provided) */
  body?: string;
  /** Additional payload data */
  payload?: NotificationPayload;
  /** Priority override (uses default for type if not provided) */
  priority?: NotificationPriorityEnum;
  /** Schedule for later delivery */
  scheduledAt?: Date;
  /** Expiration time */
  expiresAt?: Date;
  /** Organization ID for org-context notifications */
  organizationId?: string;
}

/**
 * Default priorities for notification types
 */
const DEFAULT_PRIORITIES: Record<ExtendedNotificationTypeEnum, NotificationPriorityEnum> = {
  // Urgent - immediate attention required
  match_starting_soon: 'urgent',
  match_cancelled: 'urgent',

  // High - important but not time-critical
  match_invitation: 'high',
  match_join_request: 'high',
  match_join_accepted: 'high',
  match_join_rejected: 'high',
  match_player_joined: 'high',
  match_new_available: 'high',
  match_spot_opened: 'high',
  court_booking_nudge: 'high',
  recurring_court_opened: 'high',
  match_last_minute_spots: 'high',
  match_unfilled_recovery: 'high',
  play_rhythm_nudge: 'normal',
  match_completed: 'normal',
  nearby_match_available: 'normal',
  player_kicked: 'high',
  player_left: 'high',

  // Normal - standard notifications
  match_updated: 'normal',
  match_check_in_available: 'high',
  new_message: 'normal',
  chat: 'normal',
  friend_request: 'high',
  rating_verified: 'normal',
  account_suspended: 'high',
  // Community notifications
  community_join_request: 'high',
  community_join_accepted: 'high',
  community_join_rejected: 'normal',
  network_deleted: 'high',
  // Reference request notifications
  reference_request_received: 'high',
  reference_request_accepted: 'normal',
  reference_request_declined: 'normal',
  reference_request_dismissed: 'low',
  payment: 'normal',
  support: 'normal',
  reminder: 'normal',

  // Low - informational
  system: 'low',

  // Feedback - normal priority
  feedback_request: 'normal',
  feedback_reminder: 'normal',
  score_confirmation: 'normal',

  // Organization staff notifications
  booking_created: 'normal',
  booking_cancelled_by_player: 'high',
  booking_modified: 'normal',
  new_member_joined: 'normal',
  member_left: 'normal',
  member_role_changed: 'normal',
  payment_received: 'normal',
  payment_failed: 'high',
  refund_processed: 'normal',
  daily_summary: 'low',
  weekly_report: 'low',

  // Organization member notifications
  booking_confirmed: 'normal',
  booking_reminder: 'high',
  booking_cancelled_by_org: 'high',
  membership_approved: 'normal',
  org_announcement: 'normal',
  admin_broadcast: 'normal',

  // Program notifications
  program_registration_confirmed: 'normal',
  program_registration_cancelled: 'high',
  program_session_reminder: 'high',
  program_session_cancelled: 'high',
  program_waitlist_promoted: 'normal',
  program_payment_due: 'high',
  program_payment_received: 'normal',
  morning_digest: 'low',
  availability_refresh_reminder: 'low',

  // Stripe JIT reimbursement notifications (see supabase/migrations/20260504000001_payouts_notification_enum_values.sql)
  payouts_setup_required: 'high',
  payouts_released: 'normal',
  payouts_expired_refunded: 'high',
  reimbursement_received: 'normal',
  reimbursement_all_received: 'normal',

  // Match time suggestion (counter-proposals from invitees / participants)
  match_time_suggested: 'high',
  match_time_suggestion_accepted: 'high',
  match_time_suggestion_declined: 'normal',
  tournament_partner_registered: 'high',
  tournament_partner_withdrew: 'high',
  // Tournament lifecycle (produced DB-side by triggers; listed for completeness)
  tournament_registration_received: 'normal',
  tournament_invitation: 'high',
  tournament_registration_approved: 'high',
  tournament_registration_removed: 'high',
  tournament_bracket_published: 'high',
  tournament_registration_open: 'normal',
  tournament_registration_closing_soon: 'high',
  tournament_match_ready: 'high',
  tournament_deadline_changed: 'normal',
  tournament_round_deadline_soon: 'high',
  tournament_deadline_extended: 'high',
  tournament_match_walkover: 'high',
  tournament_match_cancelled: 'normal',
  tournament_dispute_escalated: 'high',
  session_score_contested: 'high',
  tournament_match_completed: 'normal',
  tournament_updated: 'normal',
  tournament_cancelled: 'urgent',
  tournament_completed: 'normal',
  tournament_pool_eliminated: 'normal',
  tournament_action_required: 'high',
  session_published: 'normal',
  session_confirm_reminder: 'normal',
  season_closed: 'normal',
  session_cancelled: 'urgent',
  season_cancelled: 'urgent',
  league_invitation: 'high',
  league_member_request: 'normal',
  league_member_approved: 'high',
  league_member_rejected: 'normal',
  season_member_removed: 'high',
};

/**
 * Title templates for notification types
 * Use {variable} for interpolation
 * These are fallbacks when translations are not available
 */
const TITLE_TEMPLATES: Record<ExtendedNotificationTypeEnum, string> = {
  match_invitation: "You've been invited to play!",
  match_join_request: '{playerName} wants to join',
  match_join_accepted: "You're in!",
  match_join_rejected: 'Request declined',
  match_player_joined: 'New player joined!',
  match_new_available: 'New game nearby',
  match_spot_opened: 'A spot opened up!',
  court_booking_nudge: 'Courts are open at {facilityName}',
  recurring_court_opened: 'Courts just opened at {facilityName}',
  match_last_minute_spots: 'Starting soon · {sportName} game',
  match_unfilled_recovery: "Your game didn't fill this time",
  play_rhythm_nudge: 'Your usual slot is open',
  nearby_match_available: 'New match nearby',
  match_cancelled: 'Game cancelled',
  match_updated: 'Game updated',
  match_completed: 'Game completed',
  match_starting_soon: 'Get ready!',
  match_check_in_available: 'Time to check in!',
  player_kicked: 'Removed from game',
  player_left: 'Player left',
  new_message: 'Message from {senderName}',
  chat: 'New message',
  friend_request: 'Friend request',
  rating_verified: 'Rating verified!',
  account_suspended: 'Your Rallia account is suspended',
  // Community notifications
  community_join_request: 'Join request',
  community_join_accepted: 'Request accepted',
  community_join_rejected: 'Request declined',
  network_deleted: 'Network deleted',
  // Reference request notifications
  reference_request_received: 'Reference requested',
  reference_request_accepted: 'Reference provided',
  reference_request_declined: 'Reference declined',
  reference_request_dismissed: 'Reference passed on',
  reminder: 'Game coming up',
  payment: 'Payment update',
  support: 'Message from Rallia',
  system: 'Rallia Update',
  feedback_request: 'How was your game?',
  feedback_reminder: 'Your game still needs a score',
  score_confirmation: 'Confirm your score',

  // Organization staff notifications
  booking_created: 'New Booking',
  booking_cancelled_by_player: 'Booking Cancelled',
  booking_modified: 'Booking Modified',
  new_member_joined: 'New Member',
  member_left: 'Member Left',
  member_role_changed: 'Role Updated',
  payment_received: 'Payment Received',
  payment_failed: 'Payment Failed',
  refund_processed: 'Refund Processed',
  daily_summary: 'Daily Summary',
  weekly_report: 'Weekly Report',

  // Organization member notifications
  booking_confirmed: 'Booking Confirmed',
  booking_reminder: 'Upcoming Booking',
  booking_cancelled_by_org: 'Booking Cancelled',
  membership_approved: 'Membership Approved',
  org_announcement: 'Announcement',
  admin_broadcast: 'Announcement',

  // Program notifications
  program_registration_confirmed: 'Registration Confirmed',
  program_registration_cancelled: 'Registration Cancelled',
  program_session_reminder: 'Session Reminder',
  program_session_cancelled: 'Session Cancelled',
  program_waitlist_promoted: "You're In!",
  program_payment_due: 'Payment Due',
  program_payment_received: 'Payment Received',
  morning_digest: 'Your morning game briefing',
  availability_refresh_reminder: 'Confirm your week',

  // Stripe JIT reimbursement
  payouts_setup_required: 'Reimbursement ready',
  payouts_released: 'Reimbursement on the way',
  payouts_expired_refunded: 'Reimbursement could not be completed',
  reimbursement_received: 'Reimbursement received',
  reimbursement_all_received: 'All reimbursements received',

  // Match time suggestion
  match_time_suggested: 'New time suggested',
  match_time_suggestion_accepted: 'Your time suggestion was accepted',
  match_time_suggestion_declined: 'Your time suggestion was declined',
  tournament_partner_registered: 'Tournament partner',
  tournament_partner_withdrew: 'Team withdrawn',
  // Tournament lifecycle (produced DB-side by triggers; listed for completeness)
  tournament_registration_received: 'New registration request',
  tournament_invitation: 'Tournament invitation',
  tournament_registration_approved: "You're in",
  tournament_registration_removed: 'Removed from tournament',
  tournament_bracket_published: 'Bracket published',
  tournament_registration_open: 'Registration is open · {tournamentName}',
  tournament_registration_closing_soon: 'Last chance · {tournamentName}',
  tournament_match_ready: 'Next match set',
  tournament_deadline_changed: 'Deadline updated',
  tournament_round_deadline_soon: 'Deadline soon',
  // RETIRED: nothing sends this. The copy is neutralised on purpose so it
  // cannot be lifted into a new sender promising time the system no longer
  // grants (unplayed-match-resolution.md, principle 7).
  tournament_deadline_extended: 'Deadline updated',
  tournament_match_walkover: 'Game settled by walkover',
  tournament_match_cancelled: 'Game cancelled',
  tournament_dispute_escalated: 'Dispute needs a ruling',
  session_score_contested: 'Score contested',
  tournament_match_completed: 'Tournament result',
  tournament_updated: 'Tournament updated',
  tournament_cancelled: 'Tournament cancelled',
  tournament_completed: 'Tournament complete',
  tournament_pool_eliminated: 'Run complete',
  tournament_action_required: 'Action needed',
  session_published: 'Session schedule published',
  session_confirm_reminder: 'Confirm your spot',
  season_closed: 'Season closed',
  session_cancelled: 'Session cancelled',
  season_cancelled: 'Season cancelled',
  league_invitation: 'League invitation',
  league_member_request: 'New join request',
  league_member_approved: "You're in",
  league_member_rejected: 'Request declined',
  season_member_removed: "You're no longer in the season",
};

/**
 * Body templates for notification types
 * Use {variable} for interpolation from payload
 * These are fallbacks when translations are not available
 */
const BODY_TEMPLATES: Record<ExtendedNotificationTypeEnum, string> = {
  match_invitation: '{playerName} wants to play {sportName} with you on {matchDate}{startTime}',
  match_join_request: '{playerName} wants to join your {sportName} game on {matchDate}',
  match_join_accepted:
    'Your {sportName} game on {matchDate} at {locationName} is confirmed. See you there!',
  match_join_rejected:
    "Your request to join the {sportName} game wasn't accepted this time. Check out other games near you.",
  match_player_joined: '{playerName} joined your {sportName} game. {spotsLeft} spot(s) left!',
  match_new_available:
    'A new {sportName} game was created in a group you belong to. Tap to view and join!',
  match_spot_opened: 'A spot opened in a {sportName} match{startTime}{locationName}. Join now!',
  court_booking_nudge: "Games with a booked court fill faster. Grab yours while it's open.",
  recurring_court_opened:
    'Booking just opened for your recurring game. Lock in your court before it goes.',
  match_last_minute_spots: 'A game near you starts soon and still has open spots. Tap to join.',
  match_unfilled_recovery: 'It happens. Tap to browse open games and get back out there.',
  play_rhythm_nudge: 'A {sportName} game{locationName} still needs players. Tap to join.',
  nearby_match_available: 'A {sportName} match is available near you{startTime}{locationName}',
  match_cancelled:
    'The {sportName} game on {matchDate} at {locationName} has been cancelled. We hope to see you playing soon!',
  match_updated:
    'Your {sportName} game on {matchDate} has been updated. Check the updated details.',
  match_completed: 'Your {sportName} game has been completed. Great playing!',
  match_starting_soon:
    'Your {sportName} game at {locationName} starts {timeUntil}. Time to warm up!',
  match_check_in_available: 'Check in once you arrive at the venue to confirm your presence.',
  player_kicked:
    "You've been removed from the {sportName} game on {matchDate}. Check out other games near you.",
  player_left: '{playerName} left your {sportName} game. {spotsLeft} spot(s) now open.',
  new_message: '{messagePreview}',
  chat: 'You have a new message waiting for you',
  friend_request: '{playerName} sent you a friend request.',
  account_suspended: 'Write to us at contact@rallia.ca if you think this is a mistake.',
  rating_verified:
    'Congrats! Your {ratingSystemName} rating of {ratingValue} for {sportName} is now verified.',
  // Community notifications
  community_join_request: '{playerName} wants to join {communityName}.',
  community_join_accepted: 'Your request to join {communityName} has been accepted.',
  community_join_rejected: 'Your request to join {communityName} was declined.',
  network_deleted: 'A network you were part of has been deleted.',
  // Reference request notifications
  reference_request_received: '{playerName} would like you to verify their {sportName} rating.',
  reference_request_accepted: '{playerName} verified your {sportName} rating.',
  reference_request_declined: '{playerName} declined to verify your {sportName} rating.',
  reference_request_dismissed:
    "{playerName} passed on your {sportName} rating request. Ask someone you've played with.",
  reminder: "Don't forget your {sportName} game on {matchDate} at {locationName}",
  payment: 'Your payment status has been updated. Tap to view details.',
  support: 'Our support team has sent you a message. Tap to read.',
  system: 'We have an update for you. Tap to learn more.',
  feedback_request:
    "Submit your score and rate your {sportName} game with {opponentNames} while it's fresh!",
  feedback_reminder:
    'Your {sportName} score and rating with {opponentNames} are still pending. Complete them before the deadline.',
  score_confirmation:
    '{playerName} submitted a score for your {sportName} game. Please confirm or correct.',

  // Organization staff notifications
  booking_created: '{playerName} booked {resourceName} on {bookingDate}{startTime}.',
  booking_cancelled_by_player:
    '{playerName} cancelled their booking for {resourceName} on {bookingDate}.',
  booking_modified: '{playerName} modified their booking for {resourceName} on {bookingDate}.',
  new_member_joined: '{memberName} has joined your organization.',
  member_left: '{memberName} has left your organization.',
  member_role_changed: "{memberName}'s role has been changed to {newRole}.",
  payment_received: 'Payment of {amount} received from {playerName}.',
  payment_failed: 'Payment of {amount} from {playerName} failed.',
  refund_processed: 'Refund of {amount} has been processed for {playerName}.',
  daily_summary: 'Your daily activity summary is ready to view.',
  weekly_report: 'Your weekly report is ready to view.',

  // Organization member notifications
  booking_confirmed:
    'Your booking for {resourceName} on {bookingDate}{startTime} has been confirmed.',
  booking_reminder:
    'Reminder: Your booking for {resourceName} is coming up on {bookingDate}{startTime}.',
  booking_cancelled_by_org:
    'Your booking for {resourceName} on {bookingDate} has been cancelled by the organization.',
  membership_approved: 'Your membership at {organizationName} has been approved!',
  org_announcement: '{organizationName}: {message}',
  admin_broadcast: '{message}',

  // Program notifications
  program_registration_confirmed:
    'Your registration for {programName} has been confirmed. See you at the first session!',
  program_registration_cancelled:
    'Your registration for {programName} has been cancelled. Contact the organization if this was unexpected.',
  program_session_reminder:
    'Reminder: Your {programName} session is coming up on {sessionDate} at {startTime}.',
  program_session_cancelled:
    'Your {programName} session on {sessionDate} has been cancelled. Check the program for updates.',
  program_waitlist_promoted:
    "Great news! A spot opened up in {programName} and you've been promoted from the waitlist.",
  program_payment_due:
    'Payment for {programName} is due. Please complete payment to secure your spot.',
  program_payment_received: 'Payment for {programName} has been received. Thank you!',
  morning_digest: 'Upcoming games near you + players to challenge this week.',
  availability_refresh_reminder:
    'Refresh your availability so we can suggest matches that actually fit.',

  // Stripe JIT reimbursement — body templates use {amount} which the renderer
  // formats from amountCents via Intl.NumberFormat for the recipient's locale.
  payouts_setup_required:
    'You have {amount} ready to receive. Verify your bank to get paid (5 min).',
  payouts_released: '{amount} is heading to your bank. It arrives in 1–2 business days.',
  payouts_expired_refunded:
    'A reimbursement of {amount} could not be completed and has been refunded.',
  reimbursement_received: 'A player paid {amount} toward your court cost. ✓',
  reimbursement_all_received: 'Everyone has paid! All reimbursements received.',

  // Match time suggestion
  match_time_suggested:
    '{playerName} suggested {suggestedStartTime} instead for your {sportName} game on {matchDate}.',
  match_time_suggestion_accepted:
    '{hostName} accepted your time change. The {sportName} game on {matchDate} now starts at {suggestedStartTime}.',
  match_time_suggestion_declined:
    'Your suggested time for the {sportName} game on {matchDate} was declined.',
  tournament_partner_registered:
    '{captainName} registered you as their partner for {tournamentName}.',
  tournament_partner_withdrew: '{playerName} withdrew your team from {tournamentName}.',
  // Tournament lifecycle (produced DB-side by triggers; listed for completeness)
  tournament_registration_received: '{registrantName} wants to join {tournamentName}.',
  tournament_invitation: '{inviterName} invited you to {tournamentName}.',
  tournament_registration_approved: 'Your registration for {tournamentName} was approved.',
  tournament_registration_removed: 'An organizer removed you from {tournamentName}.',
  tournament_bracket_published: '{tournamentName}: round 1 vs {opponentName}.',
  tournament_registration_open: 'Spots are limited. Tap to register.',
  tournament_registration_closing_soon:
    'Registration closes soon and spots are limited. Tap to register.',
  tournament_match_ready: '{tournamentName}: round {round} vs {opponentName}.',
  tournament_deadline_changed: '{tournamentName}: the deadline to play your game changed.',
  tournament_round_deadline_soon: '{tournamentName}: your game must be played before the deadline.',
  tournament_deadline_extended: '{tournamentName}: the deadline for your game changed.',
  tournament_match_walkover: '{tournamentName}: your game was settled by walkover.',
  tournament_match_cancelled: '{tournamentName}: your game was cancelled, with nobody at fault.',
  tournament_dispute_escalated: '{tournamentName}: a disputed game awaits your ruling.',
  session_score_contested: '{sessionName}: a contested score awaits your decision.',
  tournament_match_completed: '{tournamentName}: round {round} result recorded.',
  tournament_updated: '{tournamentName}: the dates or venue changed. Check the latest details.',
  tournament_cancelled: '{tournamentName} has been cancelled.',
  tournament_completed: '{tournamentName} has wrapped up. Champion: {championName}.',
  tournament_pool_eliminated:
    '{tournamentName}: your run ends in the pool stage. You finished #{poolRank} in your pool.',
  tournament_action_required: '{tournamentName} is waiting on you.',
  session_published: 'The schedule for {sessionName} is now available.',
  session_confirm_reminder: 'Respond for {sessionName} before your spot is released.',
  season_closed: '{seasonName} has ended. Final standings are in.',
  session_cancelled: '{sessionName} has been cancelled.',
  season_cancelled: '{seasonName} has been cancelled.',
  league_invitation: 'You have a new league invitation.',
  league_member_request: 'A player wants to join your league.',
  league_member_approved: 'Your league membership was approved.',
  league_member_rejected: "Your request to join the league wasn't accepted.",
  season_member_removed: 'An organizer removed you from the season.',
};

/**
 * Format an integer-cents amount as a localized CAD currency string.
 * Used by the Stripe JIT reimbursement notifications.
 *
 *   formatCurrencyFromCents(1500, 'en-US')  → '$15.00'
 *   formatCurrencyFromCents(1500, 'fr-CA')  → '15,00 $'
 *   formatCurrencyFromCents(undefined, ...) → ''   (so absent vars vanish)
 */
function formatCurrencyFromCents(amountCents: number | undefined, locale: Locale): string {
  if (amountCents === undefined || amountCents === null || Number.isNaN(amountCents)) {
    return '';
  }
  try {
    return new Intl.NumberFormat(locale, {
      style: 'currency',
      currency: 'CAD',
      currencyDisplay: 'symbol',
    }).format(amountCents / 100);
  } catch {
    return `$${(amountCents / 100).toFixed(2)}`;
  }
}

/**
 * Normalize sport name to lowercase for consistent display
 */
function normalizeSportName(sportName?: string): string | undefined {
  if (!sportName) return undefined;
  return sportName.toLowerCase().trim();
}

/**
 * Get ordinal suffix for English dates (1st, 2nd, 3rd, 4th, etc.)
 */
function getOrdinalSuffix(day: number): string {
  if (day > 3 && day < 21) return 'th';
  switch (day % 10) {
    case 1:
      return 'st';
    case 2:
      return 'nd';
    case 3:
      return 'rd';
    default:
      return 'th';
  }
}

/**
 * Format date in locale-aware format
 * English: "January 5th"
 * French: "5 janvier"
 */
function formatDateForNotification(dateStr: string | undefined, locale: Locale): string {
  if (!dateStr) return '';

  try {
    // Parse date string (handles YYYY-MM-DD format)
    // Use UTC to avoid timezone shifts when parsing date-only strings
    let date: Date;
    if (dateStr.includes('T')) {
      date = new Date(dateStr);
    } else {
      // For YYYY-MM-DD format, parse components directly to avoid timezone issues
      const [year, month, day] = dateStr.split('-').map(Number);
      date = new Date(Date.UTC(year, month - 1, day, 12, 0, 0));
    }

    if (isNaN(date.getTime())) {
      // If parsing fails, return original string
      return dateStr;
    }

    if (locale.startsWith('fr')) {
      // French format: "5 janvier"
      const formatter = new Intl.DateTimeFormat('fr-CA', {
        day: 'numeric',
        month: 'long',
        timeZone: 'UTC', // Use UTC to avoid timezone shifts
      });
      return formatter.format(date);
    } else {
      // English format: "January 5th"
      // Use UTC date components to avoid timezone shifts
      const utcMonth = date.getUTCMonth();
      const utcDay = date.getUTCDate();

      const month = new Date(Date.UTC(2000, utcMonth, 1)).toLocaleDateString('en-US', {
        month: 'long',
        timeZone: 'UTC',
      });
      const ordinal = getOrdinalSuffix(utcDay);
      return `${month} ${utcDay}${ordinal}`;
    }
  } catch (error) {
    // If formatting fails, return original string
    return dateStr;
  }
}

/**
 * Format startTime with locale-aware prefix for translation
 */
function formatStartTimeWithPrefix(startTime: string | undefined, locale: Locale): string {
  if (!startTime) return '';
  // Extract just the time part (HH:MM) if it includes date
  const timeOnly = startTime.includes('T')
    ? startTime.split('T')[1]?.slice(0, 5) || startTime.slice(0, 5)
    : startTime.slice(0, 5);

  // Format with locale-appropriate prefix
  // English: " at 14:30", French: " à 14:30"
  if (locale.startsWith('fr')) {
    return ` à ${timeOnly}`;
  }
  return ` at ${timeOnly}`;
}

/**
 * Format locationName with locale-aware prefix for translation
 * Returns empty string when locationName is absent so the template renders cleanly.
 */
function formatLocationNameWithPrefix(locationName: string | undefined, locale: Locale): string {
  if (!locationName) return '';
  if (locale.startsWith('fr')) {
    return ` à ${locationName}`;
  }
  return ` at ${locationName}`;
}

/**
 * Normalize payload to ensure sport names are lowercase
 */
function normalizePayload(payload?: NotificationPayload): NotificationPayload | undefined {
  if (!payload) return payload;
  const normalized = { ...payload } as Record<string, unknown>;
  if (normalized.sportName) {
    normalized.sportName = normalizeSportName(normalized.sportName as string);
  }
  return normalized as NotificationPayload;
}

/**
 * Interpolate template variables with payload values
 * Handles optional variables by replacing with empty string if undefined
 */
function interpolateTemplate(template: string, payload?: NotificationPayload): string {
  if (!payload) return template;

  return template.replace(/\{(\w+)\}/g, (match, key) => {
    const value = (payload as Record<string, unknown>)[key];
    if (value !== undefined && value !== null && value !== '') {
      return String(value);
    }
    // For optional variables like startTime, return empty string instead of placeholder
    // This allows translations to conditionally include parts like "at {startTime}"
    return '';
  });
}

/**
 * Create a notification in the database using RPC to bypass RLS
 * Fetches user's preferred locale to generate localized title and body
 */
export async function createNotification(input: CreateNotificationInput): Promise<Notification> {
  const {
    type,
    userId,
    targetId,
    title,
    body,
    payload,
    priority,
    scheduledAt,
    expiresAt,
    organizationId,
  } = input;

  // Normalize payload to ensure sport names are lowercase
  const normalizedPayload = normalizePayload(payload);

  // Fetch user's preferred locale for translations
  const userLocale = await getUserLocale(userId);

  // Generate title and body from translations if not provided
  const finalTitle = title ?? getTranslatedTitle(type, userLocale, normalizedPayload);
  const finalBody = body ?? getTranslatedBody(type, userLocale, normalizedPayload);
  const finalPriority = priority ?? DEFAULT_PRIORITIES[type] ?? 'normal';

  // Use RPC function to bypass RLS (SECURITY DEFINER)
  const { data, error } = await supabase.rpc('insert_notification', {
    p_user_id: userId,
    p_type: type,
    p_target_id: targetId ?? null,
    p_title: finalTitle,
    p_body: finalBody ?? null,
    p_payload: normalizedPayload ?? {},
    p_priority: finalPriority,
    p_scheduled_at: scheduledAt?.toISOString() ?? null,
    p_expires_at: expiresAt?.toISOString() ?? null,
    p_organization_id: organizationId ?? null,
  });

  if (error) {
    throw new Error(`Failed to create notification: ${error.message}`);
  }

  return data as Notification;
}

/**
 * Create multiple notifications at once (for batch operations)
 * Uses RPC function to bypass RLS
 * Fetches all users' preferred locales to generate localized notifications
 */
export async function createNotifications(
  inputs: CreateNotificationInput[]
): Promise<Notification[]> {
  // Fetch all user locales at once for efficiency
  const userIds = [...new Set(inputs.map(input => input.userId))];
  const userLocales = await getUserLocales(userIds);

  const insertData = inputs.map(input => {
    const {
      type,
      userId,
      targetId,
      title,
      body,
      payload,
      priority,
      scheduledAt,
      expiresAt,
      organizationId,
    } = input;

    // Normalize payload to ensure sport names are lowercase
    const normalizedPayload = normalizePayload(payload);

    const userLocale = userLocales.get(userId) ?? defaultLocale;
    const finalTitle = title ?? getTranslatedTitle(type, userLocale, normalizedPayload);
    const finalBody = body ?? getTranslatedBody(type, userLocale, normalizedPayload);
    const finalPriority = priority ?? DEFAULT_PRIORITIES[type] ?? 'normal';

    return {
      user_id: userId,
      type,
      target_id: targetId ?? null,
      title: finalTitle,
      body: finalBody,
      payload: normalizedPayload ?? {},
      priority: finalPriority,
      scheduled_at: scheduledAt?.toISOString() ?? null,
      expires_at: expiresAt?.toISOString() ?? null,
      organization_id: organizationId ?? null,
    };
  });

  // Use RPC function to bypass RLS (SECURITY DEFINER)
  const { data, error } = await supabase.rpc('insert_notifications', {
    p_notifications: insertData,
  });

  if (error) {
    throw new Error(`Failed to create notifications: ${error.message}`);
  }

  return (data ?? []) as Notification[];
}

// ============================================================================
// CONVENIENCE BUILDERS
// Type-safe helper functions for common notification types
// ============================================================================

/** Optional enrichment fields for match notifications */
export interface MatchNotificationExtras {
  startTime?: string;
  locationAddress?: string;
  latitude?: number;
  longitude?: number;
  playerAvatarUrl?: string;
  matchDurationMinutes?: number;
}

/**
 * Notify a host that someone wants to join their match
 */
export async function notifyMatchJoinRequest(
  hostUserId: string,
  matchId: string,
  playerName: string,
  sportName?: string,
  matchDate?: string,
  extras?: MatchNotificationExtras
): Promise<Notification> {
  return createNotification({
    type: 'match_join_request',
    userId: hostUserId,
    targetId: matchId,
    payload: { matchId, playerName, sportName, matchDate, ...extras },
  });
}

/**
 * Notify a player that their join request was accepted
 */
export async function notifyJoinRequestAccepted(
  playerUserId: string,
  matchId: string,
  matchDate?: string,
  startTime?: string,
  sportName?: string,
  locationName?: string,
  hostName?: string,
  extras?: MatchNotificationExtras
): Promise<Notification> {
  return createNotification({
    type: 'match_join_accepted',
    userId: playerUserId,
    targetId: matchId,
    payload: { matchId, matchDate, startTime, sportName, locationName, hostName, ...extras },
  });
}

/**
 * Notify a player that their join request was rejected
 */
export async function notifyJoinRequestRejected(
  playerUserId: string,
  matchId: string,
  sportName?: string,
  matchDate?: string
): Promise<Notification> {
  return createNotification({
    type: 'match_join_rejected',
    userId: playerUserId,
    targetId: matchId,
    payload: { matchId, sportName, matchDate },
  });
}

/**
 * Notify match host and participants that a new player has joined (for open access matches)
 * Uses user's preferred locale for translations
 */
export async function notifyPlayerJoined(
  recipientUserIds: string[],
  matchId: string,
  playerName: string,
  sportName?: string,
  matchDate?: string,
  locationName?: string,
  spotsLeft?: number,
  extras?: MatchNotificationExtras
): Promise<Notification[]> {
  // Title and body will be generated from translations in createNotifications
  // based on each user's preferred locale
  return createNotifications(
    recipientUserIds.map(userId => ({
      type: 'match_player_joined' as const,
      userId,
      targetId: matchId,
      payload: {
        matchId,
        playerName,
        sportName,
        matchDate,
        locationName,
        spotsLeft: spotsLeft !== undefined ? String(spotsLeft) : undefined,
        ...extras,
      },
    }))
  );
}

/**
 * Notify all participants that a match was cancelled
 */
export async function notifyMatchCancelled(
  participantUserIds: string[],
  matchId: string,
  matchDate: string,
  sportName: string,
  startTime?: string,
  locationName?: string
): Promise<Notification[]> {
  return createNotifications(
    participantUserIds.map(userId => ({
      type: 'match_cancelled' as const,
      userId,
      targetId: matchId,
      payload: { matchId, matchDate, startTime, sportName, locationName },
    }))
  );
}

/**
 * Notify all participants that a match was updated
 * Uses original (pre-update) match details so the notification references the date
 * the participants originally knew about, not the newly changed date.
 */
export async function notifyMatchUpdated(
  participantUserIds: string[],
  matchId: string,
  updatedFields?: string[],
  originalDetails?: { sportName?: string; matchDate?: string; startTime?: string }
): Promise<Notification[]> {
  let sportName = originalDetails?.sportName;
  let matchDate = originalDetails?.matchDate;
  let startTime = originalDetails?.startTime;

  // Fallback: fetch from DB if original details not provided (backwards compatibility)
  if (!sportName && !matchDate && !startTime) {
    const { data: matchDetails } = await supabase
      .from('match')
      .select(
        `
        sport:sport_id (name),
        match_date,
        start_time
      `
      )
      .eq('id', matchId)
      .single();

    const rawSportName = (matchDetails?.sport as { name?: string } | null)?.name;
    sportName = rawSportName ? normalizeSportName(rawSportName) : undefined;
    matchDate = matchDetails?.match_date;
    startTime = matchDetails?.start_time;
  } else {
    sportName = sportName ? normalizeSportName(sportName) : undefined;
  }

  // Extract time in HH:MM format for notification (formatting will be done in getTranslatedBody)
  const formattedStartTime = startTime ? startTime.slice(0, 5) : undefined;

  return createNotifications(
    participantUserIds.map(userId => ({
      type: 'match_updated' as const,
      userId,
      targetId: matchId,
      payload: {
        matchId,
        updatedFields,
        sportName,
        matchDate,
        startTime: formattedStartTime,
      },
    }))
  );
}

/**
 * Notify participants that a match is starting soon
 */
export async function notifyMatchStartingSoon(
  participantUserIds: string[],
  matchId: string,
  sportName: string,
  locationName?: string,
  timeUntil?: string,
  extras?: MatchNotificationExtras
): Promise<Notification[]> {
  return createNotifications(
    participantUserIds.map(userId => ({
      type: 'match_starting_soon' as const,
      userId,
      targetId: matchId,
      payload: { matchId, sportName, locationName, timeUntil, ...extras },
    }))
  );
}

/**
 * Notify a player they were kicked from a match
 */
export async function notifyPlayerKicked(
  playerUserId: string,
  matchId: string,
  sportName?: string,
  matchDate?: string,
  startTime?: string
): Promise<Notification> {
  return createNotification({
    type: 'player_kicked',
    userId: playerUserId,
    targetId: matchId,
    payload: { matchId, sportName, matchDate, startTime },
  });
}

/**
 * Notify match host and participants that a player has left the match
 * Uses user's preferred locale for translations
 */
export async function notifyPlayerLeft(
  recipientUserIds: string[],
  matchId: string,
  playerName: string,
  sportName?: string,
  spotsLeft?: number
): Promise<Notification[]> {
  // Title and body will be generated from translations in createNotifications
  // based on each user's preferred locale
  return createNotifications(
    recipientUserIds.map(userId => ({
      type: 'player_left' as const,
      userId,
      targetId: matchId,
      payload: {
        matchId,
        playerName,
        sportName,
        spotsLeft: spotsLeft !== undefined ? String(spotsLeft) : undefined,
      },
    }))
  );
}

/**
 * Notify a player they received a match invitation
 */
export async function notifyMatchInvitation(
  playerUserId: string,
  matchId: string,
  inviterName: string,
  sportName: string,
  matchDate: string,
  startTime?: string,
  locationName?: string,
  extras?: MatchNotificationExtras
): Promise<Notification> {
  return createNotification({
    type: 'match_invitation',
    userId: playerUserId,
    targetId: matchId,
    payload: {
      matchId,
      playerName: inviterName,
      sportName,
      matchDate,
      startTime,
      locationName,
      ...extras,
    },
  });
}

/**
 * Notify a player about a new message
 */
export async function notifyNewMessage(
  playerUserId: string,
  conversationId: string,
  senderName: string,
  messagePreview?: string
): Promise<Notification> {
  return createNotification({
    type: 'new_message',
    userId: playerUserId,
    targetId: conversationId,
    payload: { conversationId, senderName, messagePreview },
  });
}

/**
 * Notify a player that their rating was verified
 */
export async function notifyRatingVerified(
  playerUserId: string,
  sportName: string,
  ratingSystemName: string,
  ratingValue: string
): Promise<Notification> {
  return createNotification({
    type: 'rating_verified',
    userId: playerUserId,
    payload: { sportName, ratingSystemName, ratingValue },
  });
}

/**
 * Request feedback from a player about their match experience
 * @param opponentNames - Pre-formatted string: "John" for singles or "John, Jane, and Mike" for doubles
 */
export async function notifyFeedbackRequest(
  playerUserId: string,
  matchId: string,
  sportName: string,
  opponentNames?: string,
  matchDate?: string,
  format?: MatchFormatEnum
): Promise<Notification> {
  return createNotification({
    type: 'feedback_request',
    userId: playerUserId,
    targetId: matchId,
    payload: { matchId, sportName, opponentNames, matchDate, format },
  });
}

/**
 * Send a feedback reminder to a player who hasn't completed their feedback
 * @param opponentNames - Pre-formatted string: "John" for singles or "John, Jane, and Mike" for doubles
 */
export async function notifyFeedbackReminder(
  playerUserId: string,
  matchId: string,
  sportName: string,
  opponentNames?: string,
  matchDate?: string,
  format?: MatchFormatEnum
): Promise<Notification> {
  return createNotification({
    type: 'feedback_reminder',
    userId: playerUserId,
    targetId: matchId,
    payload: { matchId, sportName, opponentNames, matchDate, format },
  });
}

/**
 * Notify opponents that a match score was submitted and needs confirmation
 */
export async function notifyScoreConfirmation(
  opponentUserIds: string[],
  matchId: string,
  playerName: string,
  sportName?: string,
  matchDate?: string
): Promise<Notification[]> {
  return createNotifications(
    opponentUserIds.map(userId => ({
      type: 'score_confirmation' as const,
      userId,
      targetId: matchId,
      payload: { matchId, playerName, sportName, matchDate },
    }))
  );
}

/**
 * Notify waitlisted players that a spot opened up in a match
 */
export async function notifyMatchSpotOpened(
  recipientUserIds: string[],
  matchId: string,
  sportName?: string,
  extras?: MatchNotificationExtras & { startTime?: string; locationName?: string }
): Promise<Notification[]> {
  return createNotifications(
    recipientUserIds.map(userId => ({
      type: 'match_spot_opened' as const,
      userId,
      targetId: matchId,
      payload: {
        matchId,
        sportName,
        startTime: extras?.startTime,
        locationName: extras?.locationName,
        ...extras,
      },
    }))
  );
}

/**
 * Notify nearby players that a new match is available near them
 */
export async function notifyNearbyMatchAvailable(
  recipientUserIds: string[],
  matchId: string,
  sportName?: string,
  extras?: MatchNotificationExtras & { startTime?: string; locationName?: string }
): Promise<Notification[]> {
  return createNotifications(
    recipientUserIds.map(userId => ({
      type: 'nearby_match_available' as const,
      userId,
      targetId: matchId,
      payload: {
        matchId,
        sportName,
        startTime: extras?.startTime,
        locationName: extras?.locationName,
        ...extras,
      },
    }))
  );
}

/**
 * Notify a player about a match reminder
 */
export async function notifyReminder(
  playerUserId: string,
  matchId: string,
  sportName: string,
  matchDate: string,
  locationName?: string,
  extras?: MatchNotificationExtras
): Promise<Notification> {
  return createNotification({
    type: 'reminder',
    userId: playerUserId,
    targetId: matchId,
    payload: { matchId, sportName, matchDate, locationName, ...extras },
  });
}

/**
 * Notify a referee that someone has requested them to verify a rating
 */
export async function notifyReferenceRequestReceived(
  refereeUserId: string,
  requestId: string,
  requesterName: string,
  sportName: string,
  ratingLabel?: string,
  playerRatingScoreId?: string
): Promise<Notification> {
  return createNotification({
    type: 'reference_request_received',
    userId: refereeUserId,
    targetId: requestId,
    payload: {
      requestId,
      playerName: requesterName,
      sportName,
      ratingLabel,
      playerRatingScoreId,
    },
  });
}

/**
 * Notify a requester that their reference request was responded to
 */
export async function notifyReferenceRequestResponded(
  requesterUserId: string,
  requestId: string,
  refereeName: string,
  sportName: string,
  status: 'completed' | 'declined' | 'dismissed',
  ratingLabel?: string,
  ratingSupported?: boolean,
  responseMessage?: string | null
): Promise<Notification> {
  const type =
    status === 'completed'
      ? 'reference_request_accepted'
      : status === 'dismissed'
        ? 'reference_request_dismissed'
        : 'reference_request_declined';

  return createNotification({
    type,
    userId: requesterUserId,
    targetId: requestId,
    payload: {
      requestId,
      playerName: refereeName,
      sportName,
      ratingLabel,
      ratingSupported,
      responseMessage,
    },
  });
}

/**
 * Notify the match creator that someone proposed a different start time.
 * Push priority is `high` so the creator can react before the player gives up.
 */
export async function notifyMatchTimeSuggested(
  hostUserId: string,
  matchId: string,
  suggesterName: string,
  suggestedStartTime: string,
  matchDate?: string,
  sportName?: string,
  suggestionNote?: string
): Promise<Notification> {
  // Strip any trailing seconds so HH:MM:SS becomes HH:MM for the body template.
  const trimmedTime =
    suggestedStartTime.length > 5 ? suggestedStartTime.slice(0, 5) : suggestedStartTime;
  return createNotification({
    type: 'match_time_suggested',
    userId: hostUserId,
    targetId: matchId,
    payload: {
      matchId,
      playerName: suggesterName,
      suggestedStartTime: trimmedTime,
      matchDate,
      sportName,
      suggestionNote,
    },
  });
}

/**
 * Notify the suggester that the host accepted their time change.
 * The follow-up `notifyMatchUpdated` broadcast still fires for every other
 * joined participant via the match-update path.
 */
export async function notifyMatchTimeSuggestionAccepted(
  suggesterUserId: string,
  matchId: string,
  newStartTime: string,
  matchDate?: string,
  sportName?: string,
  hostName?: string
): Promise<Notification> {
  const trimmedTime = newStartTime.length > 5 ? newStartTime.slice(0, 5) : newStartTime;
  return createNotification({
    type: 'match_time_suggestion_accepted',
    userId: suggesterUserId,
    targetId: matchId,
    payload: {
      matchId,
      suggestedStartTime: trimmedTime,
      matchDate,
      sportName,
      hostName,
    },
  });
}

/**
 * Notify the suggester that the host declined their time change. The match
 * itself was not modified — the suggester can still join the original window.
 */
export async function notifyMatchTimeSuggestionDeclined(
  suggesterUserId: string,
  matchId: string,
  matchDate?: string,
  sportName?: string,
  hostName?: string
): Promise<Notification> {
  return createNotification({
    type: 'match_time_suggestion_declined',
    userId: suggesterUserId,
    targetId: matchId,
    payload: {
      matchId,
      matchDate,
      sportName,
      hostName,
    },
  });
}

/**
 * Notification factory object for grouped exports
 */
export const notificationFactory = {
  // Core functions
  create: createNotification,
  createBatch: createNotifications,

  // Match lifecycle
  matchJoinRequest: notifyMatchJoinRequest,
  joinRequestAccepted: notifyJoinRequestAccepted,
  joinRequestRejected: notifyJoinRequestRejected,
  playerJoined: notifyPlayerJoined,
  playerLeft: notifyPlayerLeft,
  matchCancelled: notifyMatchCancelled,
  matchUpdated: notifyMatchUpdated,
  matchStartingSoon: notifyMatchStartingSoon,
  matchInvitation: notifyMatchInvitation,
  playerKicked: notifyPlayerKicked,
  matchSpotOpened: notifyMatchSpotOpened,
  nearbyMatchAvailable: notifyNearbyMatchAvailable,
  feedbackRequest: notifyFeedbackRequest,
  feedbackReminder: notifyFeedbackReminder,
  scoreConfirmation: notifyScoreConfirmation,
  reminder: notifyReminder,

  // Social
  newMessage: notifyNewMessage,
  ratingVerified: notifyRatingVerified,

  // Reference requests
  referenceRequestReceived: notifyReferenceRequestReceived,
  referenceRequestResponded: notifyReferenceRequestResponded,

  // Match time suggestion
  matchTimeSuggested: notifyMatchTimeSuggested,
  matchTimeSuggestionAccepted: notifyMatchTimeSuggestionAccepted,
  matchTimeSuggestionDeclined: notifyMatchTimeSuggestionDeclined,

  // Utilities
  formatTimeUntil,
};

export default notificationFactory;
