import { assertEquals } from 'jsr:@std/assert';
import type { SupabaseClient } from 'jsr:@supabase/supabase-js@2';

import { composeJustForYou } from '../_shared/justForYouComposer.ts';

const ME = 'me';

function game(id: string, host: string, others: string[] = []) {
  return {
    id,
    created_by: host,
    match_date: '2099-01-01',
    start_time: '10:00:00',
    end_time: '11:00:00',
    format: 'doubles',
    participants: [host, ...others].map(player_id => ({ player_id, status: 'joined' })),
  };
}

const GAMES = [
  game('by-blocked', 'blocked'),
  game('by-blocker', 'blocker'),
  game('by-other', 'other'),
  game('by-other-with-blocked', 'other', ['blocked']),
];

function fakeSupabase(blocks: { data: unknown; error: { message: string } | null }) {
  const tables: Record<string, unknown> = {
    match: { data: GAMES, error: null },
    player_block: blocks,
  };
  return {
    rpc: (name: string) =>
      Promise.resolve({
        data:
          name === 'search_matches_nearby'
            ? GAMES.map(g => ({ match_id: g.id, distance_meters: 100 }))
            : [],
        error: null,
      }),
    from: (table: string) => ({
      select: () => ({
        in: () => Promise.resolve(tables[table]),
        or: () => Promise.resolve(tables[table]),
      }),
    }),
  } as unknown as SupabaseClient;
}

async function shown(supabase: SupabaseClient): Promise<string[]> {
  const { matches } = await composeJustForYou({
    supabase,
    playerId: ME,
    sportId: 'sport',
    latitude: 0,
    longitude: 0,
    maxDistanceKm: 10,
    scoringPreferences: {} as never,
    excludeUserIds: [ME],
  });
  return matches.map(m => m.id).sort();
}

Deno.test('digest leaves out games hosted by either half of a block', async () => {
  const data = [
    { player_id: ME, blocked_player_id: 'blocked' },
    { player_id: 'blocker', blocked_player_id: ME },
  ];
  assertEquals(await shown(fakeSupabase({ data, error: null })), [
    'by-other',
    'by-other-with-blocked',
  ]);
});

Deno.test('digest shows every game when there is no block', async () => {
  assertEquals((await shown(fakeSupabase({ data: [], error: null }))).length, GAMES.length);
});

Deno.test('digest shows no game when the block list cannot be read', async () => {
  assertEquals(await shown(fakeSupabase({ data: null, error: { message: 'down' } })), []);
});
