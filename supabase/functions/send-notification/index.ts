/**
 * send-notification Edge Function
 *
 * Unified notification dispatcher that:
 * 1. Checks user preferences for each channel
 * 2. Gets user contact info (email, phone, push token)
 * 3. Sends via enabled channels
 * 4. Logs all delivery attempts
 *
 * Triggered by database trigger on notification INSERT
 */

import { createClient } from '@supabase/supabase-js';

import { requireSecretApikey } from '../_shared/auth.ts';
import { captureEvent } from '../_shared/posthog.ts';

import { channelsForAccount } from './delivery-rules.ts';
import { CALENDAR_TYPES, gameTimes, type GameTimes } from './game-times.ts';
import { sendEmail, sendOrgEmail } from './handlers/email.ts';
import { sendPush } from './handlers/push.ts';
import { sendSms, isValidPhoneNumber } from './handlers/sms.ts';
import { renderNearbyMatchPush, renderChatMessagePush } from './templates/match.ts';
import type {
  NotificationRecord,
  UserContactInfo,
  NotificationPreference,
  DeliveryChannel,
  DeliveryStatus,
  DeliveryAttemptInsert,
  DeliveryResult,
  OrganizationInfo,
} from './types.ts';
import { DEFAULT_PREFERENCES, isOrgNotification } from './types.ts';

// Initialize Supabase client with service role for full access
const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
const supabaseServiceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const supabase = createClient(supabaseUrl, supabaseServiceKey);

/**
 * Get organization info from payload
 */
async function getOrganizationInfo(organizationId: string): Promise<OrganizationInfo | null> {
  const { data, error } = await supabase
    .from('organization')
    .select('id, name, email, website')
    .eq('id', organizationId)
    .single();

  if (error) {
    console.error('Failed to fetch organization:', error);
    return null;
  }

  return data;
}

/**
 * Get organization's notification preferences for a type/channel
 */
async function getOrgPreferences(
  organizationId: string,
  notificationType: string
): Promise<Map<DeliveryChannel, boolean>> {
  const { data, error } = await supabase
    .from('organization_notification_preference')
    .select('channel, enabled')
    .eq('organization_id', organizationId)
    .eq('notification_type', notificationType);

  if (error) {
    console.error('Failed to fetch org preferences:', error);
  }

  const prefMap = new Map<DeliveryChannel, boolean>();
  if (data) {
    for (const pref of data as NotificationPreference[]) {
      prefMap.set(pref.channel, pref.enabled);
    }
  }

  return prefMap;
}

/**
 * Get user's explicit notification preferences
 */
async function getUserPreferences(
  userId: string,
  notificationType: string
): Promise<Map<DeliveryChannel, boolean>> {
  const { data, error } = await supabase
    .from('notification_preference')
    .select('channel, enabled')
    .eq('user_id', userId)
    .eq('notification_type', notificationType);

  if (error) {
    console.error('Failed to fetch preferences:', error);
  }

  const prefMap = new Map<DeliveryChannel, boolean>();
  if (data) {
    for (const pref of data as NotificationPreference[]) {
      prefMap.set(pref.channel, pref.enabled);
    }
  }

  return prefMap;
}

/**
 * Determine which channels are enabled for this notification
 */
function getEnabledChannels(
  explicitPrefs: Map<DeliveryChannel, boolean>,
  notificationType: string
): Set<DeliveryChannel> {
  const enabled = new Set<DeliveryChannel>();
  const channels: DeliveryChannel[] = ['email', 'push', 'sms'];
  const defaults = DEFAULT_PREFERENCES[notificationType as keyof typeof DEFAULT_PREFERENCES] ?? {};

  for (const channel of channels) {
    // Explicit preference takes precedence
    if (explicitPrefs.has(channel)) {
      if (explicitPrefs.get(channel)) {
        enabled.add(channel);
      }
    } else {
      // Fall back to default
      if (defaults[channel]) {
        enabled.add(channel);
      }
    }
  }

  return enabled;
}

/**
 * Get user's contact information for delivery
 */
async function getUserContactInfo(userId: string): Promise<UserContactInfo | null> {
  // Get profile for email and phone
  const { data: profile, error: profileError } = await supabase
    .from('profile')
    .select('email, phone, phone_verified, preferred_locale, email_status, account_status')
    .eq('id', userId)
    .single();

  if (profileError) {
    console.error('Failed to fetch profile:', profileError);
    return null;
  }

  // Get player for push settings
  const { data: player, error: playerError } = await supabase
    .from('player')
    .select('push_notifications_enabled, last_seen_at')
    .eq('id', userId)
    .single();

  if (playerError) {
    console.warn('Failed to fetch player (may not exist):', playerError);
  }

  const { data: playerPrivate, error: tokenError } = await supabase
    .from('player_private')
    .select('expo_push_token')
    .eq('player_id', userId)
    .maybeSingle();

  if (tokenError) {
    console.error('Failed to fetch push token:', tokenError);
  }

  return {
    email: profile?.email ?? null,
    phone: profile?.phone ?? null,
    phone_verified: profile?.phone_verified ?? false,
    expo_push_token: playerPrivate?.expo_push_token ?? null,
    push_notifications_enabled: player?.push_notifications_enabled ?? false,
    preferred_locale: profile?.preferred_locale ?? 'en-US',
    email_status: profile?.email_status ?? 'ok',
    account_status: profile?.account_status ?? null,
    last_seen_at: player?.last_seen_at ?? null,
  };
}

/** The hours of the game a notice is about, read from the game itself. */
async function getGameTimes(notification: NotificationRecord): Promise<GameTimes | null> {
  if (!CALENDAR_TYPES.has(notification.type)) return null;
  const matchId = (notification.payload?.matchId as string | undefined) ?? notification.target_id;
  if (!matchId) return null;

  const { data, error } = await supabase
    .from('match')
    .select('match_date, start_time, end_time, duration, custom_duration_minutes, timezone')
    .eq('id', matchId)
    .maybeSingle();
  if (error) console.error('Failed to fetch the game for its calendar link:', error);
  return data ? gameTimes(data) : null;
}

/**
 * Log a delivery attempt to the database
 */
async function logDeliveryAttempt(attempt: DeliveryAttemptInsert): Promise<void> {
  const { error } = await supabase.from('delivery_attempt').insert(attempt);

  if (error) {
    console.error('Failed to log delivery attempt:', error);
  }
}

/**
 * Check if a channel has valid contact info
 */
function hasValidContact(
  channel: DeliveryChannel,
  contact: UserContactInfo
): { valid: boolean; reason?: string } {
  switch (channel) {
    case 'email':
      if (!contact.email) {
        return { valid: false, reason: 'No email address' };
      }
      // Bounced or complained addresses hurt sender reputation for everyone.
      if (contact.email_status !== 'ok') {
        return { valid: false, reason: `Email ${contact.email_status}` };
      }
      return { valid: true };

    case 'push':
      if (!contact.push_notifications_enabled) {
        return { valid: false, reason: 'Push notifications disabled globally' };
      }
      if (!contact.expo_push_token) {
        return { valid: false, reason: 'No push token registered' };
      }
      return { valid: true };

    case 'sms':
      if (!contact.phone) {
        return { valid: false, reason: 'No phone number' };
      }
      if (!contact.phone_verified) {
        return { valid: false, reason: 'Phone number not verified' };
      }
      if (!isValidPhoneNumber(contact.phone)) {
        return { valid: false, reason: 'Invalid phone number format' };
      }
      return { valid: true };

    default:
      return { valid: false, reason: 'Unknown channel' };
  }
}

/** Push-only types a player without working push would otherwise never hear about. */
const EMAIL_FALLBACK_TYPES = new Set<string>(['match_player_joined', 'player_left', 'new_message']);
/** At most one fallback chat email per conversation per recipient in this window. */
const CHAT_EMAIL_MIN_INTERVAL = '3 hours';
/** A player seen in the app this recently will see the notification there. */
const RECENTLY_ACTIVE_MS = 5 * 60 * 1000;

/**
 * Whether to email a push-only notification because push cannot reach this
 * player. Only fills the default: an explicit email preference always wins.
 * `reason` explains a skip in delivery_attempt.
 */
async function resolveEmailFallback(
  notification: NotificationRecord,
  explicitPrefs: Map<DeliveryChannel, boolean>,
  contact: UserContactInfo
): Promise<{ use: boolean; reason?: string }> {
  if (!EMAIL_FALLBACK_TYPES.has(notification.type)) return { use: false };
  if (explicitPrefs.has('email')) return { use: false };
  if (hasValidContact('push', contact).valid) return { use: false };
  if (!hasValidContact('email', contact).valid) return { use: false };

  const lastSeen = contact.last_seen_at ? new Date(contact.last_seen_at).getTime() : 0;
  if (Date.now() - lastSeen < RECENTLY_ACTIVE_MS) {
    return { use: false, reason: 'Email fallback skipped: active in app' };
  }

  if (notification.type === 'new_message') {
    const conversationId =
      notification.target_id ?? (notification.payload?.conversationId as string | undefined);
    if (!conversationId) return { use: false };

    // Claimed last: a claim spends the slot.
    const { data: claimed, error } = await supabase.rpc('claim_notification_email_slot', {
      p_user_id: notification.user_id,
      p_scope_key: `chat:${conversationId}`,
      p_min_interval: CHAT_EMAIL_MIN_INTERVAL,
    });
    if (error) {
      console.error('Failed to claim chat email slot:', error);
      return { use: false, reason: 'Email fallback throttle unavailable' };
    }
    if (claimed !== true) {
      return { use: false, reason: 'Email fallback throttled' };
    }
  }

  return { use: true };
}

/**
 * Get the "unseen" notification count for a user (for the push badge).
 *
 * Canonical app-icon badge model: count notifications that arrived since the
 * user last opened the app (`player.notifications_seen_at`), not lifetime
 * unread. The client resets the cursor (and clears the icon) on every
 * foreground, so this naturally returns to 0 once the user opens the app.
 */
async function getUnseenNotificationCount(userId: string): Promise<number> {
  const { data: player } = await supabase
    .from('player')
    .select('notifications_seen_at')
    .eq('id', userId)
    .maybeSingle();
  const seenAt = player?.notifications_seen_at ?? null;

  let query = supabase
    .from('notification')
    .select('*', { count: 'exact', head: true })
    .eq('user_id', userId)
    .is('organization_id', null)
    .or('expires_at.is.null,expires_at.gt.now()');

  if (seenAt) {
    query = query.gt('created_at', seenAt);
  }

  const { count, error } = await query;

  if (error) {
    console.error('Failed to fetch unseen count:', error);
    return 0;
  }

  return count ?? 0;
}

/**
 * Send notification via a specific channel
 */
async function sendViaChannel(
  channel: DeliveryChannel,
  notification: NotificationRecord,
  contact: UserContactInfo,
  organization?: OrganizationInfo | null,
  badgeCount?: number,
  emailFallback = false
): Promise<DeliveryResult> {
  switch (channel) {
    case 'email':
      // Use org-branded email template if this is an org notification
      if (organization && isOrgNotification(notification.type)) {
        return sendOrgEmail(notification, contact.email, organization, contact.preferred_locale);
      }
      // A fallback email's unsubscribe link only stops that type, so one
      // chat email can't silence join requests too.
      return sendEmail(notification, contact.email, contact.preferred_locale, {
        unsubscribeType: emailFallback ? notification.type : undefined,
        gameTimes: await getGameTimes(notification),
      });

    case 'push': {
      // Localize lock-screen title/body for notification types whose payload
      // carries enough fields to render in the recipient's preferred locale.
      // The trigger writes an English fallback into notification.title/body for
      // the in-app list and unsupported channels.
      let pushOverride: { title: string; body: string } | undefined;
      if (notification.type === 'nearby_match_available') {
        pushOverride = renderNearbyMatchPush(notification.payload, contact.preferred_locale);
      } else if (notification.type === 'new_message') {
        pushOverride = renderChatMessagePush(notification.payload, contact.preferred_locale, {
          title: notification.title,
          body: notification.body ?? '',
        });
      }
      return sendPush(notification, contact.expo_push_token, badgeCount, supabase, pushOverride);
    }

    case 'sms':
      return sendSms(notification, contact.phone, contact.preferred_locale);

    default:
      return {
        channel,
        status: 'failed',
        errorMessage: 'Unknown delivery channel',
      };
  }
}

/**
 * Main handler for processing a notification
 */
async function handleNotification(notification: NotificationRecord): Promise<void> {
  const { id: notificationId, user_id: userId, type: notificationType, payload } = notification;
  const channels: DeliveryChannel[] = ['email', 'push', 'sms'];

  console.log(
    `Processing notification ${notificationId} of type ${notificationType} for user ${userId}`
  );

  // Check if this is an organization notification
  const organizationId = payload?.organizationId as string | undefined;
  const isOrgNotif = isOrgNotification(notificationType);
  let organization: OrganizationInfo | null = null;

  // 1. Get preferences - use org preferences for org notifications, else user preferences
  let enabledChannels: Set<DeliveryChannel>;
  let userPrefs: Map<DeliveryChannel, boolean> | null = null;

  if (isOrgNotif && organizationId) {
    console.log(`Organization notification detected, org: ${organizationId}`);

    // Fetch organization info for branded emails
    organization = await getOrganizationInfo(organizationId);

    // Get org-level preferences
    const orgPrefs = await getOrgPreferences(organizationId, notificationType);
    enabledChannels = getEnabledChannels(orgPrefs, notificationType);
  } else {
    // Standard user preferences
    userPrefs = await getUserPreferences(userId, notificationType);
    enabledChannels = getEnabledChannels(userPrefs, notificationType);
  }

  console.log(`Enabled channels:`, Array.from(enabledChannels));

  // 2. Get user's contact info
  const contact = await getUserContactInfo(userId);
  if (!contact) {
    console.error(`Could not get contact info for user ${userId}`);
    // Log all channels as failed
    for (const channel of channels) {
      await logDeliveryAttempt({
        notification_id: notificationId,
        attempt_number: 1,
        channel,
        status: 'failed',
        error_message: 'Could not retrieve user contact info',
      });
    }
    return;
  }

  const suspended = contact.account_status === 'suspended';
  enabledChannels = channelsForAccount(notificationType, contact.account_status, enabledChannels);

  // 2b. Email a push-only type when push cannot reach this player.
  let emailFallback = false;
  let emailFallbackNote: string | undefined;
  if (userPrefs && !suspended && !enabledChannels.has('email')) {
    const fallback = await resolveEmailFallback(notification, userPrefs, contact);
    emailFallback = fallback.use;
    emailFallbackNote = fallback.reason;
    if (emailFallback) {
      enabledChannels.add('email');
      console.log('Email enabled as fallback (no working push)');
    }
  }

  // 3. Process each channel
  let attemptNumber = 1;
  // Collect captures to flush before the isolate is torn down (fire-and-forget drops events).
  const analyticsCaptures: Promise<void>[] = [];
  for (const channel of channels) {
    let status: DeliveryStatus;
    let errorMessage: string | null = null;
    let providerResponse: Record<string, unknown> | null = null;

    // Check if channel is enabled by preference
    if (!enabledChannels.has(channel)) {
      status = 'skipped_preference';
      if (channel === 'email')
        errorMessage = suspended ? 'Account suspended' : (emailFallbackNote ?? null);
      console.log(`Channel ${channel} skipped (disabled by preference)`);
    } else {
      // Check if we have valid contact info for this channel
      const contactCheck = hasValidContact(channel, contact);
      if (!contactCheck.valid) {
        status = 'skipped_missing_contact';
        errorMessage = contactCheck.reason ?? null;
        console.log(`Channel ${channel} skipped (${contactCheck.reason})`);
      } else {
        // Actually send the notification
        console.log(`Sending via ${channel}...`);
        // For push channel, fetch the unseen count for the badge
        let badgeCount: number | undefined;
        if (channel === 'push') {
          badgeCount = await getUnseenNotificationCount(userId);
        }
        const result = await sendViaChannel(
          channel,
          notification,
          contact,
          organization,
          badgeCount,
          emailFallback
        );
        status = result.status;
        errorMessage = result.errorMessage ?? null;
        providerResponse = result.providerResponse ?? null;
        console.log(`Channel ${channel} result:`, result.status);
      }
    }

    // Log the delivery attempt
    await logDeliveryAttempt({
      notification_id: notificationId,
      attempt_number: attemptNumber,
      channel,
      status,
      error_message: errorMessage,
      provider_response: providerResponse,
    });

    // Fire a PostHog `notification_sent` event for any actual send attempt
    // (not skipped). Successful or failed delivery still counts as a "send
    // attempt" from the user's POV — `status` differentiates.
    if (status !== 'skipped_preference' && status !== 'skipped_missing_contact') {
      analyticsCaptures.push(
        captureEvent({
          distinctId: userId,
          event: 'notification_sent',
          properties: {
            channel,
            notification_type: notificationType,
            status,
            notification_id: notificationId,
            is_org_notification: isOrgNotif,
            is_email_fallback: channel === 'email' && emailFallback,
          },
        })
      );
    }

    attemptNumber++;
  }

  // Flush analytics before the isolate is frozen.
  if (analyticsCaptures.length > 0) {
    await Promise.allSettled(analyticsCaptures);
  }

  console.log(`Finished processing notification ${notificationId}`);
}

// Main Deno server
Deno.serve(async req => {
  // Handle CORS preflight
  if (req.method === 'OPTIONS') {
    return new Response(null, {
      status: 204,
      headers: {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Methods': 'POST, OPTIONS',
        'Access-Control-Allow-Headers': 'Content-Type, Authorization',
      },
    });
  }

  const authError = requireSecretApikey(req);
  if (authError) return authError;

  try {
    // Parse request body
    const body = await req.json();

    // Handle webhook trigger format from database
    // The trigger sends { type: 'INSERT', table: 'notification', record: {...} }
    let notification: NotificationRecord;

    if (body.type === 'INSERT' && body.record) {
      notification = body.record as NotificationRecord;
    } else if (body.id && body.user_id && body.type) {
      // Direct notification format
      notification = body as NotificationRecord;
    } else {
      return new Response(JSON.stringify({ error: 'Invalid request format' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    // Skip if scheduled for later
    if (notification.scheduled_at) {
      const scheduledTime = new Date(notification.scheduled_at);
      if (scheduledTime > new Date()) {
        return new Response(
          JSON.stringify({
            success: true,
            message: 'Notification scheduled for later delivery',
            scheduled_at: notification.scheduled_at,
          }),
          {
            status: 200,
            headers: { 'Content-Type': 'application/json' },
          }
        );
      }
    }

    // Process the notification
    await handleNotification(notification);

    return new Response(
      JSON.stringify({
        success: true,
        notification_id: notification.id,
      }),
      {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      }
    );
  } catch (error) {
    console.error('Error processing notification:', error);

    return new Response(
      JSON.stringify({
        success: false,
        error: error instanceof Error ? error.message : 'Unknown error',
      }),
      {
        status: 500,
        headers: { 'Content-Type': 'application/json' },
      }
    );
  }
});
