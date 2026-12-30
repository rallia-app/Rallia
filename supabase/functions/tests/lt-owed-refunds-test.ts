import { assertEquals, assertStringIncludes } from 'jsr:@std/assert@1';

import { refundOwedEntries } from '../lt-settle-event-payments/owed-refunds.ts';

interface Owed {
  payment_id: string;
  entry_cents: number;
  full_refund?: boolean;
  intent?: string | null;
}

/** A ledger and a Stripe that keep their state between two runs of the job. */
function world(list: string, owed: Owed[], options: { busy?: string } = {}) {
  const ledger: Record<string, Record<string, unknown>> = {};
  const alerts: Record<string, string>[] = [];
  const stripeState = { reversed: 0, refunded: 0, refundFails: false, disputed: false };
  const admin = {
    rpc: (name: string, args: Record<string, string>) => {
      if (name === list) {
        return Promise.resolve({
          data: owed
            .filter(o => !ledger[o.payment_id])
            .map(o => ({
              stripe_payment_intent_id: o.intent === undefined ? 'pi' : o.intent,
              stripe_charge_id: 'ch',
              currency: 'cad',
              ...o,
            })),
          error: null,
        });
      }
      if (name === 'lt_claim_payment') {
        return Promise.resolve({ data: args.p_payment_id !== options.busy, error: null });
      }
      if (name === 'lt_payment_alert_raise') alerts.push(args);
      return Promise.resolve({ data: null, error: null });
    },
    from: () => ({
      update: (values: Record<string, unknown>) => ({
        eq: (_: string, id: string) => ({
          in: () => {
            ledger[id] = { status: values.status, cents: values.refund_amount_cents };
            return Promise.resolve({ error: null });
          },
        }),
      }),
    }),
  };
  const stripe = {
    charges: {
      retrieve: () =>
        Promise.resolve({
          id: 'ch',
          transfer: 'tr',
          amount_refunded: stripeState.refunded,
          disputed: stripeState.disputed,
        }),
    },
    transfers: {
      retrieve: () => Promise.resolve({ amount: 5000, amount_reversed: stripeState.reversed }),
      createReversal: (_: string, { amount }: { amount: number }) => {
        stripeState.reversed += amount;
        return Promise.resolve({});
      },
    },
    disputes: { list: () => Promise.resolve({ data: [{ status: 'needs_response' }] }) },
    refunds: {
      create: ({ amount }: { amount: number }) => {
        if (stripeState.refundFails) return Promise.reject(new Error('Stripe is down'));
        stripeState.refunded += amount;
        return Promise.resolve({});
      },
    },
  };
  // deno-lint-ignore no-explicit-any
  return { admin: admin as any, stripe: stripe as any, ledger, alerts, stripeState };
}
const LEFT = 'lt_withdraw_refund_candidates';

Deno.test('a player who left gets the part the event promised', async () => {
  const w = world(LEFT, [{ payment_id: 'p', entry_cents: 2500, full_refund: false }]);
  assertEquals(await refundOwedEntries(w.admin, w.stripe, 'withdraw'), 1);
  assertEquals([w.stripeState.reversed, w.stripeState.refunded], [2500, 2500]);
  assertEquals(w.ledger.p, { status: 'partially_refunded', cents: 2500 });
});

Deno.test('a whole entry given back reads refunded, on leaving and on a cancellation', async () => {
  const w = world(LEFT, [{ payment_id: 'p', entry_cents: 5000, full_refund: true }]);
  await refundOwedEntries(w.admin, w.stripe, 'withdraw');
  assertEquals(w.ledger.p.status, 'refunded');
  const c = world('lt_cancel_refund_candidates', [{ payment_id: 'p', entry_cents: 5000 }]);
  await refundOwedEntries(c.admin, c.stripe, 'event_cancelled');
  assertEquals(c.ledger.p.status, 'refunded');
});

Deno.test(
  'refund refused half way: told to the team, then finished once, never twice',
  async () => {
    const w = world(LEFT, [{ payment_id: 'p', entry_cents: 2500, full_refund: false }]);
    w.stripeState.refundFails = true;
    assertEquals(await refundOwedEntries(w.admin, w.stripe, 'withdraw'), 0);
    assertEquals([w.stripeState.reversed, w.stripeState.refunded], [2500, 0]);
    assertEquals(w.ledger, {});
    assertEquals(w.alerts[0].p_key, 'withdraw_refund:p');
    assertStringIncludes(w.alerts[0].p_detail, 'Stripe is down');

    w.stripeState.refundFails = false;
    assertEquals(await refundOwedEntries(w.admin, w.stripe, 'withdraw'), 1);
    assertEquals([w.stripeState.reversed, w.stripeState.refunded], [2500, 2500]);
    assertEquals(await refundOwedEntries(w.admin, w.stripe, 'withdraw'), 0);
    assertEquals(w.stripeState.refunded, 2500);
  }
);

Deno.test('a disputed card takes nothing from the organizer', async () => {
  const w = world(LEFT, [{ payment_id: 'p', entry_cents: 2500, full_refund: false }]);
  w.stripeState.disputed = true;
  assertEquals(await refundOwedEntries(w.admin, w.stripe, 'withdraw'), 0);
  assertEquals(w.stripeState.reversed, 0);
  assertEquals(w.alerts.length, 1);
});

Deno.test(
  'one that another job holds is skipped, one that fails does not stop the next',
  async () => {
    const w = world(
      LEFT,
      [
        { payment_id: 'busy', entry_cents: 2500 },
        { payment_id: 'broken', entry_cents: 2500, intent: null },
        { payment_id: 'credit', entry_cents: 0, intent: null },
      ],
      { busy: 'busy' }
    );
    assertEquals(await refundOwedEntries(w.admin, w.stripe, 'withdraw'), 1);
    assertEquals(Object.keys(w.ledger), ['credit']);
    assertEquals(
      w.alerts.map(a => a.p_key),
      ['withdraw_refund:broken']
    );
  }
);

const REMOVED = 'lt_cancel_refund_candidates';

for (const first of ['withdraw', 'event_cancelled'] as const) {
  Deno.test(`the same entry in both jobs, ${first} first: never more than the entry`, async () => {
    const left = world(LEFT, [{ payment_id: 'p', entry_cents: 2500, full_refund: false }]);
    const removed = world(REMOVED, [{ payment_id: 'p', entry_cents: 5000 }]);
    const runs = {
      withdraw: () => refundOwedEntries(left.admin, left.stripe, 'withdraw'),
      event_cancelled: () => refundOwedEntries(removed.admin, left.stripe, 'event_cancelled'),
    };
    await runs[first]();
    await runs[first === 'withdraw' ? 'event_cancelled' : 'withdraw']();
    assertEquals([left.stripeState.reversed, left.stripeState.refunded], [5000, 5000]);
  });
}
