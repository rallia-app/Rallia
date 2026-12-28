const inserted: Array<{ user_id: string; body: string }> = [];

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

import { notifyPlayerJoined } from './notificationFactory';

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
