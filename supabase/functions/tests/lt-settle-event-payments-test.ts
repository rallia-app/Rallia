import { assertEquals, assertNotEquals, assertStringIncludes } from 'jsr:@std/assert';

import {
  combineDisputes,
  disputeMoneyText,
  disputeNeedsAnswer,
  disputeState,
  groupPayouts,
  isDisputeToReport,
  outsideRefundText,
  payoutKey,
} from '../lt-settle-event-payments/settle-logic.ts';

const ours = (id: string, status: string, paymentId = 'pay1') => ({
  id,
  status,
  metadata: { rallia_flow: 'lt_release', paymentId },
});

Deno.test('a payout already at Stripe is found, whatever its progress', () => {
  for (const status of ['pending', 'in_transit', 'paid']) {
    assertEquals(groupPayouts([ours('po1', status)]).get('pay1'), { live: 'po1', returned: [] });
  }
});

Deno.test('a returned payout does not count as paid', () => {
  for (const status of ['failed', 'canceled']) {
    assertEquals(groupPayouts([ours('po1', status)]).get('pay1'), {
      live: null,
      returned: ['po1'],
    });
  }
});

Deno.test('returned then sent again: the live one wins in either order', () => {
  const a = ours('po1', 'failed');
  const b = ours('po2', 'paid');
  const expected = { live: 'po2', returned: ['po1'] };
  assertEquals(groupPayouts([a, b]).get('pay1'), expected);
  assertEquals(groupPayouts([b, a]).get('pay1'), expected);
});

Deno.test("payouts that aren't ours are ignored", () => {
  assertEquals(
    groupPayouts([
      { id: 'po1', status: 'paid', metadata: null },
      { id: 'po2', status: 'paid', metadata: { paymentId: 'pay1' } },
      { id: 'po3', status: 'paid', metadata: { rallia_flow: 'lt_release' } },
    ]).size,
    0
  );
});

Deno.test('payout key: same within a run hour, new after a return or an hour', () => {
  assertEquals(payoutKey('p', 0, '2026-12-24T10'), payoutKey('p', 0, '2026-12-24T10'));
  assertNotEquals(payoutKey('p', 0, '2026-12-24T10'), payoutKey('p', 1, '2026-12-24T10'));
  assertNotEquals(payoutKey('p', 0, '2026-12-24T10'), payoutKey('p', 0, '2026-12-24T11'));
});

Deno.test('disputes: open ones always, closed ones only when recent or just lost', () => {
  const now = 2_000_000_000;
  const old = now - 30 * 86_400;
  assertEquals(isDisputeToReport('needs_response', old, now, false), true);
  assertEquals(isDisputeToReport('under_review', old, now, false), true);
  assertEquals(isDisputeToReport('lost', old, now, false), false);
  assertEquals(isDisputeToReport('lost', old, now, true), true);
  assertEquals(isDisputeToReport('won', old, now, true), false);
  assertEquals(isDisputeToReport('lost', now - 86_400, now, false), true);
  assertEquals(disputeNeedsAnswer('needs_response'), true);
  assertEquals(disputeNeedsAnswer('under_review'), false);
});

Deno.test('a refund made in Stripe: the e-mail says what is left to do', () => {
  const base = { full: true, stillIn: false, alreadyPaidOut: false, notTakenBack: null };
  assertEquals(
    outsideRefundText(base),
    'The player is no longer in the event. The organizer will not be paid for this entry.'
  );
  const part = outsideRefundText({ ...base, full: false, stillIn: true });
  assertEquals(part.includes('The organizer will be paid what is left.'), true);
  const late = outsideRefundText({
    ...base,
    stillIn: true,
    alreadyPaidOut: true,
    notTakenBack: '15.00 CAD',
  });
  assertEquals(late.includes('play has started'), true);
  assertEquals(late.includes('had already been paid'), true);
  assertEquals(late.includes('15.00 CAD was not taken back'), true);
});

Deno.test('what each dispute status does to the money', () => {
  for (const s of [
    'needs_response',
    'under_review',
    'warning_needs_response',
    'warning_under_review',
  ])
    assertEquals(disputeState(s), 'open');
  for (const s of ['won', 'warning_closed', 'prevented']) assertEquals(disputeState(s), 'cleared');
  assertEquals(disputeState('lost'), 'lost');
  assertEquals(disputeState('a_status_added_later'), 'open');
});

Deno.test('several disputes on one entry: open first, then lost', () => {
  assertEquals(combineDisputes([]), null);
  assertEquals(combineDisputes(['won', 'warning_closed']), 'cleared');
  assertEquals(combineDisputes(['won', 'lost']), 'lost');
  assertEquals(combineDisputes(['lost', 'under_review']), 'open');
});

Deno.test('the e-mail says what really happens to the money', () => {
  const entry = { share_cents: 1500, stripe_payout_id: null, owed_back: false };
  const text = (state: 'open' | 'cleared' | 'lost', o = {}) =>
    disputeMoneyText(state, { ...entry, ...o }, '15.00 CAD');
  assertStringIncludes(text('open'), '15.00 CAD is held back');
  assertStringIncludes(text('cleared'), 'no longer held back');
  assertStringIncludes(text('lost'), 'not paid for this entry');
  for (const s of ['open', 'cleared', 'lost'] as const) {
    assertStringIncludes(text(s, { stripe_payout_id: 'po_1' }), 'already paid');
    assertStringIncludes(text(s, { share_cents: 0 }), 'Nothing is left to pay');
  }
  assertStringIncludes(text('open', { owed_back: true }), 'owed a refund');
  assertStringIncludes(text('lost', { owed_back: true }), 'do not refund it again');
});
