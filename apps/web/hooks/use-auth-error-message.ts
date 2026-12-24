'use client';

import { isAccountSuspendedError } from '@rallia/shared-services';
import { useTranslations } from 'next-intl';
import { useCallback } from 'react';

/** Sign-in error copy: a suspended player reads why in their language, not "User is banned". */
export function useAuthErrorMessage() {
  const t = useTranslations('accountSuspended');
  return useCallback(
    (error: { message?: string } | null | undefined, fallback: string): string =>
      isAccountSuspendedError(error) ? t('signIn') : (error?.message ?? fallback),
    [t]
  );
}
