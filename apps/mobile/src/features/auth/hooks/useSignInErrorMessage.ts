import { useCallback } from 'react';
import { isAccountSuspendedError } from '@rallia/shared-services';
import { authErrorKey } from '@rallia/shared-utils';

import { useTranslation } from '#/hooks';

/** Sign-in error copy: a suspended player reads why, not "User is banned". */
export function useSignInErrorMessage(): (error: unknown) => string {
  const { t } = useTranslation();
  return useCallback(
    (error: unknown) =>
      t(isAccountSuspendedError(error) ? 'accountSuspended.signIn' : authErrorKey(error)),
    [t]
  );
}
