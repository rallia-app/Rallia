/**
 * Email Handler for Notification Delivery
 * Uses Resend SDK to send email notifications
 */

import { Resend } from 'resend';
import { SignJWT } from 'https://esm.sh/jose@5';

import type { GameTimes } from '../game-times.ts';
import type { NotificationRecord, DeliveryResult, OrganizationInfo } from '../types.ts';
import { renderOrgEmail } from '../templates/organization.ts';
import { generateEmailHtml, generateEmailSubject } from '../templates/match.ts';
import { isFakeSeedEmail } from '../../_shared/email-guards.ts';
import { createSendThrottle, sendWithRateLimitRetry } from '../../_shared/send-throttle.ts';

const RESEND_API_KEY = Deno.env.get('RESEND_API_KEY');
const FROM_EMAIL = Deno.env.get('FROM_EMAIL') || 'Rallia <no-reply@updates.rallia.ca>';
const SITE_URL = Deno.env.get('NEXT_PUBLIC_BASE_URL') || 'https://rallia.app';
// Signs per-recipient one-click unsubscribe tokens, verified by the web route
// /api/notifications/unsubscribe. JWT_SECRET is the effective secret here — the
// SUPABASE_ prefix is reserved, so SUPABASE_JWT_SECRET is never set on the edge.
// The web verifier resolves the secret in this same order; keep JWT_SECRET aligned
// across Vercel and the Supabase function secrets.
const JWT_SECRET = Deno.env.get('JWT_SECRET') ?? Deno.env.get('SUPABASE_JWT_SECRET');
const ENC = new TextEncoder();
// One send per invocation, but invitation bursts run many at once: pace per isolate and retry 429s with jitter.
const throttle = createSendThrottle(4);
const jitteredSleep = (ms: number) =>
  new Promise<void>(resolve => setTimeout(resolve, ms + Math.random() * 1000));

/**
 * Build a signed one-click unsubscribe URL for a user. Returns null when no
 * signing secret is configured so callers degrade gracefully (no header/link).
 */
async function buildUnsubscribeUrl(
  userId: string,
  notificationType?: string
): Promise<string | null> {
  if (!JWT_SECRET) return null;
  // ntype scopes the unsubscribe to one notification type instead of all email.
  const claims = notificationType
    ? { aud: 'notification_email_unsub', ntype: notificationType }
    : { aud: 'notification_email_unsub' };
  const token = await new SignJWT(claims)
    .setProtectedHeader({ alg: 'HS256' })
    .setSubject(userId)
    .setIssuedAt()
    .setExpirationTime('60d')
    .sign(ENC.encode(JWT_SECRET));
  return `${SITE_URL}/api/notifications/unsubscribe?token=${encodeURIComponent(token)}`;
}

/**
 * Send an email notification via Resend
 */
export async function sendEmail(
  notification: NotificationRecord,
  recipientEmail: string,
  locale: string = 'en-US',
  options: { unsubscribeType?: string; gameTimes?: GameTimes | null } = {}
): Promise<DeliveryResult> {
  if (!RESEND_API_KEY) {
    return {
      channel: 'email',
      status: 'failed',
      errorMessage: 'RESEND_API_KEY not configured',
    };
  }

  if (isFakeSeedEmail(recipientEmail)) {
    return {
      channel: 'email',
      status: 'skipped_missing_contact',
      errorMessage: 'fake seed user — no real inbox',
    };
  }

  try {
    // An account notice is sent whatever the preferences, so it offers no unsubscribe.
    const unsubscribeUrl =
      notification.type === 'account_suspended'
        ? undefined
        : ((await buildUnsubscribeUrl(notification.user_id, options.unsubscribeType)) ?? undefined);
    const htmlContent = generateEmailHtml(
      notification,
      locale,
      SITE_URL,
      unsubscribeUrl,
      options.gameTimes
    );
    const subject = generateEmailSubject(notification);

    const resend = new Resend(RESEND_API_KEY);
    const { data, error } = await sendWithRateLimitRetry(
      throttle,
      () =>
        resend.emails.send({
          from: FROM_EMAIL,
          to: recipientEmail,
          subject,
          html: htmlContent,
          ...(unsubscribeUrl && {
            headers: {
              'List-Unsubscribe': `<${unsubscribeUrl}>`,
              'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click',
            },
          }),
        }),
      jitteredSleep
    );

    if (error) {
      return {
        channel: 'email',
        status: 'failed',
        errorMessage: error.message,
        providerResponse: error,
      };
    }

    return {
      channel: 'email',
      status: 'success',
      providerResponse: { id: data?.id },
    };
  } catch (error) {
    return {
      channel: 'email',
      status: 'failed',
      errorMessage: error instanceof Error ? error.message : 'Unknown error',
    };
  }
}

/**
 * Send an organization-branded email notification via Resend
 */
export async function sendOrgEmail(
  notification: NotificationRecord,
  recipientEmail: string,
  organization: OrganizationInfo,
  locale: string = 'en-US'
): Promise<DeliveryResult> {
  if (!RESEND_API_KEY) {
    return {
      channel: 'email',
      status: 'failed',
      errorMessage: 'RESEND_API_KEY not configured',
    };
  }

  if (isFakeSeedEmail(recipientEmail)) {
    return {
      channel: 'email',
      status: 'skipped_missing_contact',
      errorMessage: 'fake seed user — no real inbox',
    };
  }

  try {
    const { subject, html } = renderOrgEmail(notification, organization, locale, SITE_URL);

    // Use organization's email as sender if available, otherwise fall back to default
    const fromEmail = organization.email || FROM_EMAIL;

    const resend = new Resend(RESEND_API_KEY);
    const { data, error } = await sendWithRateLimitRetry(
      throttle,
      () => resend.emails.send({ from: fromEmail, to: recipientEmail, subject, html }),
      jitteredSleep
    );

    if (error) {
      return {
        channel: 'email',
        status: 'failed',
        errorMessage: error.message,
        providerResponse: error,
      };
    }

    return {
      channel: 'email',
      status: 'success',
      providerResponse: { id: data?.id, organizationId: organization.id },
    };
  } catch (error) {
    return {
      channel: 'email',
      status: 'failed',
      errorMessage: error instanceof Error ? error.message : 'Unknown error',
    };
  }
}
