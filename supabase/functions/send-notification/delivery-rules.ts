import {
  BELL_ONLY_KINDS,
  NOTIFICATION_DEFAULTS,
} from '../../../packages/shared-types/src/notificationDefaults.ts';

import type { DeliveryChannel } from './types.ts';

const CHANNELS: DeliveryChannel[] = ['email', 'push', 'sms'];

/** The player's own choice for each channel, or the default the app shows them. */
export function channelsByPreference(
  notificationType: string,
  explicitPrefs: Map<DeliveryChannel, boolean>
): Set<DeliveryChannel> {
  if (BELL_ONLY_KINDS.includes(notificationType)) return new Set();

  const defaults = (
    NOTIFICATION_DEFAULTS as Record<string, Record<DeliveryChannel, boolean> | undefined>
  )[notificationType];
  if (!defaults) console.error(`No default channels for notification type ${notificationType}`);

  return new Set(
    CHANNELS.filter(channel => explicitPrefs.get(channel) ?? defaults?.[channel] ?? false)
  );
}

/**
 * A suspended player hears about the suspension by e-mail, whatever their
 * preferences, and nothing else until it ends. A deleted account gets nothing.
 */
export function channelsForAccount(
  notificationType: string,
  accountStatus: string | null,
  enabledByPreference: Set<DeliveryChannel>
): Set<DeliveryChannel> {
  if (accountStatus === 'deleted') return new Set<DeliveryChannel>();
  if (notificationType === 'account_suspended') return new Set<DeliveryChannel>(['email']);
  if (accountStatus === 'suspended') return new Set<DeliveryChannel>();
  return enabledByPreference;
}
