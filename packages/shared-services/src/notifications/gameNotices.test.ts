const inserted: Array<{ user_id: string; type: string; body: string; priority: string }> = [];

jest.mock('../supabase', () => ({
  supabase: {
    from: () => ({
      select: () => ({
        in: () =>
          Promise.resolve({
            data: [
              { id: 'fr', preferred_locale: 'fr-CA' },
              { id: 'en', preferred_locale: 'en-US' },
            ],
            error: null,
          }),
      }),
    }),
    rpc: (_name: string, args: { p_notifications: typeof inserted }) => {
      inserted.push(...args.p_notifications);
      return Promise.resolve({ data: [], error: null });
    },
  },
}));

import { notifyMatchUpdated, notifyPlayerJoined } from './notificationFactory';

describe('the "game is full" notice', () => {
  it("writes the date and time in each reader's language", async () => {
    await notifyPlayerJoined(['fr', 'en'], 'm', 'Alex', 'tennis', '2027-01-05', undefined, 0, {
      startTime: '14:30:00',
    });
    const body = (id: string) => inserted.find(n => n.user_id === id)?.body;
    expect(body('fr')).toBe(
      'Alex a pris la dernière place. Ta partie de tennis le 5 janvier à 14:30 est complète.'
    );
    expect(body('en')).toBe(
      'Alex took the last spot. Your tennis game on January 5th at 14:30 is full.'
    );
  });
});

describe('the "game updated" notice', () => {
  it('goes out at high priority, to the given players only', async () => {
    inserted.length = 0;
    await notifyMatchUpdated(['fr', 'en'], 'm', ['startTime'], {
      sportName: 'tennis',
      matchDate: '2027-01-05',
      startTime: '14:30:00',
    });
    expect(inserted.map(n => [n.user_id, n.type, n.priority])).toEqual([
      ['fr', 'match_updated', 'high'],
      ['en', 'match_updated', 'high'],
    ]);
  });
});
