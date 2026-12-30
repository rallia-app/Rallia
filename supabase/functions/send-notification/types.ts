/**
 * Types for the send-notification Edge Function
 */

import type { NotificationKind } from '../../../packages/shared-types/src/notificationDefaults.ts';

/** Every kind the app knows: it comes from the shared list of defaults. */
export type NotificationType = NotificationKind;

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
  /** One per phone. */
  expo_push_tokens: string[];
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
