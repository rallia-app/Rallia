/** A refused e-mail sign-in says why, where the player can read it. */
import { act, renderHook } from '@testing-library/react';
import { Keyboard } from 'react-native';

const mockSignInWithEmail = jest.fn();

jest.mock('@rallia/shared-services', () => ({
  isAccountSuspendedError: () => false,
  Logger: { debug: jest.fn(), info: jest.fn(), error: jest.fn(), logNavigation: jest.fn() },
}));
jest.mock('@rallia/shared-utils', () => ({
  lightHaptic: jest.fn(),
  mediumHaptic: jest.fn(),
  successHaptic: jest.fn(),
  warningHaptic: jest.fn(),
}));
jest.mock('#/features/auth/hooks/useSignInErrorMessage', () => ({
  useSignInErrorMessage: () => (error: { message: string }) => error.message,
}));
jest.mock('#/hooks', () => ({
  useAuth: () => ({ signInWithEmail: mockSignInWithEmail, verifyOtp: jest.fn() }),
  useTranslation: () => ({ t: (key: string) => key, locale: 'fr-CA' }),
}));
jest.mock('#/lib/supabase', () => ({ supabase: {} }));
jest.mock('#/features/auth/utils', () => ({
  checkOnboardingStatus: jest.fn(),
  RESEND_COOLDOWN_SECONDS: 60,
}));
jest.mock('#/services/analytics', () => ({ signInStarted: jest.fn() }));

import { useAuthWizard } from './useAuthWizard';

it.each([
  ['refused', () => Promise.resolve({ success: false, error: new Error('refused') })],
  ['offline', () => Promise.reject(new Error('offline'))],
])('puts the keyboard away before showing the error: %s', async (message, answer) => {
  mockSignInWithEmail.mockImplementation(answer);
  const dismiss = jest.spyOn(Keyboard, 'dismiss').mockImplementation(() => undefined);
  dismiss.mockClear();
  const onError = jest.fn(() => expect(dismiss).toHaveBeenCalledTimes(1));
  const { result } = renderHook(() => useAuthWizard({ onError }));

  act(() => result.current.setEmail('someone@example.com'));
  await act(async () => {
    expect(await result.current.handleEmailSubmit()).toBe(false);
  });
  expect(onError).toHaveBeenCalledWith(message);
});
