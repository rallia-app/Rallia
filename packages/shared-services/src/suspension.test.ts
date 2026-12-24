import { isAccountSuspendedError } from './suspension';

describe('isAccountSuspendedError', () => {
  it('recognises a refused API call and a refused sign-in', () => {
    expect(isAccountSuspendedError({ code: 'ACCOUNT_SUSPENDED', message: 'x' })).toBe(true);
    expect(isAccountSuspendedError({ code: 'user_banned', message: 'User is banned' })).toBe(true);
    expect(isAccountSuspendedError(new Error('User is banned'))).toBe(true);
  });

  it('leaves other refusals alone', () => {
    expect(isAccountSuspendedError({ code: '42501', message: 'permission denied' })).toBe(false);
    expect(isAccountSuspendedError(null)).toBe(false);
    expect(isAccountSuspendedError('User is banned')).toBe(false);
  });
});
