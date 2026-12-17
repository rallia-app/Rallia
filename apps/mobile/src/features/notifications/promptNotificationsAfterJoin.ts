/**
 * Ask for notifications right after a player joins (or asks to join) or
 * creates a game, when the OS permission was never asked. That is the moment
 * push pays off: acceptance, waitlist spots, joins, game changes.
 *
 * Waits until nothing else holds the screen (a sheet, the check-in wizard,
 * another launch prompt), re-checking the permission before presenting, and
 * gives up after a while; the launch prompt asks again on the next launch.
 */
import { Logger } from '@rallia/shared-services';

import { isScreenBusy } from '#/features/launch-prompts/isScreenBusy';
import type { NotificationPermissionSource } from '#/services/analytics';

import {
  isNotificationPermissionUnasked,
  presentNotificationPrimer,
} from './notificationPermissionLaunchPrompt';

const POLL_MS = 500;
const SETTLE_MS = 700;
const GIVE_UP_MS = 2 * 60_000;
// The creation sheet stays open while the host invites players.
const GAME_CREATED_GIVE_UP_MS = 10 * 60_000;

let pending = false;

export function promptNotificationsAfterJoin(
  source: Extract<NotificationPermissionSource, 'first_join' | 'game_created'> = 'first_join'
): void {
  if (pending) return;
  pending = true;
  const deadline = Date.now() + (source === 'game_created' ? GAME_CREATED_GIVE_UP_MS : GIVE_UP_MS);

  const attempt = async () => {
    if (Date.now() > deadline) {
      pending = false;
      return;
    }
    if (isScreenBusy()) {
      setTimeout(() => void attempt(), POLL_MS);
      return;
    }
    // Re-checked here: another prompt may have asked while we waited.
    const unasked = await isNotificationPermissionUnasked().catch((error: unknown) => {
      Logger.warn('Notification permission check failed', { error });
      return false;
    });
    if (unasked && isScreenBusy()) {
      setTimeout(() => void attempt(), POLL_MS);
      return;
    }
    pending = false;
    if (unasked) presentNotificationPrimer(source);
  };

  void isNotificationPermissionUnasked()
    .catch(() => false)
    .then(unasked => {
      if (!unasked) {
        pending = false;
        return;
      }
      setTimeout(() => void attempt(), SETTLE_MS);
    });
}
