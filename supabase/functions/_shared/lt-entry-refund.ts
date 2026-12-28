/**
 * Executes an entry refund for the v0 destination-charge model as two explicit
 * Stripe calls: a transfer reversal for the organizer's share, then the player
 * refund with `reverse_transfer: false`. See lt-refund-logic.ts for why a
 * single reverse_transfer:true refund short-changes the platform (proportional
 * reversal) and for how the amounts are derived.
 *
 * Order matters: the reversal runs first. If the refund then fails, a retry
 * re-reads Stripe state, sees the reversal is done, skips it, and re-attempts
 * only the refund — every partial failure converges. The opposite order would
 * strand a "refunded but never clawed back" state that nothing retries.
 *
 * Idempotency: both calls carry keys derived from the ledger payment id. The
 * refund key is suffixed `-v2` because the pre-fix code used `${prefix}-${id}`
 * with different params (reverse_transfer:true), and reusing a live key (<24h)
 * with new params is an idempotency_error. Callers put the hour in the prefix,
 * because Stripe also repeats a refusal for 24h; what prevents a double refund
 * across hours is the live-state read above, on a row only one caller holds.
 */

import type Stripe from 'stripe';

import { planEntryRefund } from './lt-refund-logic.ts';

export interface EntryRefundParams {
  /** lt_registration_payment.id — namespaces idempotency keys and metadata. */
  paymentId: string;
  paymentIntentId: string;
  /** Charge id from the ledger; resolved from the PaymentIntent when null. */
  chargeId: string | null;
  /** Entry cents owed back to the player (refund policy already applied). */
  refundableEntryCents: number;
  /** Metadata label: 'withdraw' | 'event_cancelled' | … */
  reason: string;
  /** Per-flow idempotency namespace, e.g. 'lt-refund' / 'lt-cancel-refund'. */
  idempotencyPrefix: string;
}

export interface EntryRefundResult {
  /** Refunded to the player by this call (0 if an earlier attempt already had). */
  refundedCents: number;
  /** Clawed back from the organizer by this call. */
  reversedCents: number;
  /** Given back beyond the entry, when someone refunded in Stripe at the same instant. */
  overCents: number;
}

export async function executeEntryRefund(
  stripe: Stripe,
  params: EntryRefundParams
): Promise<EntryRefundResult> {
  const charge = await retrieveCharge(stripe, params.chargeId, params.paymentIntentId);
  if (!charge) {
    throw new Error(`[lt-entry-refund] no charge found for PI ${params.paymentIntentId}`);
  }

  const transferId = typeof charge.transfer === 'string' ? charge.transfer : charge.transfer?.id;

  let transferAmountCents = 0;
  let transferReversedCents = 0;
  if (transferId) {
    const transfer = await stripe.transfers.retrieve(transferId);
    transferAmountCents = transfer.amount;
    transferReversedCents = transfer.amount_reversed;
  } else {
    // Every v0 charge is a destination charge, so this should be unreachable.
    // Refund the player anyway (their money comes first) and shout: the whole
    // refund is being funded from Rallia's balance with nothing clawed back.
    console.error(
      '[lt-entry-refund] CRITICAL: charge %s has no destination transfer; ' +
        'refunding %d cents entirely from the platform balance. payment_id=%s',
      charge.id,
      params.refundableEntryCents,
      params.paymentId
    );
  }

  const plan = planEntryRefund({
    refundableEntryCents: params.refundableEntryCents,
    transferAmountCents,
    transferReversedCents,
    chargeRefundedCents: charge.amount_refunded,
  });

  // Stripe refuses to refund a disputed charge. Stop before the reversal, or the
  // organizer loses the entry while the player gets nothing.
  if (charge.disputed && plan.refundCents > 0) {
    const blocking = (await disputeStatuses(stripe, charge.id)).filter(
      s => s === 'lost' || s === 'needs_response' || s === 'under_review'
    );
    if (blocking.length > 0) {
      throw Object.assign(new Error(`card dispute ${blocking[0]}, the entry cannot be refunded`), {
        code: 'charge_disputed',
      });
    }
  }

  const metadata = {
    rallia_flow: 'lt_registration',
    paymentId: params.paymentId,
    reason: params.reason,
  };

  if (transferId && plan.reversalCents > 0) {
    await stripe.transfers.createReversal(
      transferId,
      { amount: plan.reversalCents, metadata },
      { idempotencyKey: `${params.idempotencyPrefix}-rev-${params.paymentId}` }
    );
  }

  // Read again at the last moment: someone may be refunding in the dashboard right now.
  let refundCents = 0;
  if (plan.refundCents > 0) {
    const latest = await stripe.charges.retrieve(charge.id);
    refundCents = Math.max(params.refundableEntryCents - latest.amount_refunded, 0);
  }

  let overCents = 0;
  if (refundCents > 0) {
    await stripe.refunds.create(
      {
        payment_intent: params.paymentIntentId,
        amount: refundCents,
        reverse_transfer: false,
        refund_application_fee: false,
        metadata,
      },
      { idempotencyKey: `${params.idempotencyPrefix}-v2-${params.paymentId}` }
    );
    // The money has moved: a failed read here must not look like a failed refund.
    const after = await stripe.charges.retrieve(charge.id).catch(() => null);
    overCents = Math.max((after?.amount_refunded ?? 0) - params.refundableEntryCents, 0);
  }

  return { refundedCents: refundCents, reversedCents: plan.reversalCents, overCents };
}

/** The charge behind a ledger row, found through the intent when not stored yet. */
export async function retrieveCharge(
  stripe: Stripe,
  chargeId: string | null,
  paymentIntentId: string | null
): Promise<Stripe.Charge | null> {
  if (chargeId) return await stripe.charges.retrieve(chargeId);
  if (!paymentIntentId) return null;
  const pi = await stripe.paymentIntents.retrieve(paymentIntentId, { expand: ['latest_charge'] });
  return typeof pi.latest_charge === 'object' ? pi.latest_charge : null;
}

/** Status of every dispute on a charge, straight from Stripe. */
export async function disputeStatuses(stripe: Stripe, chargeId: string): Promise<string[]> {
  const { data } = await stripe.disputes.list({ charge: chargeId, limit: 100 });
  return data.map(d => d.status);
}

/** Idempotency key part that changes every UTC hour. Only safe on a claimed row. */
export function hourKey(now = new Date()): string {
  return now.toISOString().slice(0, 13);
}
