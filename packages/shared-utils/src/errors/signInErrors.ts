/** Codes a sign-in page may read in its address, each with a text under `signIn.errors`. */
export const SIGN_IN_ERROR_CODES = [
  'account_suspended',
  'admin_check_failed',
  'admin_creation_failed',
  'already_accepted',
  'email_mismatch',
  'invalid_callback',
  'invalid_invitation',
  'invalid_invitation_status',
  'invitation_expired',
  'invitation_not_found',
  'invitation_revoked',
  'member_creation_failed',
  'not_admin',
  'sign_in_failed',
] as const;

export type SignInErrorCode = (typeof SIGN_IN_ERROR_CODES)[number];

/** The known code found in a page address, or the general one; never the text itself. */
export function readSignInErrorCode(value: unknown): SignInErrorCode | null {
  if (value === undefined || value === null || value === '') return null;
  return SIGN_IN_ERROR_CODES.find(code => code === value) ?? 'sign_in_failed';
}
