// Pure decision logic for lt-payment-webhook, extracted so it can be unit-tested
// without a database or a served function (see ../tests/lt-payment-webhook-test.ts).
// index.ts imports these, so the tested logic IS the shipped logic.
//
// Every subtle bug this webhook has had lived in these decisions: promoting a
// ledger row we'd already given up on, or returning early before the slot was
// finalized/released. Keeping them as data-in/data-out functions makes each
// case explicit and provable.

export type LedgerStatus =
  | 'pending'
  | 'succeeded'
  | 'refunded'
  | 'partially_refunded'
  | 'failed'
  | 'cancelled';

// What to do with a payment_intent.succeeded event, given the ledger row's
// current status.
//   orphan   — the row is terminal (failed/cancelled): the reaper released the
//              slot or a newer attempt superseded this one, so the player paid
//              for a slot that's gone. Record the refund that is owed, but
//              never promote it (that would make it a payout candidate against a
//              withdrawn registration).
//   ignore   — already refunded: do nothing, and never re-seat the payer.
//   promote  — pending: mark the ledger succeeded, then finalize the slot.
//   finalize — already succeeded (a re-delivery whose first attempt may have
//              died before finalizing): re-attempt the finalize only.
export type SucceededDecision = 'orphan' | 'ignore' | 'promote' | 'finalize';

export function classifySucceeded(status: LedgerStatus): SucceededDecision {
  switch (status) {
    case 'failed':
    case 'cancelled':
      return 'orphan';
    case 'refunded':
    case 'partially_refunded':
      return 'ignore';
    case 'pending':
      return 'promote';
    case 'succeeded':
      return 'finalize';
  }
}

// Whether the finalize (flip the reserved slot to registered/enrolled) should
// run for a given succeeded decision.
export function shouldFinalize(decision: SucceededDecision): boolean {
  return decision === 'promote' || decision === 'finalize';
}
