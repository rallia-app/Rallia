import { assert, assertEquals } from 'jsr:@std/assert@1';

import { type GameSchedule, gameTimes } from '../send-notification/game-times.ts';
import type { NotificationRecord } from '../send-notification/types.ts';

Deno.env.set('SUPABASE_URL', 'https://project.supabase.co');
const { generateEmailHtml } = await import('../send-notification/templates/match.ts');

const MONTREAL = 'America/Toronto';
const CALIFORNIA = 'America/Los_Angeles';
const game = (changes: Partial<GameSchedule>): GameSchedule => ({
  match_date: '2026-07-10',
  start_time: '18:00:00',
  end_time: '19:00:00',
  duration: '60',
  custom_duration_minutes: null,
  timezone: MONTREAL,
  ...changes,
});
const span = (changes: Partial<GameSchedule>) => {
  const times = gameTimes(game(changes));
  return times && [times.start.toISOString().slice(0, 16), times.end.toISOString().slice(0, 16)];
};

const email = (schedule: GameSchedule | null, type = 'match_join_accepted') =>
  generateEmailHtml(
    {
      id: 'n',
      user_id: 'u',
      organization_id: null,
      type,
      target_id: 'm',
      title: 'Ta partie',
      body: null,
      payload: { matchId: 'm', matchDate: '2026-07-10', startTime: '18:00', sportName: 'tennis' },
      priority: 'high',
      scheduled_at: null,
      expires_at: null,
      read_at: null,
      created_at: '2026-07-01T00:00:00Z',
      updated_at: '2026-07-01T00:00:00Z',
    } as NotificationRecord,
    'fr-CA',
    'https://www.rallia.ca',
    undefined,
    schedule && gameTimes(schedule)
  );
const googleDates = (html: string) => /[?&;]dates=([^&"]+)/.exec(html)?.[1];

// The real file behind the second button, without opening a port.
let calendarFile: (req: Request) => Promise<Response>;
const serve = Deno.serve;
Deno.serve = ((handler: typeof calendarFile) => {
  calendarFile = handler;
}) as unknown as typeof Deno.serve;
await import('../calendar-event/index.ts');
Deno.serve = serve;
async function fileLines(html: string): Promise<string[]> {
  const link = /href="([^"]*functions\/v1\/calendar-event[^"]*)"/.exec(html)?.[1];
  assert(link, 'no calendar file link');
  const response = await calendarFile(new Request(link.replaceAll('&amp;', '&')));
  return (await response.text()).split('\r\n').filter(line => /^DT(START|END)/.test(line));
}

Deno.test('a game goes to the calendar at its real hour, Google and file', async () => {
  for (const [name, schedule, start, end] of [
    ['Montreal, summer', game({}), '20260710T220000Z', '20260710T230000Z'],
    [
      'Montreal, winter',
      game({ match_date: '2027-01-15' }),
      '20270115T230000Z',
      '20270116T000000Z',
    ],
    [
      'Montreal, 9 p.m. is the next day',
      game({ start_time: '21:00' }),
      '20260711T010000Z',
      '20260711T020000Z',
    ],
    ['California, summer', game({ timezone: CALIFORNIA }), '20260711T010000Z', '20260711T020000Z'],
    [
      'California, winter',
      game({ timezone: CALIFORNIA, match_date: '2027-01-15' }),
      '20270116T020000Z',
      '20270116T030000Z',
    ],
    ['a morning game', game({ start_time: '07:30:00' }), '20260710T113000Z', '20260710T123000Z'],
  ] as const) {
    const html = email(schedule);
    assertEquals(googleDates(html), `${start}/${end}`, name);
    assertEquals(await fileLines(html), [`DTSTART:${start}`, `DTEND:${end}`], name);
  }
});

Deno.test('the calendar blocks the real length of the game', () => {
  const start = '2026-07-10T22:00';
  assertEquals(span({ duration: '30' }), [start, '2026-07-10T22:30']);
  assertEquals(span({ duration: '90' }), [start, '2026-07-10T23:30']);
  assertEquals(span({ duration: '120' }), [start, '2026-07-11T00:00']);
  assertEquals(span({ duration: 'custom', custom_duration_minutes: 75 }), [
    start,
    '2026-07-10T23:15',
  ]);
  // No chosen length: from the end of the game.
  assertEquals(span({ duration: null, end_time: '20:15:00' }), [start, '2026-07-11T00:15']);
  assertEquals(span({ duration: 'custom', end_time: '19:45:00' }), [start, '2026-07-10T23:45']);
  assertEquals(span({ duration: null, start_time: '23:30', end_time: '00:30' }), [
    '2026-07-11T03:30',
    '2026-07-11T04:30',
  ]);
  assertEquals(span({ duration: null, end_time: null }), [start, '2026-07-10T23:00']);
});

Deno.test('days when the clocks change', () => {
  // Spring forward 2027-03-14, fall back 2026-11-01, both at 2 a.m.
  assertEquals(span({ match_date: '2027-03-14', start_time: '01:00' })?.[0], '2027-03-14T06:00');
  assertEquals(span({ match_date: '2027-03-14', start_time: '09:00' })?.[0], '2027-03-14T13:00');
  assertEquals(span({ match_date: '2026-11-01', start_time: '00:30' })?.[0], '2026-11-01T04:30');
  assertEquals(span({ match_date: '2026-11-01', start_time: '09:00' })?.[0], '2026-11-01T14:00');
  assertEquals(
    span({ match_date: '2026-11-01', start_time: '03:00', timezone: CALIFORNIA })?.[0],
    '2026-11-01T11:00'
  );
});

Deno.test('no calendar button without the real hours, or where it makes no sense', () => {
  assertEquals(gameTimes(game({ timezone: 'Nowhere/Land' })), null);
  assertEquals(gameTimes(game({ start_time: 'soon' })), null);
  for (const html of [email(null), email(game({}), 'match_cancelled')]) {
    assert(!html.includes('calendar/render') && !html.includes('calendar-event'));
  }
  for (const type of [
    'match_invitation',
    'match_starting_soon',
    'match_check_in_available',
    'reminder',
  ]) {
    assert(googleDates(email(game({}), type)), type);
  }
});
