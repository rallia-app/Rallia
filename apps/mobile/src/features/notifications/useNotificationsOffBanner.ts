/**
 * Home banner state for players with OS notifications off (the primer only
 * covers players never asked). Re-checks on foreground; dismiss snoozes 7 days.
 */
import { useCallback, useEffect, useState } from 'react';
import { AppState, Linking } from 'react-native';
import AsyncStorage from '@react-native-async-storage/async-storage';
import * as Notifications from 'expo-notifications';
import { Logger } from '@rallia/shared-services';

import { requestPushTokenRegistration } from '#/hooks/usePushNotifications';
import * as Analytics from '#/services/analytics';

const SNOOZE_KEY = '@rallia/notifications-off-banner-snoozed-at';
const SNOOZE_MS = 7 * 24 * 60 * 60 * 1000;

interface PermissionState {
  off: boolean;
  canAskAgain: boolean;
}

async function readPermission(): Promise<PermissionState> {
  const { status, canAskAgain } = await Notifications.getPermissionsAsync();
  const askable = canAskAgain !== false;
  return {
    // Undetermined and askable belongs to the primer, not this banner.
    off:
      status === Notifications.PermissionStatus.DENIED ||
      (status === Notifications.PermissionStatus.UNDETERMINED && !askable),
    canAskAgain: askable,
  };
}

export function useNotificationsOffBanner(enabled: boolean) {
  const [permission, setPermission] = useState<PermissionState | null>(null);
  const [snoozed, setSnoozed] = useState(true);

  const refresh = useCallback(async () => {
    const [next, snoozedAt] = await Promise.all([
      readPermission(),
      AsyncStorage.getItem(SNOOZE_KEY),
    ]);
    setPermission(next);
    setSnoozed(!!snoozedAt && Date.now() - Number(snoozedAt) < SNOOZE_MS);
  }, []);

  useEffect(() => {
    if (!enabled) return;
    const check = () =>
      void refresh().catch((error: unknown) => {
        Logger.warn('Notifications-off banner check failed', { error });
      });
    check();
    const subscription = AppState.addEventListener('change', state => {
      if (state === 'active') check();
    });
    return () => subscription.remove();
  }, [enabled, refresh]);

  const canAskAgain = permission?.canAskAgain ?? false;

  const enable = useCallback(() => {
    Analytics.notificationsOffBannerAction({ action: 'enable', can_ask_again: canAskAgain });
    // iOS never re-prompts after a denial, and Android stops after two.
    if (!canAskAgain) {
      void Linking.openSettings();
      return;
    }
    void Notifications.requestPermissionsAsync()
      .then(async ({ status }) => {
        const granted = status === Notifications.PermissionStatus.GRANTED;
        if (granted) await requestPushTokenRegistration();
        Analytics.notificationPermissionResult({ granted, source: 'notifications_off_banner' });
        await refresh();
      })
      .catch((error: unknown) => {
        Logger.error('Notification permission request failed', error as Error);
      });
  }, [canAskAgain, refresh]);

  const dismiss = useCallback(() => {
    setSnoozed(true);
    Analytics.notificationsOffBannerAction({ action: 'dismiss', can_ask_again: canAskAgain });
    void AsyncStorage.setItem(SNOOZE_KEY, String(Date.now())).catch((error: unknown) => {
      Logger.warn('Notifications-off banner snooze failed', { error });
    });
  }, [canAskAgain]);

  return {
    visible: enabled && !!permission?.off && !snoozed,
    enable,
    dismiss,
  };
}
