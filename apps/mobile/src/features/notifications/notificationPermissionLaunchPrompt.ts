/**
 * The notification primer as a launch prompt, highest priority: without push
 * a player never hears about invites or join requests.
 *
 * Eligible while the OS permission is still undetermined, so it presents
 * once per install (right after the onboarding wizard closes for a new
 * player) and stops for good once the OS prompt has been answered.
 */
import * as Notifications from 'expo-notifications';

import type { LaunchPrompt } from '#/features/launch-prompts/types';
import { navigationRef } from '#/navigation/navigationRef';
import type { NotificationPermissionSource } from '#/services/analytics';

export const NOTIFICATION_PERMISSION_ROUTE = 'NotificationPermission';

export async function isNotificationPermissionUnasked(): Promise<boolean> {
  const { status, canAskAgain } = await Notifications.getPermissionsAsync();
  return status === Notifications.PermissionStatus.UNDETERMINED && canAskAgain !== false;
}

/** No-op when the primer is already on screen, so two triggers never stack it. */
export function presentNotificationPrimer(source: NotificationPermissionSource): void {
  if (!navigationRef.isReady()) return;
  if (navigationRef.getCurrentRoute()?.name === NOTIFICATION_PERMISSION_ROUTE) return;
  navigationRef.navigate(NOTIFICATION_PERMISSION_ROUTE, { source });
}

export const notificationPermissionLaunchPrompt: LaunchPrompt = {
  id: 'notification-permission',
  modalRoute: NOTIFICATION_PERMISSION_ROUTE,

  isEligible: isNotificationPermissionUnasked,

  present: () => presentNotificationPrimer('launch_prompt'),
};
