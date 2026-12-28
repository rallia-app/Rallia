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

const DISPUTE_CLEARED = ['won', 'warning_closed', 'prevented'];

/** What a dispute does to the entry's money. A status we do not know holds it. */
export type DisputeState = 'open' | 'cleared' | 'lost';

export function disputeState(status: string): DisputeState {
  if (status === 'lost') return 'lost';
  return DISPUTE_CLEARED.includes(status) ? 'cleared' : 'open';
}

/** Several disputes on one entry: one open holds the money, one lost keeps it. */
export function combineDisputes(statuses: string[]): DisputeState | null {
  const states = statuses.map(disputeState);
  if (states.includes('open')) return 'open';
  if (states.includes('lost')) return 'lost';
  return states.length > 0 ? 'cleared' : null;
}

/** Open disputes, plus those that closed since the last run or very recently. */
export function isDisputeToReport(
  status: string,
  createdSec: number,
  nowSec: number,
  changed: boolean
): boolean {
  const state = disputeState(status);
  return state === 'open' || (changed && state === 'lost') || nowSec - createdSec < 7 * 86_400;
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

export interface DisputedEntry {
  /** What the organizer is still owed for this entry, whatever the dispute says. */
  share_cents: number;
  stripe_payout_id: string | null;
  /** The event was cancelled or the player removed: the entry goes back to the player. */
  owed_back: boolean;
}

const REVERSE_BY_HAND =
  "The entry's money is still in the organizer's Stripe balance: reverse the transfer in Stripe to get it back.";

/** What really happens to the entry's money, for the team e-mail. */
export function disputeMoneyText(state: DisputeState, entry: DisputedEntry, share: string): string {
  if (entry.stripe_payout_id) {
    return 'The organizer was already paid for this entry. Nothing is taken back from them.';
  }
  if (entry.share_cents === 0) return 'Nothing is left to pay to the organizer for this entry.';
  if (entry.owed_back) {
    if (state === 'open') {
      return 'The player is owed a refund, which Stripe can refuse until the dispute closes. We try again every hour.';
    }
    return state === 'lost'
      ? `The bank already gave the player their money back, so we do not refund it again. ${REVERSE_BY_HAND}`
      : "The player's refund can now go out.";
  }
  if (state === 'lost') return `The organizer is not paid for this entry. ${REVERSE_BY_HAND}`;
  return state === 'open'
    ? `${share} is held back from the organizer until the dispute closes. The rest of the event is paid as usual.`
    : `${share} is no longer held back: it is paid with the event.`;
}
