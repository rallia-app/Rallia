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

export interface OutsideRefund {
  full: boolean;
  stillIn: boolean;
  alreadyPaidOut: boolean;
  /** Part of the refund Rallia paid because the organizer's transfer was not reversed. */
  notTakenBack: string | null;
}

/** What a refund made in the Stripe dashboard did, and what is left to do by hand. */
export function outsideRefundText(r: OutsideRefund): string {
  const text = [
    r.full
      ? r.stillIn
        ? 'The whole entry was given back, but play has started, so the player stays in. Remove them in the app if needed.'
        : 'The player is no longer in the event.'
      : 'Part of the entry was given back, the player stays in. To give back the rest, use Stripe again.',
  ];
  if (r.alreadyPaidOut) text.push('The organizer had already been paid for this entry.');
  else if (!r.full) text.push('The organizer will be paid what is left.');
  else text.push('The organizer will not be paid for this entry.');
  if (r.notTakenBack) {
    text.push(
      `${r.notTakenBack} was not taken back from the organizer: reverse the transfer in Stripe, or Rallia pays it.`
    );
  }
  return text.join(' ');
}
