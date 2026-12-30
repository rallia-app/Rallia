/**
 * Error Handler - Platform-agnostic exports
 *
 * Automatically selects the correct implementation based on platform
 */

export { authErrorKey, type AuthErrorKey } from './authErrorKey';

export {
  showError,
  showSuccess,
  showWarning,
  showConfirmation,
  showDestructiveConfirmation,
} from './errorHandler';

export { readSignInErrorCode, SIGN_IN_ERROR_CODES, type SignInErrorCode } from './signInErrors';
