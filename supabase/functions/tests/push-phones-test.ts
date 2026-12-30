import { assertEquals } from 'jsr:@std/assert@1';

import { isPhoneGone, readTickets } from '../_shared/push-tickets.ts';
import { sendPush } from '../send-notification/handlers/push.ts';
import type { NotificationRecord } from '../send-notification/types.ts';

const PHONE = 'ExponentPushToken[phone]';
const TABLET = 'ExponentPushToken[tablet]';
const notice = {
  id: 'n',
  type: 'match_cancelled',
  title: 'T',
  body: 'B',
  payload: {},
  priority: 'urgent',
};

/** Expo answers one message with one ticket, not a list. */
async function send(phones: string[], errors: Record<string, string> = {}) {
  const sent: string[] = [];
  const forgotten: string[] = [];
  const db = {
    from: (table: string) => ({
      delete: () => ({
        eq: (_column: string, token: string) => {
          forgotten.push(`${table}:${token}`);
          return Promise.resolve({ error: null });
        },
      }),
    }),
  };
  const realFetch = globalThis.fetch;
  globalThis.fetch = ((_url: string, init: RequestInit) => {
    const { to } = JSON.parse(String(init.body));
    sent.push(to);
    if (errors[to] === 'offline') return Promise.reject(new Error('offline'));
    const data = errors[to]
      ? { status: 'error', message: errors[to], details: { error: errors[to] } }
      : { status: 'ok', id: `ticket-${to}` };
    return Promise.resolve(Response.json({ data }));
  }) as typeof fetch;
  try {
    const result = await sendPush(notice as unknown as NotificationRecord, phones, 1, db as never);
    return { sent, forgotten, result };
  } finally {
    globalThis.fetch = realFetch;
  }
}

Deno.test('every phone of the account gets the push once', async () => {
  const { sent, forgotten, result } = await send([PHONE, TABLET]);
  assertEquals(sent.sort(), [PHONE, TABLET]);
  assertEquals(forgotten, []);
  assertEquals(result.status, 'success');
});

Deno.test('one phone is reported as before', async () => {
  const { result } = await send([PHONE]);
  assertEquals(result, {
    channel: 'push',
    status: 'success',
    providerResponse: { ticketId: `ticket-${PHONE}` },
  });
});

Deno.test('a phone without the app is forgotten and does not stop the other', async () => {
  const { sent, forgotten, result } = await send([PHONE, TABLET], {
    [PHONE]: 'DeviceNotRegistered',
  });
  assertEquals(sent.length, 2);
  assertEquals(forgotten, [`player_push_device:${PHONE}`]);
  assertEquals(result.status, 'success');
});

Deno.test('any other error keeps the phone', async () => {
  for (const error of ['InvalidCredentials', 'MessageRateExceeded', 'MessageTooBig', 'offline']) {
    const { forgotten, result } = await send([PHONE], { [PHONE]: error });
    assertEquals([forgotten, result.status], [[], 'failed'], error);
  }
});

Deno.test('a malformed address is not sent and the other phone is reached', async () => {
  const { sent, result } = await send(['nonsense', TABLET]);
  assertEquals(sent, [TABLET]);
  assertEquals(result.status, 'success');
  assertEquals((await send([])).result.status, 'failed');
});

Deno.test('tickets are read alone or in a list', () => {
  const gone = { status: 'error' as const, details: { error: 'DeviceNotRegistered' } };
  assertEquals(readTickets({ data: gone }), [gone]);
  assertEquals(readTickets({ data: [gone, gone] }).length, 2);
  assertEquals(readTickets({}), []);
  assertEquals(readTickets(null), []);
  assertEquals([isPhoneGone(gone), isPhoneGone({ status: 'ok' })], [true, false]);
});
