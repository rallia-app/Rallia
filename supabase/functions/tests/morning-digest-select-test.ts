import { assertEquals } from 'jsr:@std/assert';

import { selectDigestSections } from '../send-morning-digest/select.ts';
import type { DigestMatch, DigestSuggestion } from '../send-morning-digest/template.ts';

const game = (id: string) => ({ id }) as unknown as DigestMatch;
const sug = (id: string) => ({ opponent_id: id }) as unknown as DigestSuggestion;

function ids(sections: ReturnType<typeof selectDigestSections>) {
  return sections.map(s => ({
    sport: s.sportName,
    items: s.items.map(i => (i.kind === 'match' ? `g:${i.data.id}` : `s:${i.data.opponent_id}`)),
  }));
}

Deno.test('keeps the three best games across sports, best sport first', () => {
  const out = selectDigestSections(
    [
      {
        sportId: 't',
        sportName: 'tennis',
        games: [
          { score: 0.6, data: game('t1') },
          { score: 0.2, data: game('t2') },
        ],
        suggestions: [],
      },
      {
        sportId: 'p',
        sportName: 'pickleball',
        games: [
          { score: 0.9, data: game('p1') },
          { score: 0.5, data: game('p2') },
          { score: 0.1, data: game('p3') },
        ],
        suggestions: [],
      },
    ],
    3
  );
  assertEquals(ids(out), [
    { sport: 'pickleball', items: ['g:p1', 'g:p2'] },
    { sport: 'tennis', items: ['g:t1'] },
  ]);
});

Deno.test('suggestions only fill the gap left by games', () => {
  const out = selectDigestSections(
    [
      {
        sportId: 't',
        sportName: 'tennis',
        games: [{ score: 0.4, data: game('t1') }],
        suggestions: [{ score: 0.3, data: sug('a') }],
      },
      {
        sportId: 'p',
        sportName: 'pickleball',
        games: [],
        suggestions: [
          { score: 0.8, data: sug('b') },
          { score: 0.1, data: sug('c') },
        ],
      },
    ],
    3
  );
  assertEquals(ids(out), [
    { sport: 'tennis', items: ['g:t1', 's:a'] },
    { sport: 'pickleball', items: ['s:b'] },
  ]);
});

Deno.test('a full set of games leaves no room for suggestions', () => {
  const out = selectDigestSections(
    [
      {
        sportId: 't',
        sportName: 'tennis',
        games: [
          { score: 0.5, data: game('t1') },
          { score: 0.4, data: game('t2') },
          { score: 0.3, data: game('t3') },
        ],
        suggestions: [{ score: 0.99, data: sug('a') }],
      },
    ],
    3
  );
  assertEquals(ids(out), [{ sport: 'tennis', items: ['g:t1', 'g:t2', 'g:t3'] }]);
});

Deno.test('nothing to show gives no sections', () => {
  assertEquals(selectDigestSections([], 3), []);
});
