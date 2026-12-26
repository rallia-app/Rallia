import type { DeliveryChannel } from './types.ts';

/**
 * A suspended player hears about the suspension by e-mail, whatever their
 * preferences, and nothing else until it ends.
 */
export function channelsForAccount(
  notificationType: string,
  accountStatus: string | null,
  enabledByPreference: Set<DeliveryChannel>
): Set<DeliveryChannel> {
  if (notificationType === 'account_suspended') return new Set<DeliveryChannel>(['email']);
  if (accountStatus === 'suspended') return new Set<DeliveryChannel>();
  return enabledByPreference;
}
