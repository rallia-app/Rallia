/**
 * Gives a player everything back when they were charged but had no place left
 * (lt_registration_payment.refund_due_at). Unlike a withdrawal, the service fee
 * goes back too: they got nothing for it.
 *
 * One refund with reverse_transfer + refund_application_fee undoes the whole
 * destination charge, so the organizer ends at zero and not below.
 *
 * Never twice: the row is claimed first, what is left to refund is read from
 * Stripe, and a hand-made refund in the dashboard simply closes the row.
 */

import { hourKey, retrieveCharge } from './lt-entry-refund.ts';
import { errorText, formatCents, raisePaymentAlert } from './lt-payment-alerts.ts';

import type { SupabaseClient } from '@supabase/supabase-js';
import type Stripe from 'stripe';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

interface LateRow {
  id: string;
  stripe_payment_intent_id: string | null;
  stripe_charge_id: string | null;
  amount_charged_cents: number;
  currency: string;
}

const BATCH_LIMIT = 50;

export async function processLateRefunds(
  admin: Admin,
  stripe: Stripe
): Promise<{ refunded: number; failed: number }> {
  const { data, error } = await admin
    .from('lt_registration_payment')
    .select('id, stripe_payment_intent_id, stripe_charge_id, amount_charged_cents, currency')
    .not('refund_due_at', 'is', null)
    .in('status', ['failed', 'cancelled'])
    .order('refund_due_at')
    .limit(BATCH_LIMIT);
  if (error) throw error;

  let refunded = 0;
  let failed = 0;
  for (const row of (data ?? []) as LateRow[]) {
    const { data: claimed, error: claimError } = await admin.rpc('lt_claim_payment', {
      p_payment_id: row.id,
      p_action: 'late_refund',
    });
    if (claimError) console.error('[lt-late-refund] claim failed', row.id, claimError);
    if (!claimed) continue;

    try {
      const chargeId = await refundWholeCharge(stripe, row);
      const now = new Date().toISOString();
      const { error: ledgerError } = await admin
        .from('lt_registration_payment')
        .update({
          status: 'refunded',
          stripe_charge_id: chargeId,
          refund_amount_cents: row.amount_charged_cents,
          refunded_at: now,
          updated_at: now,
        })
        .eq('id', row.id);
      if (ledgerError) throw ledgerError;
      refunded++;
    } catch (e) {
      failed++;
      await raisePaymentAlert(admin, {
        key: `late_refund:${row.id}`,
        kind: 'late_refund',
        title: 'Player charged without a place, refund failed',
        detail:
          `${formatCents(row.amount_charged_cents, row.currency)} owed back. ${errorText(e)}. ` +
          `Payment ${row.id}, Stripe ${row.stripe_payment_intent_id}. It is retried automatically.`,
      });
    }
  }
  return { refunded, failed };
}

async function refundWholeCharge(stripe: Stripe, row: LateRow): Promise<string> {
  const charge = await retrieveCharge(stripe, row.stripe_charge_id, row.stripe_payment_intent_id);
  if (!charge) throw new Error('no charge found at Stripe');

  if (charge.amount_refunded < charge.amount) {
    const refund = await stripe.refunds.create(
      {
        charge: charge.id,
        reverse_transfer: true,
        refund_application_fee: true,
        metadata: { rallia_flow: 'lt_registration', paymentId: row.id, reason: 'no_place_left' },
      },
      // Stripe repeats a refused answer for 24h on the same key, so it changes hourly.
      { idempotencyKey: `lt-late-refund-${row.id}-${hourKey()}` }
    );
    if (refund.status === 'failed' || refund.status === 'canceled') {
      throw new Error(`Stripe refund ${refund.id} is ${refund.status}`);
    }
  }
  return charge.id;
}
