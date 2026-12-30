/**
 * Push Handler for Notification Delivery
 * Uses Expo Push Notification API to send push notifications
 */

import type { SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2';

import { isPhoneGone, readTickets } from '../../_shared/push-tickets.ts';
import type { NotificationRecord, DeliveryResult } from '../types.ts';

const EXPO_PUSH_URL = 'https://exp.host/--/api/v2/push/send';

/** Forget a phone that can no longer be reached; the others stay. */
async function forgetPhone(supabase: SupabaseClient, pushToken: string): Promise<void> {
  const { error } = await supabase.from('player_push_device').delete().eq('push_token', pushToken);
  if (error) {
    console.error('Failed to forget a phone:', error);
  } else {
    console.log('Forgot a phone that no longer gets pushes');
  }
}

/**
 * Get iOS category identifier for notification actions
 */
function getCategoryId(type: string): string | undefined {
  switch (type) {
    case 'match_invitation':
    case 'match_join_request':
      return 'match_action'; // Can have Accept/Decline actions
    case 'community_join_request':
      return 'community_action'; // Can have Accept/Decline actions
    case 'feedback_request':
      return 'feedback_action'; // Can have Rate action
    case 'new_message':
    case 'chat':
      return 'message_action'; // Can have Reply action
    default:
      return undefined;
  }
}

/**
 * Optional locale-rendered title/body that replaces the stored English fallback.
 */
export interface PushOverride {
  title: string;
  body: string;
}

/** Send to one phone. */
async function sendToPhone(
  notification: NotificationRecord,
  expoPushToken: string,
  badgeCount?: number,
  supabase?: SupabaseClient,
  override?: PushOverride
): Promise<DeliveryResult> {
  try {
    // Validate token format
    if (
      !expoPushToken.startsWith('ExponentPushToken[') &&
      !expoPushToken.startsWith('ExpoPushToken[')
    ) {
      return {
        channel: 'push',
        status: 'failed',
        errorMessage: 'Invalid Expo push token format',
      };
    }

    const response = await fetch(EXPO_PUSH_URL, {
      method: 'POST',
      headers: {
        Accept: 'application/json',
        'Accept-Encoding': 'gzip, deflate',
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(buildPushPayload(notification, expoPushToken, badgeCount, override)),
    });

    const data = await response.json();

    if (!response.ok) {
      return {
        channel: 'push',
        status: 'failed',
        errorMessage: data?.errors?.[0]?.message || 'Failed to send push notification',
        providerResponse: data,
      };
    }

    const [ticket] = readTickets(data);
    if (ticket?.status === 'error') {
      if (isPhoneGone(ticket) && supabase) await forgetPhone(supabase, expoPushToken);
      return {
        channel: 'push',
        status: 'failed',
        errorMessage: ticket.message || 'Push ticket error',
        providerResponse: { ...ticket },
      };
    }

    return {
      channel: 'push',
      status: 'success',
      providerResponse: { ticketId: ticket?.id },
    };
  } catch (error) {
    return {
      channel: 'push',
      status: 'failed',
      errorMessage: error instanceof Error ? error.message : 'Unknown error',
    };
  }
}

/**
 * Send a push to every phone of an account, each on its own so that one bad
 * phone can't stop the others. Delivered when at least one phone took it.
 */
export async function sendPush(
  notification: NotificationRecord,
  expoPushTokens: string[],
  badgeCount?: number,
  supabase?: SupabaseClient,
  override?: PushOverride
): Promise<DeliveryResult> {
  const results = await Promise.all(
    expoPushTokens.map(token => sendToPhone(notification, token, badgeCount, supabase, override))
  );
  const outcome = results.find(r => r.status === 'success') ?? results[0];
  if (!outcome) {
    return { channel: 'push', status: 'failed', errorMessage: 'No push token registered' };
  }
  if (results.length === 1) return outcome;
  return {
    ...outcome,
    providerResponse: {
      ...outcome.providerResponse,
      phones: results.map(r => ({
        status: r.status,
        error: r.errorMessage,
        ...r.providerResponse,
      })),
    },
  };
}

/**
 * Build the Expo push notification payload
 */
function buildPushPayload(
  notification: NotificationRecord,
  expoPushToken: string,
  badgeCount?: number,
  override?: PushOverride
) {
  const { type, target_id, payload, priority } = notification;
  const title = override?.title ?? notification.title;
  const body = override?.body ?? notification.body;

  // Map priority to Expo priority
  const expoPriority = priority === 'urgent' || priority === 'high' ? 'high' : 'normal';

  // Build data payload for deep linking
  const data: Record<string, unknown> = {
    notificationId: notification.id,
    type,
    targetId: target_id,
    ...payload,
  };

  // Determine channel ID for Android based on notification type
  let channelId = 'default';
  if (type.startsWith('match_')) {
    channelId = priority === 'urgent' ? 'match_urgent' : 'match';
  } else if (type === 'new_message' || type === 'chat') {
    channelId = 'messages';
  } else if (type === 'feedback_request') {
    channelId = 'feedback';
  }

  // Get iOS category for notification actions
  const categoryId = getCategoryId(type);

  return {
    to: expoPushToken,
    title,
    body: body || undefined,
    data,
    sound: priority === 'urgent' ? 'default' : 'default',
    priority: expoPriority,
    channelId,
    // iOS category for notification actions
    ...(categoryId && { categoryId }),
    // Badge count - set from server-side unread notification count
    ...(badgeCount != null && { badge: badgeCount }),
    // TTL for message expiry (24 hours for normal, 1 hour for urgent)
    ttl: priority === 'urgent' ? 3600 : 86400,
    // Collapse key for grouping similar notifications
    _contentAvailable: true,
    // Mutable content for iOS rich notifications
    mutableContent: true,
  };
}
