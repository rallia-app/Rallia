/**
 * useAuthWizard Hook
 *
 * Manages authentication wizard state and logic.
 * Extracted from AuthOverlay for reusability in the wizard pattern.
 *
 * Features:
 * - Email OTP flow with validation
 * - Rate limiting on resend (60s cooldown)
 * - User-friendly error messages
 */

import { useState, useCallback, useEffect, useRef } from 'react';
import { Alert, Keyboard } from 'react-native';
import { isAccountSuspendedError, Logger } from '@rallia/shared-services';
import { lightHaptic, mediumHaptic, successHaptic, warningHaptic } from '@rallia/shared-utils';

import { useSignInErrorMessage } from '#/features/auth/hooks/useSignInErrorMessage';
import { useAuth, useTranslation } from '#/hooks';
import { supabase } from '#/lib/supabase';
import { checkOnboardingStatus, RESEND_COOLDOWN_SECONDS } from '#/features/auth/utils';
import * as Analytics from '#/services/analytics';

interface UseAuthWizardOptions {
  /**
   * Callback to show OTP verification errors (wrong/expired code).
   * If provided, this will be called instead of Alert.alert for verification errors.
   * Use this to integrate with toast notifications.
   */
  onVerificationError?: (message: string) => void;
  /**
   * Callback to show general error messages (email submit, resend errors).
   * If provided, this will be called instead of Alert.alert for errors.
   */
  onError?: (message: string) => void;
  /**
   * Callback to show success messages (resend code sent).
   * If provided, this will be called instead of Alert.alert for success.
   */
  onSuccess?: (message: string) => void;
  /**
   * Callback to show warning messages (rate limit cooldown).
   * If provided, this will be called instead of Alert.alert for warnings.
   */
  onWarning?: (message: string) => void;
}

interface UseAuthWizardReturn {
  // State
  email: string;
  setEmail: (email: string) => void;
  code: string;
  setCode: (code: string) => void;
  isLoading: boolean;
  errorMessage: string;

  // Rate limiting
  resendCooldown: number;
  canResend: boolean;
  /** Email that the last OTP was successfully sent to. */
  lastSubmittedEmail: string;

  // Actions
  handleEmailSubmit: () => Promise<boolean>;
  handleResendCode: () => Promise<void>;
  handleVerifyCode: () => Promise<{ success: boolean; needsOnboarding: boolean }>;
  resetState: () => void;

  // Validation
  isEmailValid: boolean;
  isCodeComplete: boolean;
}

/**
 * Email validation regex
 */
const isValidEmail = (email: string): boolean => {
  const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
  return emailRegex.test(email.trim());
};

export function useAuthWizard(options: UseAuthWizardOptions = {}): UseAuthWizardReturn {
  const { onVerificationError, onError, onSuccess, onWarning } = options;
  const { signInWithEmail, verifyOtp } = useAuth();
  const { t, locale } = useTranslation();
  const signInErrorMessage = useSignInErrorMessage();

  // State
  const [email, setEmail] = useState('');
  const [code, setCode] = useState('');
  const [isLoading, setIsLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState('');
  // Email that the last OTP was sent to. Used to decide whether tapping
  // Continue on step 1 during an active cooldown should re-send or just
  // re-open the OTP step with the still-valid code.
  const [lastSubmittedEmail, setLastSubmittedEmail] = useState('');

  // Rate limiting state
  const [resendCooldown, setResendCooldown] = useState(0);
  const cooldownIntervalRef = useRef<ReturnType<typeof setInterval> | null>(null);

  // Computed
  const isEmailValid = isValidEmail(email);
  const isCodeComplete = code.length === 6;
  const canResend = resendCooldown === 0 && !isLoading;

  /**
   * Start the resend cooldown timer
   */
  const startResendCooldown = useCallback(() => {
    setResendCooldown(RESEND_COOLDOWN_SECONDS);

    // Clear any existing interval
    if (cooldownIntervalRef.current) {
      clearInterval(cooldownIntervalRef.current);
    }

    cooldownIntervalRef.current = setInterval(() => {
      setResendCooldown(prev => {
        if (prev <= 1) {
          if (cooldownIntervalRef.current) {
            clearInterval(cooldownIntervalRef.current);
            cooldownIntervalRef.current = null;
          }
          return 0;
        }
        return prev - 1;
      });
    }, 1000);
  }, []);

  // Cleanup interval on unmount
  useEffect(() => {
    return () => {
      if (cooldownIntervalRef.current) {
        clearInterval(cooldownIntervalRef.current);
      }
    };
  }, []);

  /**
   * Reset all state
   */
  const resetState = useCallback(() => {
    setEmail('');
    setCode('');
    setErrorMessage('');
    setIsLoading(false);
    setResendCooldown(0);
    setLastSubmittedEmail('');
    if (cooldownIntervalRef.current) {
      clearInterval(cooldownIntervalRef.current);
      cooldownIntervalRef.current = null;
    }
  }, []);

  // =============================================================================
  // MESSAGE DISPLAY HELPERS
  // =============================================================================

  /**
   * Show error message using callback or fallback to Alert
   */
  const showError = useCallback(
    (message: string) => {
      if (onError) {
        onError(message);
      } else {
        Alert.alert(t('common.error'), message);
      }
    },
    [onError, t]
  );

  /**
   * Show success message using callback or fallback to Alert
   */
  const showSuccess = useCallback(
    (message: string) => {
      if (onSuccess) {
        onSuccess(message);
      } else {
        Alert.alert(t('common.success'), message);
      }
    },
    [onSuccess, t]
  );

  /**
   * Show warning message using callback or fallback to Alert
   */
  const showWarning = useCallback(
    (message: string) => {
      if (onWarning) {
        onWarning(message);
      } else {
        Alert.alert(t('auth.pleaseWait'), message);
      }
    },
    [onWarning, t]
  );

  /**
   * Show verification error using callback or fallback to Alert
   */
  const showVerificationError = useCallback(
    (message: string) => {
      if (onVerificationError) {
        onVerificationError(message);
      } else {
        Alert.alert(t('common.error'), message);
      }
    },
    [onVerificationError, t]
  );

  // =============================================================================
  // AUTH ACTIONS
  // =============================================================================

  /**
   * Submit email for OTP
   * @returns true if OTP was sent successfully
   */
  const handleEmailSubmit = useCallback(async (): Promise<boolean> => {
    if (!isEmailValid) return false;

    mediumHaptic();
    setIsLoading(true);
    setErrorMessage('');

    try {
      Analytics.signInStarted({ method: 'email' });
      Logger.debug('Sending OTP via Supabase SDK', { emailDomain: email.split('@')[1] });

      const result = await signInWithEmail(email, { data: { locale } });

      if (result.success) {
        Logger.info('OTP sent successfully', { emailDomain: email.split('@')[1] });
        setLastSubmittedEmail(email);
        startResendCooldown(); // Start cooldown after successful send
        setIsLoading(false);
        return true;
      } else {
        // The toast sits behind the keyboard.
        Keyboard.dismiss();
        const friendlyError = signInErrorMessage(result.error);
        setErrorMessage(friendlyError);
        showError(friendlyError);
        warningHaptic();
        setIsLoading(false);
        return false;
      }
    } catch (error) {
      Logger.error('Failed to send OTP', error as Error, { emailDomain: email.split('@')[1] });
      Keyboard.dismiss();
      const friendlyError = signInErrorMessage(error);
      setErrorMessage(friendlyError);
      showError(friendlyError);
      warningHaptic();
      setIsLoading(false);
      return false;
    }
  }, [
    email,
    isEmailValid,
    locale,
    signInWithEmail,
    startResendCooldown,
    showError,
    signInErrorMessage,
  ]);

  /**
   * Resend verification code (with rate limiting)
   */
  const handleResendCode = useCallback(async (): Promise<void> => {
    // Check rate limiting
    if (!canResend) {
      warningHaptic();
      if (resendCooldown > 0) {
        showWarning(t('auth.resendIn', { seconds: resendCooldown }));
      }
      return;
    }

    lightHaptic();
    setIsLoading(true);
    setErrorMessage('');
    setCode(''); // Clear the input field when resending

    try {
      const result = await signInWithEmail(email, { data: { locale } });

      if (result.success) {
        Logger.info('OTP resent successfully', { emailDomain: email.split('@')[1] });
        setCode(''); // Clear any code currently entered so user can type the new one
        setLastSubmittedEmail(email);
        startResendCooldown(); // Start cooldown after successful resend
        showSuccess(t('auth.verificationCodeSent'));
      } else {
        const friendlyError = signInErrorMessage(result.error);
        setErrorMessage(friendlyError);
        showError(friendlyError);
        warningHaptic();
      }
    } catch (error) {
      Logger.error('Failed to resend OTP', error as Error, { emailDomain: email.split('@')[1] });
      const friendlyError = signInErrorMessage(error);
      setErrorMessage(friendlyError);
      showError(friendlyError);
      warningHaptic();
    } finally {
      setIsLoading(false);
    }
  }, [
    signInErrorMessage,
    email,
    locale,
    signInWithEmail,
    canResend,
    resendCooldown,
    startResendCooldown,
    showError,
    showSuccess,
    showWarning,
    t,
  ]);

  /**
   * Verify OTP code
   * @returns object with success status and whether user needs onboarding
   */
  const handleVerifyCode = useCallback(async (): Promise<{
    success: boolean;
    needsOnboarding: boolean;
  }> => {
    if (code.length !== 6) {
      warningHaptic();
      showVerificationError(t('auth.enterAllDigits'));
      return { success: false, needsOnboarding: false };
    }

    mediumHaptic();
    setIsLoading(true);
    setErrorMessage('');

    try {
      Logger.debug('Verifying OTP via Supabase SDK', {
        emailDomain: email.split('@')[1],
        codeLength: code.length,
      });

      const result = await verifyOtp(email, code);

      if (!result.success) {
        // The toast sits behind the number pad.
        if (isAccountSuspendedError(result.error)) Keyboard.dismiss();
        const friendlyError = signInErrorMessage(result.error);
        setErrorMessage(friendlyError);
        showVerificationError(friendlyError);
        warningHaptic();
        setIsLoading(false);
        return { success: false, needsOnboarding: false };
      }

      // Use the user returned directly from verifyOtp (no need to fetch session separately)
      const userId = result.user?.id;

      if (!userId) {
        Logger.error('No user ID after OTP verification', new Error('Missing userId'));
        const friendlyError = t('auth.authFailed');
        setErrorMessage(friendlyError);
        showVerificationError(friendlyError);
        warningHaptic();
        setIsLoading(false);
        return { success: false, needsOnboarding: false };
      }

      Logger.info('User authenticated successfully', { userId, emailDomain: email.split('@')[1] });

      // Store current locale in auth user_metadata so the next OTP email is in the right language
      supabase.auth.updateUser({ data: { locale } }).then(({ error: updateError }) => {
        if (updateError) {
          Logger.debug('Could not sync locale to auth user_metadata', {
            error: updateError.message,
          });
        }
      });

      // Check onboarding status using shared utility
      const needsOnboarding = await checkOnboardingStatus(userId);
      Analytics.signInCompleted({ method: 'email', is_new_user: needsOnboarding });

      Logger.logNavigation(
        needsOnboarding ? 'new_user_start_onboarding' : 'returning_user_skip_onboarding',
        {
          userId,
          needsOnboarding,
        }
      );

      successHaptic();
      setIsLoading(false);
      return { success: true, needsOnboarding };
    } catch (error) {
      Logger.error('Error during OTP verification', error as Error);
      const friendlyError = signInErrorMessage(error);
      setErrorMessage(friendlyError);
      showVerificationError(friendlyError);
      warningHaptic();
      setIsLoading(false);
      return { success: false, needsOnboarding: false };
    }
  }, [code, email, locale, verifyOtp, showVerificationError, signInErrorMessage, t]);

  return {
    // State
    email,
    setEmail,
    code,
    setCode,
    isLoading,
    errorMessage,

    // Rate limiting
    resendCooldown,
    canResend,
    lastSubmittedEmail,

    // Actions
    handleEmailSubmit,
    handleResendCode,
    handleVerifyCode,
    resetState,

    // Validation
    isEmailValid,
    isCodeComplete,
  };
}

export default useAuthWizard;
