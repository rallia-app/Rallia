import type { SupabaseClient } from '@supabase/supabase-js';
import type Stripe from 'stripe';

import { executeEntryRefund, hourKey } from '../_shared/lt-entry-refund.ts';
import {
  alertOverRefund,
  errorText,
  formatCents,
  raisePaymentAlert,
} from '../_shared/lt-payment-alerts.ts';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

interface OwedRow {
  payment_id: string;
  stripe_payment_intent_id: string | null;
  stripe_charge_id: string | null;
  entry_cents: number;
  currency: string;
  /** Only on refunds after leaving: false when the event's policy keeps a part. */
  full_refund?: boolean;
}

const KINDS = {
  event_cancelled: {
    list: 'lt_cancel_refund_candidates',
    prefix: 'lt-cancel-refund',
    alert: 'cancel_refund',
    title: 'Refund failed after a cancellation or removal',
  },
  withdraw: {
    list: 'lt_withdraw_refund_candidates',
    prefix: 'lt-withdraw-refund',
    alert: 'withdraw_refund',
    title: 'Refund failed after a player left',
  },
} as const;

export async function claim(admin: Admin, paymentId: string, action: string): Promise<boolean> {
  const { data, error } = await admin.rpc('lt_claim_payment', {
    p_payment_id: paymentId,
    p_action: action,
  });
  if (error) throw error;
  return data === true;
}

export async function rpcRows<T>(admin: Admin, fn: string): Promise<T[]> {
  const { data, error } = await admin.rpc(fn);
  if (error) throw error;
  return (data ?? []) as T[];
}

/** Sends every entry refund still owed. One that fails is reported and retried every hour. */
export async function refundOwedEntries(
  admin: Admin,
  stripe: Stripe,
  reason: keyof typeof KINDS
): Promise<number> {
  const kind = KINDS[reason];
  const candidates = await rpcRows<OwedRow>(admin, kind.list);
  let refunded = 0;

  for (const row of candidates) {
    try {
      if (!(await claim(admin, row.payment_id, 'cancel_refund'))) continue;

      // Nothing was paid by card for the entry (credit covered it): closing the
      // row is what gives the credit back.
      if (row.entry_cents > 0) {
        if (!row.stripe_payment_intent_id) throw new Error('no Stripe payment on this entry');
        // The entry sits in the organizer's connected balance; the executor claws
        // it back with an explicit transfer reversal, then refunds the player.
        // Rallia's service fee is kept either way.
        const { overCents } = await executeEntryRefund(stripe, {
          paymentId: row.payment_id,
          paymentIntentId: row.stripe_payment_intent_id,
          chargeId: row.stripe_charge_id,
          refundableEntryCents: row.entry_cents,
          reason,
          idempotencyPrefix: `${kind.prefix}-${hourKey()}`,
        });
        if (overCents > 0) await alertOverRefund(admin, row.payment_id, overCents, row.currency);
      }

      const now = new Date().toISOString();
      const { error } = await admin
        .from('lt_registration_payment')
        .update({
          status: row.full_refund === false ? 'partially_refunded' : 'refunded',
          refund_amount_cents: row.entry_cents,
          refunded_at: now,
          updated_at: now,
        })
        .eq('id', row.payment_id)
        .in('status', ['succeeded', 'partially_refunded']);
      if (error) throw error;
      refunded += 1;
    } catch (e) {
      await raisePaymentAlert(admin, {
        key: `${kind.alert}:${row.payment_id}`,
        kind: kind.alert,
        title: kind.title,
        detail:
          `${formatCents(row.entry_cents, row.currency)} owed to the player. ${errorText(e)}. ` +
          `It is retried every hour. Payment ${row.payment_id}, Stripe ${row.stripe_payment_intent_id}.`,
      });
    }
  }
  return refunded;
}
