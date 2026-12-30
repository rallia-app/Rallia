import en from '../../../shared-translations/src/locales/en-US.json';
import fr from '../../../shared-translations/src/locales/fr-CA.json';

import { authErrorKey } from './authErrorKey';

type Tree = { [key: string]: string | Tree };

const read = (tree: unknown, path: string) =>
  path
    .split('.')
    .reduce<
      string | Tree | undefined
    >((node, key) => (typeof node === 'object' ? node[key] : undefined), tree as Tree);

const CASES: [unknown, string][] = [
  [{ message: 'SIGNUP_BLOCKED', code: 'PT403' }, 'auth.errors.signupBlocked'],
  [
    { message: 'Database error saving new user', code: 'unexpected_failure', status: 500 },
    'auth.errors.signupBlocked',
  ],
  ['Token has expired or is invalid', 'auth.codeExpired'],
  [new Error('Network request failed'), 'auth.errors.connection'],
  [{ message: 'email rate limit exceeded' }, 'auth.errors.tooManyAttempts'],
  [
    { message: 'For security purposes, you can only request this after 42 seconds.' },
    'auth.errors.waitBeforeNewCode',
  ],
  [{ message: 'Unable to validate email address: invalid format' }, 'auth.errors.invalidEmail'],
  [{ code: 'IN_PROGRESS' }, 'auth.errors.inProgress'],
  [new Error('No ID token received from Google'), 'auth.errors.signInFailed'],
  ['[AuthApiError: something]', 'auth.authFailed'],
  ['Signups not allowed for otp', 'auth.errors.generic'],
  [{ message: 42 }, 'auth.errors.generic'],
  [null, 'auth.errors.generic'],
];

it.each(CASES)('%p reads as %s, in both languages', (error, key) => {
  expect(authErrorKey(error)).toBe(key);
  const [english, french] = [read(en, key), read(fr, key)];
  expect(typeof english).toBe('string');
  expect(typeof french).toBe('string');
  expect(french).not.toBe(english);
});
