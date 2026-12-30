/** Known sign-in errors, by a piece of their code or message, first match wins. */
const AUTH_ERROR_KEYS = [
  // Supabase
  ['SIGNUP_BLOCKED', 'auth.errors.signupBlocked'],
  // What the sign-in service answers when the database refuses a new account.
  ['Database error saving new user', 'auth.errors.signupBlocked'],
  ['Invalid login credentials', 'auth.errors.invalidCredentials'],
  ['Email not confirmed', 'auth.errors.emailNotConfirmed'],
  ['User not found', 'auth.errors.userNotFound'],
  ['Unable to validate email address', 'auth.errors.invalidEmail'],
  ['Invalid OTP', 'auth.invalidCode'],
  ['Token has expired', 'auth.codeExpired'],
  ['otp_expired', 'auth.codeExpired'],
  ['otp_disabled', 'auth.errors.codeUnavailable'],
  ['rate limit exceeded', 'auth.errors.tooManyAttempts'],
  ['over_email_send_rate_limit', 'auth.errors.waitBeforeNewCode'],
  ['you can only request this after', 'auth.errors.waitBeforeNewCode'],

  // Google
  ['SIGN_IN_CANCELLED', 'auth.errors.cancelled'],
  ['IN_PROGRESS', 'auth.errors.inProgress'],
  ['PLAY_SERVICES_NOT_AVAILABLE', 'auth.errors.playServices'],
  ['DEVELOPER_ERROR', 'auth.errors.configuration'],
  ['Unacceptable audience', 'auth.errors.configuration'],

  // Apple
  ['ERR_REQUEST_CANCELED', 'auth.errors.cancelled'],
  ['ERR_REQUEST_NOT_HANDLED', 'auth.errors.appleUnavailable'],
  ['ERR_REQUEST_FAILED', 'auth.errors.appleFailed'],
  ['ERR_REQUEST_UNKNOWN', 'auth.errors.appleFailed'],

  // Network
  ['Network request failed', 'auth.errors.connection'],
  ['Failed to fetch', 'auth.errors.connection'],
  ['NetworkError', 'auth.errors.connection'],
  ['AuthRetryableFetchError', 'auth.errors.connection'],
  ['timeout', 'auth.errors.timeout'],

  // Generic
  ['AuthApiError', 'auth.authFailed'],
  ['AuthSessionMissingError', 'auth.sessionExpired'],
  ['No ID token received', 'auth.errors.signInFailed'],
  ['No identity token received', 'auth.errors.signInFailed'],
  ['No user returned', 'auth.errors.signInFailed'],
] as const;

export type AuthErrorKey = (typeof AUTH_ERROR_KEYS)[number][1] | 'auth.errors.generic';

function messageOf(error: unknown): string {
  if (typeof error === 'string') return error;
  if (typeof error !== 'object' || error === null) return '';
  const { message, error_description, code } = error as Record<string, unknown>;
  return [message, error_description, code].find(v => typeof v === 'string' && v !== '') as string;
}

/** Translation key for a sign-in error. The server's own words are English, so never shown. */
export function authErrorKey(error: unknown): AuthErrorKey {
  const message = (messageOf(error) ?? '').toLowerCase();
  const known = AUTH_ERROR_KEYS.find(([pattern]) => message.includes(pattern.toLowerCase()));
  return known ? known[1] : 'auth.errors.generic';
}
