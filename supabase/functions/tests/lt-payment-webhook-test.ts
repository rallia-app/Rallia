import { assertEquals } from 'jsr:@std/assert';

import {
  classifyCanceled,
  classifySucceeded,
  shouldFinalize,
  type LedgerStatus,
} from '../lt-payment-webhook/webhook-logic.ts';

const ALL_STATUSES: LedgerStatus[] = [
  'pending',
  'succeeded',
  'refunded',
  'partially_refunded',
  'failed',
  'cancelled',
];

// =============================================================================
// classifySucceeded — what a payment_intent.succeeded event does per status
// =============================================================================

Deno.test('succeeded on pending → promote (mark ledger + finalize slot)', () => {
  assertEquals(classifySucceeded('pending'), 'promote');
  assertEquals(shouldFinalize('promote'), true);
});

Deno.test('succeeded on succeeded → finalize only (redelivery re-attempts the flip)', () => {
  // The bug this guards: an early return here left the player payment_pending
  // forever when the first delivery died after marking the ledger succeeded.
  assertEquals(classifySucceeded('succeeded'), 'finalize');
  assertEquals(shouldFinalize('finalize'), true);
});

Deno.test('succeeded on failed/cancelled → orphan, never promoted', () => {
  // The reaper released the slot or a newer attempt superseded this one. Promoting
  // would pay the organizer for a withdrawn registration.
  for (const s of ['failed', 'cancelled'] as LedgerStatus[]) {
    assertEquals(classifySucceeded(s), 'orphan');
    assertEquals(shouldFinalize(classifySucceeded(s)), false);
  }
});

Deno.test('succeeded on refunded/partially_refunded → ignore, payer not re-seated', () => {
  for (const s of ['refunded', 'partially_refunded'] as LedgerStatus[]) {
    assertEquals(classifySucceeded(s), 'ignore');
    assertEquals(shouldFinalize(classifySucceeded(s)), false);
  }
});

Deno.test('only pending is ever promoted; only terminal/refunded skip finalize', () => {
  const promoted = ALL_STATUSES.filter(s => classifySucceeded(s) === 'promote');
  assertEquals(promoted, ['pending']);
  const finalizes = ALL_STATUSES.filter(s => shouldFinalize(classifySucceeded(s)));
  assertEquals(finalizes.sort(), ['pending', 'succeeded']);
});

// =============================================================================
// classifyCanceled — what a payment_intent.canceled event does per status
// =============================================================================

Deno.test('canceled on pending → write ledger + release slot', () => {
  assertEquals(classifyCanceled('pending', false), { writeLedger: true, releaseSlot: true });
});

Deno.test('canceled on cancelled → skip ledger, still release the slot', () => {
  // Re-delivery: the ledger is already there, but the slot release must still
  // run (the bug was returning early and leaking the slot).
  assertEquals(classifyCanceled('cancelled', false), { writeLedger: false, releaseSlot: true });
});

Deno.test('canceled on failed → rewrite + release', () => {
  assertEquals(classifyCanceled('failed', false), { writeLedger: true, releaseSlot: true });
});

Deno.test('canceled on succeeded/refunded → no-op (never downgrade a paid row)', () => {
  for (const s of ['succeeded', 'refunded', 'partially_refunded'] as LedgerStatus[]) {
    for (const sibling of [true, false]) {
      assertEquals(classifyCanceled(s, sibling), { writeLedger: false, releaseSlot: false });
    }
  }
});

Deno.test("a superseded attempt never releases the live attempt's slot", () => {
  // The Serie 2 incident: player retries checkout, the create function cancels
  // the old PaymentIntent, and its canceled event resolves to the OLD ledger row
  // just after the NEW attempt reserved the shared slot. Releasing here withdrew
  // the live reservation, and the new payment then had no place.
  for (const s of ALL_STATUSES) {
    assertEquals(classifyCanceled(s, true).releaseSlot, false, `status=${s}`);
  }
});

Deno.test('a superseded pending attempt still records its terminal status', () => {
  assertEquals(classifyCanceled('pending', true), { writeLedger: true, releaseSlot: false });
});
