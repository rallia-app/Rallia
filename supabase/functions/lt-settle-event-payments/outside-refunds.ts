/**
 * Refunds someone made by hand in the Stripe dashboard: record them on the entry,
 * so the player and the organizer's share follow, and tell the team what was done.
 */

import { retrieveCharge } from '../_shared/lt-entry-refund.ts';
import { formatCents, raisePaymentAlert } from '../_shared/lt-payment-alerts.ts';

import { outsideRefundText } from './settle-logic.ts';

import type { SupabaseClient } from '@supabase/supabase-js';
import type Stripe from 'stripe';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

interface LedgerRow {
  id: string;
  refund_amount_cents: number;
  stripe_charge_id: string | null;
  stripe_payment_intent_id: string;
}

interface Recorded {
  status: 'refunded' | 'partially_refunded';
  event_name: string;
  still_in: boolean;
  already_paid_out: boolean;
  organizer_amount_cents: number;
}

const idOf = (v: string | { id: string } | null | undefined): string | null =>
  typeof v === 'string' ? v : (v?.id ?? null);

export async function recordOutsideRefunds(admin: Admin, stripe: Stripe): Promise<void> {
  const since = Math.floor(Date.now() / 1000) - 35 * 86_400;
  const refunds = await stripe.refunds
    .list({ limit: 100, created: { gte: since } })
    .autoPagingToArray({ limit: 2000 });
  // Ours carry this mark; bookings made by the app never match a ledger row below.
  const intents = [
    ...new Set(
      refunds
        .filter(r => r.metadata?.rallia_flow !== 'lt_registration' && idOf(r.payment_intent))
        .filter(r => r.status !== 'failed' && r.status !== 'canceled')
        .map(r => idOf(r.payment_intent)!)
    ),
  ];

  for (let i = 0; i < intents.length; i += 100) {
    const { data, error } = await admin
      .from('lt_registration_payment')
      .select('id, refund_amount_cents, stripe_charge_id, stripe_payment_intent_id')
      .in('stripe_payment_intent_id', intents.slice(i, i + 100))
      .in('status', ['succeeded', 'partially_refunded']);
    if (error) throw error;
    for (const row of (data ?? []) as LedgerRow[]) await recordOne(admin, stripe, row);
  }
}

async function recordOne(admin: Admin, stripe: Stripe, row: LedgerRow): Promise<void> {
  const charge = await retrieveCharge(stripe, row.stripe_charge_id, row.stripe_payment_intent_id);
  if (!charge || charge.amount_refunded <= row.refund_amount_cents) return;

  const { data, error } = await admin.rpc('lt_record_outside_refund', {
    p_payment_id: row.id,
    p_refunded_cents: charge.amount_refunded,
  });
  if (error) throw error;
  const done = (data as Recorded[] | null)?.[0];
  if (!done) return;

  const transferId = idOf(charge.transfer);
  const transfer = transferId ? await stripe.transfers.retrieve(transferId) : null;
  const owed = Math.min(charge.amount_refunded, done.organizer_amount_cents);
  const notTakenBack = Math.max(owed - (transfer?.amount_reversed ?? owed), 0);

  await raisePaymentAlert(admin, {
    key: `outside_refund:${row.id}:${charge.amount_refunded}`,
    kind: 'outside_refund',
    title: `Refund made in Stripe, now recorded: ${done.event_name}`,
    detail:
      `${formatCents(charge.amount_refunded, charge.currency)} refunded in all. ` +
      outsideRefundText({
        full: done.status === 'refunded',
        stillIn: done.still_in,
        alreadyPaidOut: done.already_paid_out,
        notTakenBack: notTakenBack > 0 ? formatCents(notTakenBack, charge.currency) : null,
      }) +
      ` Payment ${row.id}, Stripe ${charge.id}.`,
    remind: false,
  });
}
