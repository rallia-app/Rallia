/**
 * A sheet shown while the check-in or a launch prompt is on screen stays
 * invisible, then blocks every tap once that page closes (iOS).
 */
import { isWeeklyCheckInActive } from '#/features/weekly-checkin/isWizardActive';
import { navigationRef } from '#/navigation/navigationRef';

import { isLaunchPromptActive } from './registry';

// The closing page must be fully gone before a sheet can show.
const CLOSE_ANIMATION_MS = 700;

export const isNavigatorModalActive = (): boolean =>
  isWeeklyCheckInActive() || isLaunchPromptActive();

/** Runs `open` now, or once the page on top has closed. */
export function whenNoNavigatorModal(open: () => void): void {
  if (!isNavigatorModalActive()) {
    open();
    return;
  }
  const unsubscribe = navigationRef.addListener('state', () => {
    if (isNavigatorModalActive()) return;
    unsubscribe();
    // Checked again: another prompt may have followed.
    setTimeout(() => whenNoNavigatorModal(open), CLOSE_ANIMATION_MS);
  });
}
