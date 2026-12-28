import { assertEquals } from 'jsr:@std/assert';

import {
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
