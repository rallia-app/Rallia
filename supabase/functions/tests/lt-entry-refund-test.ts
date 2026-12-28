import { assertEquals, assertRejects } from 'jsr:@std/assert';

import { executeEntryRefund } from '../_shared/lt-entry-refund.ts';

import type Stripe from 'stripe';

// 15.00 entry, 0.86 service fee and tax: the card was charged 15.86.
const ENTRY = 1500;
const CHARGED = 1586;

interface Fake {
  refunded: number;
  reversed: number;
  /** Runs before the refund is created, once: a hand refund in the dashboard. */
  onReversal?: () => void;
  onRefund?: () => void;
  refuseRefund?: boolean;
  disputed?: string;
}

/** Just enough of Stripe: it keeps the amounts and refuses more than was charged. */
function fakeStripe(state: Fake): Stripe {
  const charge = () => ({
    id: 'ch_1',
    transfer: 'tr_1',
    amount_refunded: state.refunded,
    disputed: !!state.disputed,
  });
  return {
    charges: { retrieve: () => Promise.resolve(charge()) },
    transfers: {
      retrieve: () => Promise.resolve({ amount: ENTRY, amount_reversed: state.reversed }),
      createReversal: (_id: string, p: { amount: number }) => {
        state.reversed += p.amount;
        state.onReversal?.();
        return Promise.resolve({});
      },
    },
    disputes: { list: () => Promise.resolve({ data: [{ status: state.disputed }] }) },
    refunds: {
      create: (p: { amount: number }) => {
        state.onRefund?.();
        if (state.refuseRefund || state.refunded + p.amount > CHARGED) {
          return Promise.reject(new Error('refused'));
        }
        state.refunded += p.amount;
        return Promise.resolve({});
      },
    },
  } as unknown as Stripe;
}

const run = (state: Fake) =>
  executeEntryRefund(fakeStripe(state), {
    paymentId: 'p1',
    paymentIntentId: 'pi_1',
    chargeId: 'ch_1',
    refundableEntryCents: ENTRY,
    reason: 'event_cancelled',
    idempotencyPrefix: 'test',
  });

Deno.test('partly refunded by hand, then removed: only the rest goes back', async () => {
  const state: Fake = { refunded: 500, reversed: 0 };
  assertEquals(await run(state), { refundedCents: 1000, reversedCents: ENTRY, overCents: 0 });
  assertEquals(state.refunded, ENTRY);
});

Deno.test('run again: nothing more moves', async () => {
  const state: Fake = { refunded: 500, reversed: 0 };
  await run(state);
  assertEquals(await run(state), { refundedCents: 0, reversedCents: 0, overCents: 0 });
  assertEquals(state, { refunded: ENTRY, reversed: ENTRY });
});

Deno.test('refund refused, then retried: the player gets the rest once', async () => {
  const state: Fake = { refunded: 500, reversed: 0, refuseRefund: true };
  await assertRejects(() => run(state), Error, 'refused');
  assertEquals(state.refunded, 500);
  state.refuseRefund = false;
  await run(state);
  assertEquals([state.refunded, state.reversed], [ENTRY, ENTRY]);
});

Deno.test('a second hand refund while ours is running is taken off ours', async () => {
  const state: Fake = { refunded: 500, reversed: 0 };
  state.onReversal = () => (state.refunded += 50);
  assertEquals((await run(state)).refundedCents, 950);
  assertEquals(state.refunded, ENTRY);
});

Deno.test('a hand refund that finishes it leaves nothing to send', async () => {
  const state: Fake = { refunded: 500, reversed: 0 };
  state.onReversal = () => (state.refunded = ENTRY);
  assertEquals((await run(state)).refundedCents, 0);
  assertEquals(state.refunded, ENTRY);
});

Deno.test('same instant: Stripe refuses past the charge, and the retry is exact', async () => {
  const state: Fake = { refunded: 500, reversed: 0 };
  state.onRefund = () => {
    state.refunded += 300;
    state.onRefund = undefined;
  };
  await assertRejects(() => run(state), Error, 'refused');
  assertEquals((await run(state)).refundedCents, 700);
  assertEquals(state.refunded, ENTRY);
});

Deno.test('same instant, amount within the service fee: reported, never silent', async () => {
  const state: Fake = { refunded: 500, reversed: 0 };
  state.onRefund = () => (state.refunded += 50);
  assertEquals((await run(state)).overCents, 50);
});

Deno.test('open bank dispute: nothing moves, not even from the organizer', async () => {
  const state: Fake = { refunded: 500, reversed: 0, disputed: 'needs_response' };
  await assertRejects(() => run(state), Error, 'card dispute');
  assertEquals([state.refunded, state.reversed], [500, 0]);
});
