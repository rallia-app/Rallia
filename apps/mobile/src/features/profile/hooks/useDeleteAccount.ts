import { useRef, useState } from 'react';
import { Alert } from 'react-native';
import { SheetManager } from 'react-native-actions-sheet';
import { useToast } from '@rallia/shared-components';
import { useAccountDeletion } from '@rallia/shared-hooks';
import { isAuthSessionUnavailable, Logger } from '@rallia/shared-services';
import {
  accountDeletionLines,
  warningHaptic,
  type AccountDeletionPlan,
} from '@rallia/shared-utils';

import { useAppNavigation } from '#/navigation/hooks';
import { useAuth, useTranslation } from '#/hooks';
import { openOrStartPayoutSetup } from '#/features/eventPayments/payoutSetup';

/** The whole way out: first question, what it does to events and money, then the deletion. */
export function useDeleteAccount() {
  const { t } = useTranslation();
  const toast = useToast();
  const navigation = useAppNavigation();
  const { signOut } = useAuth();
  const { loadPlan, confirmDeletion } = useAccountDeletion();
  const [isDeleting, setIsDeleting] = useState(false);
  // Alerts are native and outlive the React state that opened them: a second
  // tap during the request queues a whole confirm chain that fires after the
  // account is gone and the session is signed out.
  const stateRef = useRef<'idle' | 'busy' | 'deleted'>('idle');

  const leave = async () => {
    await signOut();
    navigation.reset({ index: 0, routes: [{ name: 'Main' }] });
  };

  const run = async (step: () => Promise<void>) => {
    if (stateRef.current !== 'idle') return;
    stateRef.current = 'busy';
    setIsDeleting(true);
    try {
      await step();
    } catch (error) {
      if (isAuthSessionUnavailable(error)) {
        Logger.info('Account deletion needs a fresh sign-in');
        Alert.alert(
          t('settings.deleteAccountSessionExpiredTitle'),
          t('settings.deleteAccountSessionExpiredMessage'),
          [
            { text: t('common.cancel'), style: 'cancel' },
            { text: t('settings.logout'), onPress: () => void leave() },
          ]
        );
      } else {
        Logger.error('Failed to delete account', error as Error);
        toast.error(t('errors.unknown'));
      }
    }
    if (stateRef.current === 'busy') stateRef.current = 'idle';
    setIsDeleting(false);
  };

  const confirm = (plan: AccountDeletionPlan) =>
    run(async () => {
      const outcome = await confirmDeletion(plan.token);
      if (outcome.result === 'changed') {
        showPlan(outcome.plan, true);
        return;
      }
      stateRef.current = 'deleted';
      await leave();
      toast.success(
        t(
          outcome.result === 'pending'
            ? 'settings.deleteAccountPlan.pending'
            : 'settings.deleteAccountSuccess'
        )
      );
    });

  const setUpPayouts = () =>
    run(async () => {
      try {
        await openOrStartPayoutSetup(t);
      } catch (error) {
        Logger.warn('Payout setup not opened from account deletion', {
          error: (error as Error).message,
        });
        toast.error(t('settings.deleteAccountPlan.payoutError'));
      }
      showPlan(await loadPlan());
    });

  function showPlan(plan: AccountDeletionPlan, changed = false) {
    if (changed || accountDeletionLines(plan).length > 0) {
      void SheetManager.show('delete-account-plan', {
        payload: {
          plan,
          changed,
          onConfirm: () => void confirm(plan),
          onSetUpPayouts: () => void setUpPayouts(),
        },
      });
      return;
    }
    Alert.alert(t('settings.deleteAccountFinalTitle'), t('settings.deleteAccountFinalMessage'), [
      { text: t('common.cancel'), style: 'cancel' },
      {
        text: t('settings.deleteAccountConfirmButton'),
        style: 'destructive',
        onPress: () => void confirm(plan),
      },
    ]);
  }

  const askToDelete = () => {
    if (stateRef.current !== 'idle') return;
    warningHaptic();
    Alert.alert(
      t('settings.deleteAccountConfirmTitle'),
      t('settings.deleteAccountConfirmMessage'),
      [
        { text: t('common.cancel'), style: 'cancel' },
        {
          text: t('settings.deleteAccountConfirmButton'),
          style: 'destructive',
          onPress: () => void run(async () => showPlan(await loadPlan())),
        },
      ]
    );
  };

  return { askToDelete, isDeleting };
}
