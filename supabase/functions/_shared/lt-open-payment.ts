/**
 * An unfinished checkout ('pending' ledger row): ask Stripe what the intent is
 * really doing, then act on that. Used by the reaper once the hold ends, and by
 * lt-create-registration-payment before it starts a new checkout.
 */

import {
  classifyIntent,
  isNotCancellableError,
  type PiStatus,
  type ReapAction,
} from './lt-open-payment-logic.ts';

import type { SupabaseClient } from '@supabase/supabase-js';
import type Stripe from 'stripe';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

export interface OpenPayment {
  id: string;
  stripe_payment_intent_id: string | null;
}

/**
 * Decide what to do with one row, cancelling the intent at Stripe when that is
 * the verdict. Returns the action that is now safe to take.
 */
export async function resolveOpenPayment(stripe: Stripe, row: OpenPayment): Promise<ReapAction> {
  if (!row.stripe_payment_intent_id) return 'cancel_and_release';

  const pi = await stripe.paymentIntents.retrieve(row.stripe_payment_intent_id);
  const action = classifyIntent(pi.status as PiStatus);
  if (action !== 'cancel_and_release') return action;

  // Already dead at Stripe: nothing to cancel, just free the slot.
  if (pi.status === 'canceled') return 'cancel_and_release';

  try {
    await stripe.paymentIntents.cancel(row.stripe_payment_intent_id);
    return 'cancel_and_release';
  } catch (e) {
    if (!isNotCancellableError(e)) throw e;
    // The intent moved between our retrieve and our cancel — this is exactly the
    // race that used to charge people for released slots. Re-read and obey the
    // new status instead of releasing the slot anyway.
    const fresh = await stripe.paymentIntents.retrieve(row.stripe_payment_intent_id);
    const recheck = classifyIntent(fresh.status as PiStatus);
    if (recheck === 'cancel_and_release' && fresh.status !== 'canceled') {
      // Still nominally cancellable but Stripe won't cancel it. Don't guess.
      console.error(
        '[lt-open-payment] intent %s refused cancel in state %s; leaving reservation intact',
        row.stripe_payment_intent_id,
        fresh.status
      );
      return 'wait';
    }
    return recheck;
  }
}

/** Free the place of a dead checkout, or give an invited player the invitation back. */
export async function releaseUnpaidSlot(admin: Admin, paymentId: string): Promise<void> {
  const { error } = await admin.rpc('lt_release_unpaid_slot', { p_payment_id: paymentId });
  if (error) throw error;
}

/**
 * The player paid and the webhook has not arrived: same finalize RPC as the
 * webhook, so a payment with no place left is marked for refund here too.
 * True when the player is in.
 */
export async function finalizePaidIntent(
  admin: Admin,
  stripe: Stripe,
  row: OpenPayment
): Promise<boolean> {
  const pi = await stripe.paymentIntents.retrieve(row.stripe_payment_intent_id!, {
    expand: ['latest_charge'],
  });
  const charge = typeof pi.latest_charge === 'object' ? pi.latest_charge : null;
  const chargeId = typeof pi.latest_charge === 'string' ? pi.latest_charge : (charge?.id ?? null);

  const { error } = await admin
    .from('lt_registration_payment')
    .update({
      stripe_charge_id: chargeId,
      stripe_receipt_url: charge?.receipt_url ?? null,
      updated_at: new Date().toISOString(),
    })
    .eq('id', row.id)
    .eq('status', 'pending');
  if (error) throw error;

  return await finalizePayment(admin, row.id);
}

export async function finalizePayment(admin: Admin, paymentId: string): Promise<boolean> {
  const { data, error } = await admin.rpc('lt_finalize_paid_registration', {
    p_payment_id: paymentId,
  });
  if (error) throw error;
  const f = (Array.isArray(data) ? data[0] : data) as
    | { seated: boolean; already_seated: boolean }
    | undefined;
  return Boolean(f?.seated || f?.already_seated);
}
