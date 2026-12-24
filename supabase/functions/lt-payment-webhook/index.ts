/**
 * lt-payment-webhook
 *
 * Receives Stripe webhook events for paid tournament / league-season
 * registrations (metadata.rallia_flow === 'lt_registration'). Finalizes the
 * registration ledger written by tournament_begin_paid_registration or
 * season_begin_paid_enrollment.
 *
 * Both legs share this endpoint and the same rallia_flow marker: the leg is
 * resolved from the ledger row, whose target CHECK guarantees exactly one of
 * tournament_registration_id / season_user_id is set.
 *
 *   payment_intent.succeeded
 *     - Mark lt_registration_payment.status = 'succeeded', store charge id.
 *     - Flip the reserved slot 'payment_pending' → 'registered' (tournament) or
 *       → 'enrolled' (season, which also seeds the payer's season_rankings row).
 *       (For hold_until_event_end the funds stay in Rallia's balance until the
 *       event ends; the payout is released by Phase 3's event-end job.)
 *
 *     - No place left for this payment: record refund_due_at. The reaper job
 *       (every 5 minutes) then gives the whole charge back.
 *
 *   payment_intent.payment_failed
 *     - Nothing. One declined card does not end the checkout: the intent stays
 *       payable, and the player usually tries another card in the same sheet.
 *       Releasing the slot here is how players paid for a place already gone.
 *       The reaper cancels the intent at Stripe, then frees the slot.
 *
 *   payment_intent.canceled
 *     - Mark the ledger 'cancelled' and release the reserved slot (→ 'withdrawn').
 *       The intent can no longer be paid, so this is safe.
 *
 * Idempotent by status filter rather than by early return: a re-delivery still
 * re-attempts the registration flip, because an earlier delivery can die
 * between marking the ledger succeeded and finalizing the slot. A ledger row
 * that is already failed/cancelled is never promoted — see handleSucceeded.
 *
 * Configure in Stripe Dashboard:
 *   Endpoint: https://<project>.supabase.co/functions/v1/lt-payment-webhook
 *   Events: payment_intent.succeeded, payment_intent.payment_failed,
 *           payment_intent.canceled
 *
 * Env: STRIPE_SECRET_KEY, STRIPE_LT_WEBHOOK_SECRET, SUPABASE_URL,
 *      SUPABASE_SERVICE_ROLE_KEY
 */

import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import Stripe from 'stripe';

import {
  classifyCanceled,
  classifySucceeded,
  shouldFinalize,
  type LedgerStatus,
} from './webhook-logic.ts';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

Deno.serve(async req => {
  const stripeSecretKey = Deno.env.get('STRIPE_SECRET_KEY')!;
  const webhookSecret = Deno.env.get('STRIPE_LT_WEBHOOK_SECRET')!;
  const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;

  const stripe = new Stripe(stripeSecretKey, { apiVersion: '2023-10-16' });

  const body = await req.text();
  const sig = req.headers.get('stripe-signature') ?? '';

  let event: Stripe.Event;
  try {
    // Deno edge runtime uses async Web Crypto — must use constructEventAsync.
    event = await stripe.webhooks.constructEventAsync(body, sig, webhookSecret);
  } catch (e) {
    console.error('[lt-payment-webhook] invalid signature:', e);
    return new Response('Webhook signature verification failed', { status: 400 });
  }

  const admin = createClient(supabaseUrl, serviceRoleKey);

  try {
    switch (event.type) {
      case 'payment_intent.succeeded':
        await handleSucceeded(admin, stripe, event.data.object);
        break;
      case 'payment_intent.payment_failed':
        console.log('[lt-payment-webhook] card declined, slot kept', event.data.object.id);
        break;
      case 'payment_intent.canceled':
        await handleCanceled(admin, event.data.object);
        break;
      default:
        console.log('[lt-payment-webhook] unhandled event type:', event.type);
    }
  } catch (e) {
    console.error('[lt-payment-webhook] handler failed:', e);
    return new Response('handler failed', { status: 500 });
  }

  return new Response(JSON.stringify({ received: true }), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
});

function isOurFlow(pi: Stripe.PaymentIntent): boolean {
  return pi.metadata?.rallia_flow === 'lt_registration';
}

async function handleSucceeded(
  admin: Admin,
  stripe: Stripe,
  pi: Stripe.PaymentIntent
): Promise<void> {
  if (!isOurFlow(pi)) return;

  const { data: row, error: readError } = await admin
    .from('lt_registration_payment')
    .select('id, status, tournament_registration_id, season_user_id')
    .eq('stripe_payment_intent_id', pi.id)
    .maybeSingle();
  if (readError) throw readError; // 500 → Stripe redelivers
  if (!row) {
    console.error('[lt-payment-webhook] no ledger row for PI', pi.id);
    return;
  }

  const chargeId =
    typeof pi.latest_charge === 'string' ? pi.latest_charge : (pi.latest_charge?.id ?? null);

  // Best-effort: the receipt link is a nicety, so a failed fetch must never
  // block promoting the ledger or finalizing the slot.
  let receiptUrl: string | null =
    typeof pi.latest_charge === 'object' ? (pi.latest_charge?.receipt_url ?? null) : null;
  if (!receiptUrl && chargeId) {
    try {
      const charge = await stripe.charges.retrieve(chargeId);
      receiptUrl = charge.receipt_url ?? null;
    } catch (e) {
      console.warn('[lt-payment-webhook] receipt_url fetch failed for', chargeId, e);
    }
  }

  const decision = classifySucceeded(row.status as LedgerStatus);

  // orphan: the row is terminal (failed/cancelled) — the reaper released the
  // slot or a newer attempt superseded this one, so the player paid for a slot
  // that's gone. Never promote it (that would make it a payout candidate against
  // a withdrawn registration): record that the whole charge is owed back.
  // Rows that already carry a charge are skipped: a re-delivery, or an orphan
  // from before automatic refunds that someone may have settled by hand.
  if (decision === 'orphan') {
    const now = new Date().toISOString();
    const { error } = await admin
      .from('lt_registration_payment')
      .update({
        stripe_charge_id: chargeId,
        stripe_receipt_url: receiptUrl,
        refund_due_at: now,
        updated_at: now,
      })
      .eq('id', row.id)
      .is('stripe_charge_id', null);
    if (error) throw error;
    console.warn('[lt-payment-webhook] late payment on a %s row %s', row.status, row.id);
    return;
  }

  // ignore: already refunded — do nothing, and never re-seat the payer.
  if (decision === 'ignore') {
    console.warn('[lt-payment-webhook] succeeded event on a %s row, ignoring', row.status);
    return;
  }

  // Stripe traceability columns are the webhook's own concern; the shared
  // finalize RPC owns the status flips.
  if (decision === 'promote') {
    const { error } = await admin
      .from('lt_registration_payment')
      .update({
        stripe_charge_id: chargeId,
        stripe_receipt_url: receiptUrl,
        updated_at: new Date().toISOString(),
      })
      .eq('id', row.id);
    if (error) throw error;
  } else if (receiptUrl) {
    // finalize (re-delivery): backfill the receipt if the first delivery's
    // fetch failed. Compare-and-set so it never clobbers a stored one.
    await admin
      .from('lt_registration_payment')
      .update({ stripe_receipt_url: receiptUrl })
      .eq('id', row.id)
      .is('stripe_receipt_url', null);
  }

  // Both 'promote' and 'finalize' run the shared finalize, including on a
  // re-delivery: an earlier delivery may have marked the ledger succeeded and
  // died before flipping the slot, and returning early on 'succeeded' would
  // leave the player payment_pending forever, charged and unregistered. The
  // RPC promotes the ledger FIRST (the paid-gate and credit triggers key off
  // it), then flips the slot with a status filter, atomically — shared with
  // the fully-covered branch of lt-create-registration-payment.
  if (!shouldFinalize(decision)) return;
  const { data: fin, error: finErr } = await admin.rpc('lt_finalize_paid_registration', {
    p_payment_id: row.id,
  });
  if (finErr) throw finErr;
  const f = (Array.isArray(fin) ? fin[0] : fin) as
    | { seated: boolean; already_seated: boolean }
    | undefined;

  // Not seated: the RPC recorded refund_due_at (unless this is a re-delivery for
  // a player who has withdrawn since), and the reaper job refunds it.
  if (f && !f.seated && !f.already_seated) {
    console.warn('[lt-payment-webhook] paid but not seated, payment_id=%s pi=%s', row.id, pi.id);
  }
}

/**
 * True when another ledger row for the SAME slot is still live (pending, or
 * already succeeded). Used to keep a terminal event for a superseded attempt
 * from releasing a reservation the player's current attempt depends on.
 */
async function hasLivePaymentForSlot(
  admin: Admin,
  row: { id: string; tournament_registration_id: string | null; season_user_id: string | null }
): Promise<boolean> {
  const column = row.tournament_registration_id ? 'tournament_registration_id' : 'season_user_id';
  const value = row.tournament_registration_id ?? row.season_user_id;
  if (!value) return false;

  const { data, error } = await admin
    .from('lt_registration_payment')
    .select('id')
    .eq(column, value)
    .neq('id', row.id)
    .in('status', ['pending', 'succeeded'])
    .limit(1);
  // Fail safe: if we can't tell, assume a live sibling and leave the slot
  // alone. A leaked reservation is recoverable; a charged-but-unseated player
  // is not, without a refund.
  if (error) {
    console.error('[lt-payment-webhook] live-sibling check failed, not releasing slot', error);
    return true;
  }
  return (data?.length ?? 0) > 0;
}

async function handleCanceled(admin: Admin, pi: Stripe.PaymentIntent): Promise<void> {
  if (!isOurFlow(pi)) return;

  const { data: row } = await admin
    .from('lt_registration_payment')
    .select('id, status, tournament_registration_id, season_user_id')
    .eq('stripe_payment_intent_id', pi.id)
    .maybeSingle();
  if (!row) return;

  // Does a newer, live attempt hold this same slot? Retries reuse the
  // registration/member row, so a terminal event for a superseded attempt must
  // not evict the attempt that is currently paying for it.
  const hasLiveSibling = await hasLivePaymentForSlot(admin, row);

  // Don't override a row that already succeeded/refunded (a late failure on a
  // retried PI), but never return early otherwise: the slot release below still
  // has to run. Skipping it is the same bug the succeeded path had — a delivery
  // that died between the ledger write and the release left the slot reserved
  // forever, and the reaper can't recover a terminal row (it only scans pending).
  const decision = classifyCanceled(row.status as LedgerStatus, hasLiveSibling);
  if (!decision.writeLedger && !decision.releaseSlot) return;

  if (decision.writeLedger) {
    // The status filter is a compare-and-set against what we just read.
    const { error } = await admin
      .from('lt_registration_payment')
      .update({ status: 'cancelled', updated_at: new Date().toISOString() })
      .eq('id', row.id)
      .eq('status', row.status);
    if (error) throw error;
  }

  if (hasLiveSibling && !decision.releaseSlot) {
    console.log(
      '[lt-payment-webhook] terminal event on superseded payment %s; slot left to the live attempt',
      row.id
    );
  }

  // Free the reserved slot. Errors throw so the request 500s and Stripe retries;
  // swallowing them returned 200 and the retry never came.
  if (decision.releaseSlot) {
    if (row.tournament_registration_id) {
      const { error } = await admin
        .from('tournament_registrations')
        .update({ status: 'withdrawn', withdrawn_at: new Date().toISOString() })
        .eq('id', row.tournament_registration_id)
        .eq('status', 'payment_pending');
      if (error) throw error;
    } else if (row.season_user_id) {
      const { error } = await admin
        .from('season_members')
        .update({ status: 'withdrawn', withdrawn_at: new Date().toISOString() })
        .eq('id', row.season_user_id)
        .eq('status', 'payment_pending');
      if (error) throw error;
    }
  }
}
