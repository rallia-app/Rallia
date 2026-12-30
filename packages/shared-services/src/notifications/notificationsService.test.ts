jest.mock('../supabase', () => ({ supabase: { from: jest.fn() } }));

import { supabase } from '../supabase';

import { getUnreadCountForSport } from './notificationsService';

function mockCount(count: number) {
  const or: string[] = [];
  const query = {
    select: () => query,
    eq: () => query,
    is: () => query,
    or: (filter: string) => {
      or.push(filter);
      return query;
    },
    then: (resolve: (value: unknown) => void) => resolve({ count, error: null }),
  };
  (supabase.from as jest.Mock).mockReturnValue(query);
  return or;
}

const NOT_EXPIRED = 'expires_at.is.null,expires_at.gt.now()';

describe('getUnreadCountForSport', () => {
  it('leaves out only the other sports the player can switch to', async () => {
    const or = mockCount(3);

    await expect(getUnreadCountForSport('user-1', ['pickleball'])).resolves.toBe(3);

    expect(or).toEqual([
      NOT_EXPIRED,
      'payload->>sportName.is.null,payload->>sportName.not.in.(pickleball)',
    ]);
  });

  it('counts everything when there is no other sport, a turned off one included', async () => {
    const or = mockCount(4);

    await expect(getUnreadCountForSport('user-1', [])).resolves.toBe(4);

    expect(or).toEqual([NOT_EXPIRED]);
  });
});
