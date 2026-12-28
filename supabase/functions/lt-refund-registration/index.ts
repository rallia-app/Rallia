/**
 * lt-refund-registration
 *
 * A paid player withdraws from a tournament. The SQL RPC
 * `tournament_request_refund` validates ownership, withdraws the registration
 * (optimistic-locked so a double-tap can't double-refund), and returns the
 * refundable ENTRY amount per the organizer's policy + cutoff. The service fee
 * is never refunded.
 *
 * v0 model: the entry sits in the organizer's connected balance (destination
 * charge). This function claws the refundable entry back with an explicit
 * transfer reversal, then refunds the player with `reverse_transfer:false` and
 * `refund_application_fee:false` (Rallia keeps its fee). Two calls, not one
 * reverse_transfer:true refund — see _shared/lt-refund-logic.ts for why.
 *
 * POST /lt-refund-registration   (authenticated — JWT validated internally)
 * Body:    { registrationId: string, versionWas: number }    -- tournament entry
 *      or  { seasonMemberId: string, versionWas: number }    -- league season entry
 *          (exactly one of registrationId / seasonMemberId)
 * Success: { withdrawn: true, refundedCents: number, creditReturnedCents: number }
 *          (refundedCents goes to the card, creditReturnedCents to the account credit)
 * Errors:  { error: ErrorCode }
 *
 * Env: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY, STRIPE_SECRET_KEY
 */

import { createClient } from '@supabase/supabase-js';
import Stripe from 'stripe';

import { executeEntryRefund, hourKey } from '../_shared/lt-entry-refund.ts';
import {
  alertOverRefund,
  errorText,
  formatCents,
  raisePaymentAlert,
} from '../_shared/lt-payment-alerts.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization, x-client-info, apikey',
};

type ErrorCode =
  | 'missing_auth'
  | 'invalid_auth'
  | 'invalid_body'
  | 'not_owner'
  | 'registration_not_found'
  | 'withdraw_not_allowed'
  | 'no_paid_registration'
  | 'enrollment_not_found'
  | 'no_paid_enrollment'
  | 'lock_conflict'
  | 'refund_failed'
  | 'internal_error';

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}
function err(code: ErrorCode, status = 400) {
  return json({ error: code }, status);
}

function mapRpcError(message: string | undefined): ErrorCode {
  switch (message) {
    case 'NOT_OWNER':
      return 'not_owner';
    case 'REGISTRATION_NOT_FOUND':
      return 'registration_not_found';
    case 'WITHDRAW_NOT_ALLOWED':
      return 'withdraw_not_allowed';
    case 'NO_PAID_REGISTRATION':
      return 'no_paid_registration';
    case 'ENROLLMENT_NOT_FOUND':
      return 'enrollment_not_found';
    case 'NO_PAID_ENROLLMENT':
      return 'no_paid_enrollment';
    case 'OPTIMISTIC_LOCK_CONFLICT':
      return 'lock_conflict';
    default:
      return 'refund_failed';
  }
}

interface RefundPlan {
  payment_id: string;
  stripe_payment_intent_id: string | null;
  stripe_charge_id: string | null;
  entry_cents: number;
  refundable_entry_cents: number;
  currency: string;
}

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) return err('missing_auth', 401);

    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const supabaseAnonKey = Deno.env.get('SUPABASE_ANON_KEY')!;
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const stripeSecretKey = Deno.env.get('STRIPE_SECRET_KEY')!;

    const userClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const {
      data: { user },
      error: authError,
    } = await userClient.auth.getUser();
    if (authError || !user) return err('invalid_auth', 401);

    // Exactly one of registrationId (tournament) / seasonMemberId (season).
    // Both RPCs return the same 8-column plan, so everything downstream is shared.
    let registrationId: string | null = null;
    let seasonMemberId: string | null = null;
    let versionWas: number;
    try {
      const body = await req.json();
      if (body?.registrationId && typeof body.registrationId === 'string') {
        registrationId = body.registrationId;
      }
      if (body?.seasonMemberId && typeof body.seasonMemberId === 'string') {
        seasonMemberId = body.seasonMemberId;
      }
      versionWas = body?.versionWas;
      if (!registrationId === !seasonMemberId) throw new Error();
      if (typeof versionWas !== 'number') throw new Error();
    } catch {
      return err('invalid_body');
    }

    // Withdraw + compute the refundable entry (as the user; SECURITY DEFINER).
    const { data: rows, error: rpcError } = registrationId
      ? await userClient.rpc('tournament_request_refund', {
          p_registration_id: registrationId,
          p_version_was: versionWas,
        })
      : await userClient.rpc('season_request_refund', {
          p_season_member_id: seasonMemberId,
          p_version_was: versionWas,
        });
    if (rpcError) return err(mapRpcError(rpcError.message), 400);

    const plan = (Array.isArray(rows) ? rows[0] : rows) as RefundPlan | undefined;
    if (!plan) return err('refund_failed');

    const admin = createClient(supabaseUrl, serviceRoleKey);
    const { data: ledger, error: ledgerReadError } = await admin
      .from('lt_registration_payment')
      .select('credit_refund_cents')
      .eq('id', plan.payment_id)
      .maybeSingle();
    if (ledgerReadError) console.error('[lt-refund-registration] credit read', ledgerReadError);
    const creditReturnedCents: number = ledger?.credit_refund_cents ?? 0;

    const refundable = plan.refundable_entry_cents;
    // Nothing goes back to the card. The RPC already returned any credit.
    if (!refundable || refundable <= 0) {
      return json({ withdrawn: true, refundedCents: 0, creditReturnedCents });
    }

    const stripe = new Stripe(stripeSecretKey, { apiVersion: '2023-10-16' });
    const pi = plan.stripe_payment_intent_id;
    if (!pi) return err('refund_failed');

    // The RPC has already committed the withdrawal. If the Stripe call now
    // fails, the player is withdrawn and unrefunded with no way back: retrying
    // hits OPTIMISTIC_LOCK_CONFLICT because the version was bumped, and even
    // with the fresh version the RPC's status filter no longer matches a
    // withdrawn row. So undo the withdrawal and let them try again.
    //
    // Safe if the money actually moved and we only lost the response: the
    // executor derives both amounts from live Stripe state (plus idempotency
    // keys), so a retry skips whatever already went through — including a
    // reversal that succeeded before the refund failed — and the retry then
    // withdraws and marks the ledger correctly.
    const rollbackWithdrawal = async (): Promise<boolean> => {
      const at = new Date().toISOString();
      const { error } = registrationId
        ? await admin
            .from('tournament_registrations')
            .update({ status: 'registered', withdrawn_at: null, updated_at: at })
            .eq('id', registrationId)
            .eq('status', 'withdrawn')
        : await admin
            .from('season_members')
            .update({ status: 'enrolled', withdrawn_at: null, updated_at: at })
            .eq('id', seasonMemberId)
            .eq('status', 'withdrawn');
      if (error) {
        console.error(
          '[lt-refund-registration] CRITICAL: refund failed AND rollback failed. ' +
            'Player is withdrawn with no refund. payment_id=%s',
          plan.payment_id,
          error
        );
      }
      return !error;
    };

    // The entry sits in the organizer's connected balance; the executor claws
    // the refundable amount back with an explicit transfer reversal, then
    // refunds the player. Rallia's service fee is kept either way.
    try {
      const { overCents } = await executeEntryRefund(stripe, {
        paymentId: plan.payment_id,
        paymentIntentId: pi,
        chargeId: plan.stripe_charge_id,
        refundableEntryCents: refundable,
        reason: 'withdraw',
        // Hourly: Stripe repeats a refused answer for 24h on the same key.
        idempotencyPrefix: `lt-refund-${hourKey()}`,
      });
      if (overCents > 0) await alertOverRefund(admin, plan.payment_id, overCents, plan.currency);
    } catch (e) {
      console.error('[lt-refund-registration] stripe refund failed, undoing withdrawal', e);
      const restored = await rollbackWithdrawal();
      await raisePaymentAlert(admin, {
        key: `withdraw_refund:${plan.payment_id}:${new Date().toISOString().slice(0, 10)}`,
        kind: 'withdraw_refund',
        title: 'Refund failed when a player withdrew',
        detail:
          `${formatCents(refundable, plan.currency)} not refunded. ${errorText(e)}. ` +
          (restored
            ? 'The player keeps their place and can try again. '
            : 'The player LOST their place and has no refund. ') +
          `Payment ${plan.payment_id}, Stripe ${pi}.`,
        remind: false,
      });
      return err('refund_failed', 502);
    }

    // The money is back with the player. If this write is lost the ledger still
    // reads 'succeeded', which makes the row a release candidate and would pay
    // the organizer for a refund they already funded, so retry before giving up
    // and make the failure loud rather than silent.
    let ledgerError: unknown = null;
    for (let attempt = 0; attempt < 3; attempt++) {
      const { error } = await admin
        .from('lt_registration_payment')
        .update({
          status: refundable >= plan.entry_cents ? 'refunded' : 'partially_refunded',
          refund_amount_cents: refundable,
          refunded_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        })
        .eq('id', plan.payment_id);
      ledgerError = error;
      if (!error) break;
      await new Promise(r => setTimeout(r, 200 * (attempt + 1)));
    }
    if (ledgerError) {
      console.error(
        '[lt-refund-registration] CRITICAL: refunded %d cents but could not mark the ledger. ' +
          'This row will look like a payout candidate. payment_id=%s',
        refundable,
        plan.payment_id,
        ledgerError
      );
      await raisePaymentAlert(admin, {
        key: `withdraw_ledger:${plan.payment_id}`,
        kind: 'withdraw_ledger',
        title: 'Refund sent but not recorded in the app',
        detail:
          `${formatCents(refundable, plan.currency)} went back to the player, but the payment ` +
          `still reads as unrefunded. Payment ${plan.payment_id}, Stripe ${pi}.`,
        remind: false,
      });
      return err('refund_failed', 500);
    }

    return json({ withdrawn: true, refundedCents: refundable, creditReturnedCents });
  } catch (e) {
    console.error('[lt-refund-registration]', e);
    return err('internal_error', 500);
  }
});
