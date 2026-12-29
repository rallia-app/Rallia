import en from '../../../shared-translations/src/locales/en-US.json';
import fr from '../../../shared-translations/src/locales/fr-CA.json';
import { readSignInErrorCode, SIGN_IN_ERROR_CODES } from './signInErrors';

describe('readSignInErrorCode', () => {
  it('keeps every known code', () => {
    for (const code of SIGN_IN_ERROR_CODES) expect(readSignInErrorCode(code)).toBe(code);
  });

  it.each([
    'Your account is blocked, call us',
    'not_admin ',
    'constructor',
    '%',
    ['not_admin', 'x'],
  ])('turns %j into the general message', typed => {
    expect(readSignInErrorCode(typed)).toBe('sign_in_failed');
  });

  it('shows nothing when the address has no error', () => {
    expect(readSignInErrorCode(undefined)).toBeNull();
    expect(readSignInErrorCode('')).toBeNull();
  });

  it('has a text for every code in both languages', () => {
    for (const texts of [en.signIn.errors, fr.signIn.errors]) {
      expect(Object.keys(texts).sort()).toEqual([...SIGN_IN_ERROR_CODES].sort());
    }
  });
});
