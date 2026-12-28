const rows = [
  { id: 'active', status: 'active' },
  { id: 'paused', status: 'paused' },
  { id: 'closed', status: 'closed' },
];

jest.mock('../supabase', () => ({
  supabase: {
    from: () => {
      let result = rows;
      const builder = {
        select: () => builder,
        order: () => builder,
        eq: (column: string, value: string) => {
          if (column === 'status') result = result.filter(row => row.status === value);
          return builder;
        },
        in: (_column: string, values: string[]) => {
          result = result.filter(row => values.includes(row.status));
          return builder;
        },
        then: (resolve: (value: unknown) => unknown) =>
          Promise.resolve({ data: result, error: null }).then(resolve),
      };
      return builder;
    },
  },
}));

import { listPublicLeagues } from './leagueService';

it('discovery only lists leagues a player can join', async () => {
  const leagues = await listPublicLeagues();
  expect(leagues.map(league => league.id)).toEqual(['active']);
});
