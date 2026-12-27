import { assertEquals } from 'jsr:@std/assert';
import { isPaymentOfBooking as sharedRule } from '../../../packages/shared-services/src/bookings/paymentMatch.ts';
import { isPaymentOfBooking } from '../booking-cancel/payment-match.ts';
import { refundBookingPayment } from '../booking-cancel/refund.ts';

const booking = {
  id: 'b1',
  organization_id: 'aaaaaaaa-0000-4000-8000-000000000001',
  court_id: 'aaaaaaaa-0000-4000-8000-000000000002',
  player_id: 'aaaaaaaa-0000-4000-8000-000000000003',
  booking_date: '2027-01-10',
  start_time: '10:00:00',
  end_time: '11:00:00',
  stripe_payment_intent_id: 'pi_1',
};
const own = {
  organization_id: booking.organization_id,
  court_id: booking.court_id,
  player_id: booking.player_id,
  booking_date: '2027-01-10',
  start_time: '10:00',
  end_time: '11:00',
};
const entry = { rallia_flow: 'lt_registration', paymentId: 'p1', payerUserId: booking.player_id };

// deno-lint-ignore no-explicit-any
function standIn(intent: Record<string, unknown>): { stripe: any; calls: any[] } {
  // deno-lint-ignore no-explicit-any
  const calls: any[] = [];
  return {
    calls,
    stripe: {
      paymentIntents: {
        retrieve: () => Promise.resolve({ id: 'pi_1', currency: 'cad', ...intent }),
        cancel: (id: string) => Promise.resolve(calls.push(['cancel', id])),
      },
      refunds: {
        create: (params: { amount: number }, options: unknown) => {
          calls.push(['refund', params, options]);
          return Promise.resolve({ amount: params.amount });
        },
      },
    },
  };
}
const full = (cents: number) => ({ refundAmountCents: cents, refundPercent: 100 });

Deno.test('a payment belongs to a booking only when every detail agrees', () => {
  const cases: [Record<string, string> | null, typeof booking, boolean][] = [
    [own, booking, true],
    [{ ...own, court_id: own.court_id.toUpperCase() }, booking, true],
    [{ ...own, player_id: 'guest' }, { ...booking, player_id: null as unknown as string }, true],
    [entry, booking, false],
    [null, booking, false],
    [{}, booking, false],
    [{}, { ...booking, organization_id: null, court_id: null } as unknown as typeof booking, false],
    [{ type: 'donation' }, booking, false],
    [{ ...own, organization_id: 'other' }, booking, false],
    [{ ...own, court_id: 'other' }, booking, false],
    [{ ...own, player_id: 'other' }, booking, false],
    [{ ...own, booking_date: '2027-01-11' }, booking, false],
    [{ ...own, start_time: '09:00' }, booking, false],
    [{ ...own, end_time: '12:00' }, booking, false],
  ];
  for (const [metadata, row, expected] of cases) {
    assertEquals(isPaymentOfBooking(metadata, row), expected);
    assertEquals(sharedRule(metadata, row), expected);
  }
});

Deno.test('the payment of a tournament entry is neither refunded nor cancelled', async () => {
  for (const status of ['succeeded', 'requires_payment_method']) {
    const { stripe, calls } = standIn({ status, amount_received: 5287, metadata: entry });
    const result = await refundBookingPayment(stripe, booking, full, {});
    assertEquals(result?.refundStatus, 'failed');
    assertEquals(result?.refundAmountCents, 0);
    assertEquals(calls, []);
  }
});

Deno.test('a real booking gets back what was paid, once', async () => {
  const { stripe, calls } = standIn({ status: 'succeeded', amount_received: 4000, metadata: own });
  const result = await refundBookingPayment(stripe, booking, full, {});
  assertEquals(result?.refundStatus, 'refunded');
  assertEquals(calls.length, 1);
  assertEquals(calls[0][1].payment_intent, 'pi_1');
  assertEquals(calls[0][1].amount, 4000);
  assertEquals(calls[0][1].reverse_transfer, true);
  assertEquals(calls[0][2], { idempotencyKey: 'booking-refund-b1' });
});

Deno.test('the club policy applies to the amount paid', async () => {
  const half = (cents: number) => ({ refundAmountCents: cents / 2, refundPercent: 50 });
  const none = () => ({ refundAmountCents: 0, refundPercent: 0 });
  const first = standIn({ status: 'succeeded', amount_received: 4000, metadata: own });
  assertEquals(
    (await refundBookingPayment(first.stripe, booking, half, {}))?.refundStatus,
    'partial'
  );
  const second = standIn({ status: 'succeeded', amount_received: 4000, metadata: own });
  assertEquals(
    (await refundBookingPayment(second.stripe, booking, none, {}))?.refundStatus,
    'none'
  );
  assertEquals(second.calls, []);
});

Deno.test('an unpaid booking cancels its own payment', async () => {
  const { stripe, calls } = standIn({ status: 'requires_payment_method', metadata: own });
  assertEquals((await refundBookingPayment(stripe, booking, full, {}))?.refundStatus, 'none');
  assertEquals(calls, [['cancel', 'pi_1']]);
});
