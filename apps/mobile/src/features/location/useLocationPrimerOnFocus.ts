/**
 * Present the location primer when an onboarded player focuses a screen where
 * distance matters, if the OS permission was never asked. Waits briefly for
 * anything else on screen to clear; otherwise tries again on the next focus.
 */
import { useCallback } from 'react';
import { useFocusEffect } from '@react-navigation/native';
import { useAuth, useProfile } from '@rallia/shared-hooks';

import { isScreenBusy } from '#/features/launch-prompts/isScreenBusy';
import type { LocationPermissionSource } from '#/services/analytics';
import { IS_E2E } from '#/utils/e2e';

import { isLocationPermissionUnasked, presentLocationPrimer } from './locationPrimerPrompt';

const SETTLE_MS = 600;
const POLL_MS = 500;
const GIVE_UP_MS = 10_000;

export function useLocationPrimerOnFocus(source: LocationPermissionSource): void {
  const { session } = useAuth();
  const { profile } = useProfile();
  // Permissions come after account creation (Tech3Lab brief), never for guests.
  const eligible = !!session?.user && !!profile?.onboarding_completed;

  useFocusEffect(
    useCallback(() => {
      if (!eligible || IS_E2E) return undefined;
      let cancelled = false;
      let timer: ReturnType<typeof setTimeout> | null = null;
      const deadline = Date.now() + GIVE_UP_MS;

      const attempt = async () => {
        if (cancelled || Date.now() > deadline) return;
        if (isScreenBusy()) {
          timer = setTimeout(() => void attempt(), POLL_MS);
          return;
        }
        const unasked = await isLocationPermissionUnasked().catch(() => false);
        if (cancelled || !unasked) return;
        if (isScreenBusy()) {
          timer = setTimeout(() => void attempt(), POLL_MS);
          return;
        }
        presentLocationPrimer(source);
      };

      timer = setTimeout(() => void attempt(), SETTLE_MS);
      return () => {
        cancelled = true;
        if (timer) clearTimeout(timer);
      };
    }, [eligible, source])
  );
}
