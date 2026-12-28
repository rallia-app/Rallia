const linked: Record<string, string[]> = { tournament_matches: [], session_matches: [] };

jest.mock('../supabase', () => ({
  supabase: {
    rpc: () => Promise.resolve({ data: { hasResult: true, contestable: true }, error: null }),
    from: (table: string) => ({
      select: () => ({
        eq: (_column: string, matchId: string) =>
          Promise.resolve({
            count: linked[table].filter(id => id === matchId).length,
            error: null,
          }),
      }),
    }),
  },
}));

import { getMatchContestState } from './playedMatchService';

describe('who settles a contested score', () => {
  beforeEach(() => {
    linked.tournament_matches = ['tournament-game'];
    linked.session_matches = ['league-game'];
  });

  it.each([
    ['friendly-game', false],
    ['tournament-game', true],
    ['league-game', true],
  ])('%s: organizer decides = %s', async (matchId, expected) => {
    const state = await getMatchContestState(matchId);
    expect(state.contestable).toBe(true);
    expect(state.organizerDecides).toBe(expected);
  });
});
