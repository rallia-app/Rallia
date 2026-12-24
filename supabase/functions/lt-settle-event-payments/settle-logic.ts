// Pure decisions for lt-settle-event-payments, unit-tested in
// ../tests/lt-settle-event-payments-test.ts. index.ts imports these.

export interface PayoutLike {
  id: string;
  status: string;
  metadata: Record<string, string> | null;
}

export interface PaymentPayouts {
  /** A payout that went out (or is on its way) for this entry, if any. */
  live: string | null;
  /** Payouts the bank sent back. */
  returned: string[];
}

export function isReturned(status: string): boolean {
  return status === 'failed' || status === 'canceled';
}

/** Our payouts on one connected account, grouped by ledger payment id. */
export function groupPayouts(payouts: PayoutLike[]): Map<string, PaymentPayouts> {
  const map = new Map<string, PaymentPayouts>();
  for (const p of payouts) {
    const paymentId = p.metadata?.paymentId;
    if (p.metadata?.rallia_flow !== 'lt_release' || !paymentId) continue;
    const entry = map.get(paymentId) ?? { live: null, returned: [] };
    if (isReturned(p.status)) entry.returned.push(p.id);
    else entry.live = p.id;
    map.set(paymentId, entry);
  }
  return map;
}

/** A payout the bank returned needs a new key, or Stripe replays the old one. */
export function payoutKey(paymentId: string, returnedCount: number, hour: string): string {
  return `lt-release-${paymentId}-${returnedCount}-${hour}`;
}

const DISPUTE_OVER = ['won', 'lost', 'warning_closed', 'prevented'];

/** Open disputes, plus very recent ones that closed before we ever saw them. */
export function isDisputeToReport(status: string, createdSec: number, nowSec: number): boolean {
  return !DISPUTE_OVER.includes(status) || nowSec - createdSec < 7 * 86_400;
}

export function disputeNeedsAnswer(status: string): boolean {
  return status === 'needs_response' || status === 'warning_needs_response';
}
