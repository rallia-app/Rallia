/**
 * Team e-mails about event money that needs a person.
 *
 * Any payment job calls `raisePaymentAlert`; the hourly settle job sends what is
 * new as one e-mail. The table decides what is new (one e-mail per problem, a
 * weekly reminder while it stays open), so retrying jobs never repeat it.
 */

import { Resend } from 'resend';

import { escapeHtml, wrapInLayout } from './email-layout.ts';

import type { SupabaseClient } from '@supabase/supabase-js';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

const TEAM_EMAILS = ['contact@rallia.ca'];

export interface PaymentAlert {
  /** Identifies the problem: the same key is the same problem. */
  key: string;
  kind: string;
  title: string;
  detail: string;
  /** true = still-open problem (weekly reminder), false = one-time event. */
  remind?: boolean;
}

export interface ClaimedAlert {
  key: string;
  kind: string;
  title: string;
  detail: string;
  first_seen_at: string;
  is_reminder: boolean;
}

/** Never throws: an alert must not break the money job that raises it. */
export async function raisePaymentAlert(admin: Admin, alert: PaymentAlert): Promise<void> {
  console.error('[lt-alert]', alert.key, '|', alert.title, '|', alert.detail);
  const { error } = await admin.rpc('lt_payment_alert_raise', {
    p_key: alert.key,
    p_kind: alert.kind,
    p_title: alert.title,
    p_detail: alert.detail,
    p_remind: alert.remind ?? true,
  });
  if (error) console.error('[lt-alert] could not record alert', alert.key, error);
}

/** Two refunds crossed: Stripe has no way to forbid it, so a person decides. */
export async function alertOverRefund(
  admin: Admin,
  paymentId: string,
  overCents: number,
  currency: string
): Promise<void> {
  await raisePaymentAlert(admin, {
    key: `over_refund:${paymentId}`,
    kind: 'over_refund',
    title: 'A player got back more than their entry',
    detail:
      `${formatCents(overCents, currency)} too much: a refund was made by hand in Stripe at the ` +
      `same moment as ours. Payment ${paymentId}.`,
    remind: false,
  });
}

export function formatCents(cents: number, currency: string): string {
  return `${(cents / 100).toFixed(2)} ${currency.toUpperCase()}`;
}

/** Short reason from a Stripe (or any) error, safe to put in an e-mail. */
export function errorText(e: unknown): string {
  const err = e as { code?: string; message?: string };
  return [err?.code, err?.message ?? String(e)].filter(Boolean).join(': ').slice(0, 300);
}

export function renderAlertEmail(
  alerts: ClaimedAlert[],
  testMode: boolean
): { subject: string; html: string } {
  const prefix = testMode ? '[TEST] ' : '';
  const subject =
    alerts.length === 1
      ? `${prefix}Payments: ${alerts[0].title}`
      : `${prefix}Payments: ${alerts.length} problems to look at`;

  const items = alerts
    .map(a => {
      const since = a.is_reminder ? ` (reminder, open since ${a.first_seen_at.slice(0, 10)})` : '';
      return (
        `<p style="margin: 0 0 4px 0;"><strong>${escapeHtml(a.title)}</strong>${since}</p>` +
        `<p style="margin: 0 0 20px 0;">${escapeHtml(a.detail)}</p>`
      );
    })
    .join('');

  return {
    subject,
    html: wrapInLayout({
      title: 'Tournament and league payments',
      content: items,
      footerNote:
        'Each problem is e-mailed once, with a weekly reminder while it is still open.' +
        (testMode ? ' Test environment: no real money.' : ''),
    }),
  };
}

/** E-mail every alert that is new. Returns how many were sent. */
export async function sendPaymentAlerts(admin: Admin, testMode: boolean): Promise<number> {
  const { data, error } = await admin.rpc('lt_payment_alerts_claim');
  if (error) throw error;
  const alerts = (data ?? []) as ClaimedAlert[];
  if (alerts.length === 0) return 0;

  const apiKey = Deno.env.get('RESEND_API_KEY');
  if (!apiKey) throw new Error('RESEND_API_KEY not configured, payment alerts not sent');

  const { subject, html } = renderAlertEmail(alerts, testMode);
  const { error: mailError } = await new Resend(apiKey).emails.send({
    from: Deno.env.get('FROM_EMAIL') || 'Rallia <no-reply@updates.rallia.ca>',
    to: TEAM_EMAILS,
    subject,
    html,
  });
  // Not marked as sent: the claim runs out and the next run tries again.
  if (mailError) throw new Error(`alert e-mail failed: ${mailError.message}`);

  const { error: sentError } = await admin.rpc('lt_payment_alerts_sent', {
    p_keys: alerts.map(a => a.key),
  });
  if (sentError) throw sentError;
  return alerts.length;
}
