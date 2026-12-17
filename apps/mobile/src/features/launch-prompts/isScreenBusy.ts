/**
 * True while something already holds the screen: a sheet, the check-in
 * wizard, a launch prompt or permission primer, or the welcome modal. Prompts
 * opened outside the coordinator wait for this to clear before presenting.
 */
import { getSheetStack } from 'react-native-actions-sheet';

import { isWelcomeModalActive } from '#/components/welcomeModalState';
import { isWeeklyCheckInActive } from '#/features/weekly-checkin/isWizardActive';
import { navigationRef } from '#/navigation/navigationRef';

import { isLaunchPromptActive } from './registry';

export function isScreenBusy(): boolean {
  return (
    !navigationRef.isReady() ||
    getSheetStack().length > 0 ||
    isWeeklyCheckInActive() ||
    isLaunchPromptActive() ||
    isWelcomeModalActive()
  );
}
