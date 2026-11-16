/**
 * Ask for notifications right after a player joins (or asks to join) a game,
 * when the OS permission was never asked. That is the moment push pays off:
 * acceptance, waitlist spots, game changes.
 *
 * Waits until nothing else holds the screen (a sheet, the check-in wizard,
 * another launch prompt), re-checking the permission before presenting, and
 * gives up after a while; the launch prompt asks again on the next launch.
 */
import { getSheetStack } from 'react-native-actions-sheet';
import { Logger } from '@rallia/shared-services';

import { isWelcomeModalActive } from '#/components/welcomeModalState';
import { isLaunchPromptActive } from '#/features/launch-prompts/registry';
import { isWeeklyCheckInActive } from '#/features/weekly-checkin/isWizardActive';
import { navigationRef } from '#/navigation/navigationRef';

import {
  isNotificationPermissionUnasked,
  presentNotificationPrimer,
} from './notificationPermissionLaunchPrompt';

const POLL_MS = 500;
const SETTLE_MS = 700;
const GIVE_UP_MS = 2 * 60_000;

let pending = false;

function screenIsBusy(): boolean {
  return (
    !navigationRef.isReady() ||
    getSheetStack().length > 0 ||
    isWeeklyCheckInActive() ||
    isLaunchPromptActive() ||
    isWelcomeModalActive()
  );
}

export function promptNotificationsAfterJoin(): void {
  if (pending) return;
  pending = true;
  const deadline = Date.now() + GIVE_UP_MS;

  const attempt = async () => {
    if (Date.now() > deadline) {
      pending = false;
      return;
    }
    if (screenIsBusy()) {
      setTimeout(() => void attempt(), POLL_MS);
      return;
    }
    // Re-checked here: another prompt may have asked while we waited.
    const unasked = await isNotificationPermissionUnasked().catch((error: unknown) => {
      Logger.warn('Notification permission check failed', { error });
      return false;
    });
    if (unasked && screenIsBusy()) {
      setTimeout(() => void attempt(), POLL_MS);
      return;
    }
    pending = false;
    if (unasked) presentNotificationPrimer('first_join');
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
