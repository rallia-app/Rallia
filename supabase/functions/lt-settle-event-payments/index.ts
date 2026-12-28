/**
 * lt-settle-event-payments  (cron, hourly)
 *
 * v0 model: the entry always settles into the organizer's connected Stripe
 * balance at charge time (destination charge). This cron drives the two
 * terminal transitions:
 *
 *   FINISHED, then 24h (rule: private.event_payout_due_at)  → PAYOUT the
 *     organizer's share from their connected balance to their bank: the whole
 *     share, or what is left of it after a partial refund. Rallia only decides the timing — it never held
 *     the money. An entry with an open card dispute waits until it closes; a lost
 *     one is never paid.
 *
 *   CANCELLED (or a player removed by the organizer) → full ENTRY refund to
 *     every affected paid player (service fee retained). An explicit transfer
 *     reversal claws the entry back from the organizer's balance, then the
 *     player is refunded with reverse_transfer:false — two calls, not one
 *     reverse_transfer:true refund; see _shared/lt-refund-logic.ts for why.
 *
 * Refunds made by hand in the Stripe dashboard are recorded first; see
 * outside-refunds.ts.
 *
 * It then looks for what needs a person (payouts the bank returned or that stay
 * blocked, events never closed, refunds that bounced, card disputes) and e-mails
 * the team once per problem; see _shared/lt-payment-alerts.ts.
 *
 * Nothing is paid or refunded twice: the candidate RPCs only return un-paid-out /
 * un-refunded rows, each row is claimed before Stripe is called, a payout already
 * at Stripe is recorded instead of repeated, and refund amounts are derived from
 * live Stripe state so a partially-executed row converges on the next run.
 *
 * Invoked by pg_cron (see the companion migration). Env: STRIPE_SECRET_KEY,
 * SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, RESEND_API_KEY, FROM_EMAIL.
 */

import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import Stripe from 'stripe';

import { requireSecretApikey } from '../_shared/auth.ts';
import {
  disputeStatuses,
  executeEntryRefund,
  hourKey,
  retrieveCharge,
} from '../_shared/lt-entry-refund.ts';
import {
  alertOverRefund,
  errorText,
  formatCents,
  raisePaymentAlert,
  sendPaymentAlerts,
} from '../_shared/lt-payment-alerts.ts';

import { recordOutsideRefunds } from './outside-refunds.ts';
import {
  combineDisputes,
  disputeMoneyText,
  disputeNeedsAnswer,
  disputeState,
  groupPayouts,
  isDisputeToReport,
  isReturned,
  payoutKey,
  type DisputeState,
  type DisputedEntry,
  type PaymentPayouts,
} from './settle-logic.ts';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

interface ReleaseRow {
  payment_id: string;
  stripe_payment_intent_id: string | null;
  stripe_charge_id: string | null;
  organizer_amount_cents: number;
  refund_amount_cents: number;
  currency: string;
  organizer_stripe_account_id: string | null;
  organizer_onboarded: boolean;
  event_id: string;
  event_name: string;
}

interface CancelRow {
  payment_id: string;
  stripe_payment_intent_id: string | null;
  stripe_charge_id: string | null;
  entry_cents: number;
  currency: string;
}

const DAY = 86_400;
const daysAgo = (days: number) => Math.floor(Date.now() / 1000) - days * DAY;

async function claim(admin: Admin, paymentId: string, action: string): Promise<boolean> {
  const { data, error } = await admin.rpc('lt_claim_payment', {
    p_payment_id: paymentId,
    p_action: action,
  });
  if (error) throw error;
  return data === true;
}

async function rpcRows<T>(admin: Admin, fn: string): Promise<T[]> {
  const { data, error } = await admin.rpc(fn);
  if (error) throw error;
  return (data ?? []) as T[];
}

/**
 * Read each organizer account's recent payouts once: what was already sent for an
 * entry, and what the bank sent back (reopened here so it is paid again).
 */
async function readPayouts(
  admin: Admin,
  stripe: Stripe
): Promise<Map<string, Map<string, PaymentPayouts>>> {
  const byAccount = new Map<string, Map<string, PaymentPayouts>>();
  const accounts = await rpcRows<{ stripe_account_id: string }>(admin, 'lt_payout_accounts');

  for (const { stripe_account_id: account } of accounts) {
    try {
      const payouts = await stripe.payouts
        .list({ limit: 100, created: { gte: daysAgo(30) } }, { stripeAccount: account })
        .autoPagingToArray({ limit: 5000 });
      byAccount.set(account, groupPayouts(payouts));

      for (const p of payouts) {
        const paymentId = p.metadata?.paymentId;
        if (!isReturned(p.status) || p.metadata?.rallia_flow !== 'lt_release' || !paymentId) {
          continue;
        }
        await raisePaymentAlert(admin, {
          key: `payout_returned:${p.id}`,
          kind: 'payout_returned',
          title: "The bank sent back an organizer's payout",
          detail:
            `${formatCents(p.amount, p.currency)}. ${p.failure_message ?? p.status}. The organizer ` +
            `must check their bank details; we try again automatically. ` +
            `Payment ${paymentId}, payout ${p.id}, account ${account}.`,
          remind: false,
        });
        const { error } = await admin
          .from('lt_registration_payment')
          .update({ stripe_payout_id: null, released_at: null, settling_until: null })
          .eq('id', paymentId)
          .eq('stripe_payout_id', p.id);
        if (error) throw error;
      }
    } catch (e) {
      // Unknown history: this account is skipped below rather than risk paying twice.
      byAccount.delete(account);
      await raisePaymentAlert(admin, {
        key: `payout_account:${account}`,
        kind: 'payout_account',
        title: "Cannot read an organizer's Stripe account",
        detail: `Their payouts are on hold until it works. ${errorText(e)}. Account ${account}.`,
      });
    }
  }
  return byAccount;
}

async function recordPayout(admin: Admin, paymentId: string, payoutId: string): Promise<boolean> {
  const now = new Date().toISOString();
  const { error } = await admin
    .from('lt_registration_payment')
    .update({ stripe_payout_id: payoutId, released_at: now, updated_at: now })
    .eq('id', paymentId)
    .is('stripe_payout_id', null);
  // Not lost: the next run finds this payout at Stripe and records it.
  if (error) console.error('[lt-settle] payout sent but not recorded', paymentId, payoutId, error);
  return !error;
}

async function recordDispute(
  admin: Admin,
  paymentId: string,
  state: DisputeState | null
): Promise<void> {
  const { error } = await admin
    .from('lt_registration_payment')
    .update({ dispute_status: state, updated_at: new Date().toISOString() })
    .eq('id', paymentId);
  if (error) throw error;
}

async function releaseCompleted(admin: Admin, stripe: Stripe): Promise<number> {
  const payouts = await readPayouts(admin, stripe);
  const candidates = await rpcRows<ReleaseRow>(admin, 'lt_release_candidates');
  let released = 0;

  for (const row of candidates) {
    const account = row.organizer_stripe_account_id;
    // Organizer not (yet) ready: a later run retries, the watchlist reports it.
    if (!row.organizer_onboarded || !account) continue;
    const history = payouts.get(account);
    if (!history) continue;

    try {
      if (!(await claim(admin, row.payment_id, 'payout'))) continue;

      const past = history.get(row.payment_id);
      if (past?.live) {
        if (await recordPayout(admin, row.payment_id, past.live)) released += 1;
        continue;
      }

      const charge = await retrieveCharge(
        stripe,
        row.stripe_charge_id,
        row.stripe_payment_intent_id
      );
      if (!charge) throw new Error('no charge found at Stripe');
      // Asked for every payout: if Stripe does not answer, nothing is sent this time.
      const dispute = combineDisputes(await disputeStatuses(stripe, charge.id));
      if (dispute === 'open' || dispute === 'lost') {
        await recordDispute(admin, row.payment_id, dispute);
        continue;
      }
      if (charge.amount_refunded !== row.refund_amount_cents) {
        await raisePaymentAlert(admin, {
          key: `ledger_mismatch:${row.payment_id}`,
          kind: 'ledger_mismatch',
          title: `Payout on hold, refund amounts differ: ${row.event_name}`,
          detail:
            `Stripe shows ${formatCents(charge.amount_refunded, row.currency)} refunded, the app ` +
            `shows ${formatCents(row.refund_amount_cents, row.currency)}. Correct the app's record ` +
            `to release the payout. Payment ${row.payment_id}, Stripe ${charge.id}.`,
        });
        continue;
      }

      // The entry already sits in the organizer's connected balance (it settled
      // there at charge time). "Release" = a payout of their share from that
      // balance to their bank; Rallia only decides the timing, never holds it.
      const payout = await stripe.payouts.create(
        {
          amount: row.organizer_amount_cents,
          currency: row.currency.toLowerCase(),
          metadata: { rallia_flow: 'lt_release', paymentId: row.payment_id },
        },
        {
          idempotencyKey: payoutKey(row.payment_id, past?.returned.length ?? 0, hourKey()),
          stripeAccount: account,
        }
      );
      if (await recordPayout(admin, row.payment_id, payout.id)) released += 1;
    } catch (e) {
      console.error('[lt-settle] release failed', row.payment_id, e);
      const code = (e as { code?: string })?.code ?? 'error';
      // Card funds take days to clear: only the 3-day watchlist reports this one.
      if (code === 'balance_insufficient') continue;
      await raisePaymentAlert(admin, {
        key: `payout_failed:${row.event_id}:${code}`,
        kind: 'payout_failed',
        title: `Organizer payout failed: ${row.event_name}`,
        detail:
          `${errorText(e)}. It is retried every hour. Example: payment ${row.payment_id}, ` +
          `${formatCents(row.organizer_amount_cents, row.currency)}, account ${account}.`,
      });
    }
  }
  return released;
}

async function refundCancelled(admin: Admin, stripe: Stripe): Promise<number> {
  const candidates = await rpcRows<CancelRow>(admin, 'lt_cancel_refund_candidates');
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
          reason: 'event_cancelled',
          idempotencyPrefix: `lt-cancel-refund-${hourKey()}`,
        });
        if (overCents > 0) await alertOverRefund(admin, row.payment_id, overCents, row.currency);
      }

      const now = new Date().toISOString();
      const { error } = await admin
        .from('lt_registration_payment')
        .update({
          status: 'refunded',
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
        key: `cancel_refund:${row.payment_id}`,
        kind: 'cancel_refund',
        title: 'Refund failed after a cancellation or removal',
        detail:
          `${formatCents(row.entry_cents, row.currency)} owed to the player. ${errorText(e)}. ` +
          `It is retried every hour. Payment ${row.payment_id}, Stripe ${row.stripe_payment_intent_id}.`,
      });
    }
  }
  return refunded;
}

interface LedgerEntry extends DisputedEntry {
  id: string;
  stripe_payment_intent_id: string;
  dispute_status: DisputeState | null;
}

/** Ledger rows for these PaymentIntents: only our own money is reported. */
async function ledgerByIntent(admin: Admin, intents: string[]): Promise<Map<string, LedgerEntry>> {
  const map = new Map<string, LedgerEntry>();
  for (let i = 0; i < intents.length; i += 100) {
    const { data, error } = await admin.rpc('lt_payments_by_intent', {
      p_intents: intents.slice(i, i + 100),
    });
    if (error) throw error;
    for (const r of (data ?? []) as LedgerEntry[]) map.set(r.stripe_payment_intent_id, r);
  }
  return map;
}

const idOf = (v: string | { id: string } | null | undefined): string | null =>
  typeof v === 'string' ? v : (v?.id ?? null);

/** Record what each dispute does to its entry, and tell the team. */
async function syncDisputes(admin: Admin, stripe: Stripe): Promise<void> {
  const now = Math.floor(Date.now() / 1000);
  const disputes = (
    await stripe.disputes
      .list({ limit: 100, created: { gte: daysAgo(180) } })
      .autoPagingToArray({ limit: 1000 })
  ).filter(d => idOf(d.payment_intent));
  const ledger = await ledgerByIntent(admin, [
    ...new Set(disputes.map(d => idOf(d.payment_intent)!)),
  ]);

  const byIntent = new Map<string, typeof disputes>();
  for (const d of disputes) {
    const pi = idOf(d.payment_intent)!;
    byIntent.set(pi, [...(byIntent.get(pi) ?? []), d]);
  }

  for (const [pi, all] of byIntent) {
    const entry = ledger.get(pi);
    if (!entry) continue;
    const state = combineDisputes(all.map(d => d.status))!;
    const changed = state !== entry.dispute_status;

    for (const d of all) {
      if (!isDisputeToReport(d.status, d.created, now, changed)) continue;
      const own = disputeState(d.status);
      const due = d.evidence_details?.due_by;
      await raisePaymentAlert(admin, {
        // A new key once it closes, so the team also gets the outcome.
        key: `dispute:${d.id}` + (own === 'open' ? '' : `:${d.status}`),
        kind: 'dispute',
        title: `Card dispute of ${formatCents(d.amount, d.currency)}${own === 'open' ? '' : `: ${d.status}`}`,
        detail:
          `Reason: ${d.reason}. Status: ${d.status}. ` +
          (disputeNeedsAnswer(d.status) && due
            ? `Answer in Stripe before ${new Date(due * 1000).toISOString().slice(0, 10)}. `
            : '') +
          disputeMoneyText(state, entry, formatCents(entry.share_cents, d.currency)) +
          ` Payment ${entry.id}, dispute ${d.id}.`,
        remind: own === 'open',
      });
    }
    // Last: if it fails, the next run sees the same change and reports it again.
    if (changed) await recordDispute(admin, entry.id, state);
  }
}

/** A refund can be accepted, then refused by the player's bank days later. */
async function reportBouncedRefunds(admin: Admin, stripe: Stripe): Promise<void> {
  const bounced = (
    await stripe.refunds
      .list({ limit: 100, created: { gte: daysAgo(35) } })
      .autoPagingToArray({ limit: 2000 })
  ).filter(r => (r.status === 'failed' || r.status === 'canceled') && idOf(r.payment_intent));
  const ledger = await ledgerByIntent(
    admin,
    bounced.map(r => idOf(r.payment_intent)!)
  );

  for (const r of bounced) {
    const paymentId = ledger.get(idOf(r.payment_intent)!)?.id;
    if (!paymentId) continue;
    await raisePaymentAlert(admin, {
      key: `refund_bounced:${r.id}`,
      kind: 'refund_bounced',
      title: "A player's bank refused a refund",
      detail:
        `${formatCents(r.amount, r.currency)} came back to Rallia's Stripe balance ` +
        `(${r.failure_reason ?? r.status}). The player has to be paid another way. ` +
        `Payment ${paymentId}, refund ${r.id}.`,
      remind: false,
    });
  }
}

async function reportWatchlist(admin: Admin): Promise<void> {
  const rows = await rpcRows<{
    key: string;
    kind: string;
    title: string;
    detail: string;
    remind: boolean;
  }>(admin, 'lt_money_watchlist');
  for (const row of rows) await raisePaymentAlert(admin, row);
}

/** One failing step must not stop the others, and must not stay silent. */
async function step<T>(admin: Admin, name: string, run: () => Promise<T>): Promise<T | null> {
  try {
    return await run();
  } catch (e) {
    await raisePaymentAlert(admin, {
      key: `job_failed:${name}`,
      kind: 'job_failed',
      title: `Hourly payment job: "${name}" failed`,
      detail: `${errorText(e)}. It is retried every hour.`,
    });
    return null;
  }
}

Deno.serve(async req => {
  // Server-to-server only (pg_cron). The companion cron sends the secret key in
  // the `apikey:` header; reject anything else so this money-moving job can't be
  // triggered by arbitrary callers.
  const authError = requireSecretApikey(req);
  if (authError) return authError;

  try {
    const stripeSecretKey = Deno.env.get('STRIPE_SECRET_KEY')!;
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const stripe = new Stripe(stripeSecretKey, { apiVersion: '2023-10-16' });
    const admin = createClient(supabaseUrl, serviceRoleKey);

    // Before the payouts, so only what is left of the entry is paid.
    await step(admin, 'refunds made in Stripe', () => recordOutsideRefunds(admin, stripe));
    // Before the payouts, so the organizer's summary is right the same hour.
    await step(admin, 'disputes', () => syncDisputes(admin, stripe));
    const released = await step(admin, 'payouts', () => releaseCompleted(admin, stripe));
    const refunded = await step(admin, 'cancellation refunds', () =>
      refundCancelled(admin, stripe)
    );
    await step(admin, 'bounced refunds', () => reportBouncedRefunds(admin, stripe));
    await step(admin, 'watchlist', () => reportWatchlist(admin));
    const alerted = await sendPaymentAlerts(admin, stripeSecretKey.includes('_test_'));

    return new Response(JSON.stringify({ released, refunded, alerted }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  } catch (e) {
    console.error('[lt-settle-event-payments]', e);
    return new Response('handler failed', { status: 500 });
  }
});
