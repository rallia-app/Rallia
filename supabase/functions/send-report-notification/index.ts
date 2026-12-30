/**
 * Edge Function: Send Report Notification
 *
 * E-mails the team as soon as a player is reported. Called by the
 * email_report_to_team trigger on player_report.
 */

import { createClient } from '@supabase/supabase-js';
import { Resend } from 'resend';

import { requireSecretApikey } from '../_shared/auth.ts';

import { deliverReport, isReportNotice } from './delivery.ts';

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async req => {
  const authError = requireSecretApikey(req);
  if (authError) return authError;
  if (req.method !== 'POST') return json({ success: false, error: 'Method not allowed' }, 405);

  const apiKey = Deno.env.get('RESEND_API_KEY');
  if (!apiKey) {
    console.error('RESEND_API_KEY not configured, report e-mail not sent');
    return json({ success: false, error: 'Email service not configured' }, 500);
  }

  const report: unknown = await req.json().catch(() => null);
  if (!isReportNotice(report)) return json({ success: false, error: 'Invalid report' }, 400);

  const resend = new Resend(apiKey);
  const admin = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  try {
    const reached = await deliverReport(report, {
      siteUrl: Deno.env.get('NEXT_PUBLIC_SITE_URL') ?? 'https://www.rallia.app',
      send: async (email, idempotencyKey) => {
        const { error } = await resend.emails.send(
          { from: Deno.env.get('FROM_EMAIL') || 'Rallia <no-reply@updates.rallia.ca>', ...email },
          { idempotencyKey }
        );
        return { error: error?.message ?? null };
      },
      emailOfAdmin: async id => (await admin.auth.admin.getUserById(id)).data.user?.email ?? null,
      wait: ms => new Promise(resolve => setTimeout(resolve, ms)),
    });
    console.log('Report e-mail sent:', report.reportId, 'addresses:', reached);
    return json({ success: true, reached });
  } catch (error) {
    console.error('Report e-mail failed:', report.reportId, (error as Error).message);
    return json({ success: false, error: (error as Error).message }, 502);
  }
});
