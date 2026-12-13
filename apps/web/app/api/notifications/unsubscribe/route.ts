import { jwtVerify } from 'jose';
import { NextRequest, NextResponse } from 'next/server';

import { getSiteOrigin } from '@/lib/site-origin';
import { createServiceRoleClient } from '@/lib/supabase/server';
import { getUnsubscribeTokenSecret } from '@/lib/unsubscribe-token';
import type { Database } from '@/types';

export const dynamic = 'force-dynamic';

const JWT_AUDIENCE = 'notification_email_unsub';

type NotificationType = Database['public']['Enums']['notification_type_enum'];

type VerifiedToken = { userId: string; notificationType: string | null };

async function verifyToken(token: string, secret: string): Promise<VerifiedToken | null> {
  try {
    const { payload } = await jwtVerify(token, new TextEncoder().encode(secret), {
      audience: JWT_AUDIENCE,
    });
    if (typeof payload.sub !== 'string') return null;
    // ntype: the token came from a fallback email and only covers that type.
    const notificationType = typeof payload.ntype === 'string' ? payload.ntype : null;
    return { userId: payload.sub, notificationType };
  } catch {
    return null;
  }
}

/**
 * Disable email for one notification type when the token is scoped, otherwise
 * for every type: a true "stop emailing me" unsubscribe. The all-types path
 * delegates to disable_all_email_notifications, which enumerates
 * notification_type_enum so new types are covered automatically.
 */
async function unsubscribe({
  userId,
  notificationType,
}: VerifiedToken): Promise<{ ok: true } | { ok: false; error: string }> {
  const supabase = createServiceRoleClient();
  const { error } = notificationType
    ? await supabase.from('notification_preference').upsert(
        {
          user_id: userId,
          notification_type: notificationType as NotificationType,
          channel: 'email',
          enabled: false,
        },
        { onConflict: 'user_id,notification_type,channel' }
      )
    : await supabase.rpc('disable_all_email_notifications', { p_user_id: userId });
  if (error) {
    return { ok: false, error: error.message };
  }
  return { ok: true };
}

/**
 * GET click flow — user clicks the unsubscribe link in the email footer.
 * Verifies the token, disables email notifications, then redirects to a
 * confirmation page.
 */
export async function GET(req: NextRequest): Promise<NextResponse> {
  const token = new URL(req.url).searchParams.get('token');
  const secret = getUnsubscribeTokenSecret();
  const origin = getSiteOrigin(req);

  if (!secret) {
    return NextResponse.redirect(`${origin}/notifications/unsubscribe?status=error`);
  }
  if (!token) {
    return NextResponse.redirect(`${origin}/notifications/unsubscribe?status=error`);
  }

  const verified = await verifyToken(token, secret);
  if (!verified) {
    return NextResponse.redirect(`${origin}/notifications/unsubscribe?status=error`);
  }

  const result = await unsubscribe(verified);
  const scope = result.ok && verified.notificationType ? '&scope=type' : '';
  return NextResponse.redirect(
    `${origin}/notifications/unsubscribe?status=${result.ok ? 'success' : 'error'}${scope}`
  );
}

/**
 * RFC 8058 one-click unsubscribe — Gmail / Apple Mail trigger this via the
 * `List-Unsubscribe-Post` header. Returns 200 on success without a redirect.
 */
export async function POST(req: NextRequest): Promise<NextResponse> {
  const token = new URL(req.url).searchParams.get('token');
  const secret = getUnsubscribeTokenSecret();

  if (!secret || !token) {
    return NextResponse.json({ ok: false, error: 'Missing token or secret' }, { status: 400 });
  }

  const verified = await verifyToken(token, secret);
  if (!verified) {
    return NextResponse.json({ ok: false, error: 'Invalid token' }, { status: 401 });
  }

  const result = await unsubscribe(verified);
  if (!result.ok) {
    return NextResponse.json({ ok: false, error: result.error }, { status: 500 });
  }
  return NextResponse.json({ ok: true });
}
