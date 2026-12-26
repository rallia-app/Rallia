import * as Sentry from '@sentry/nextjs';
import { NextRequest, NextResponse } from 'next/server';

import { AdminCheckError, requireApiRight } from '@/lib/supabase/check-admin';
import { createClient, createServiceRoleClient } from '@/lib/supabase/server';

// Map the domain errors raised by post_global_announcement to HTTP statuses.
const RPC_ERROR_STATUS: Record<string, number> = {
  NOT_AUTHORIZED: 403,
  EMPTY_CONTENT: 400,
  CHANNEL_NOT_FOUND: 404,
  INVALID_LANGUAGE: 400,
  INVALID_SPORT: 400,
  INVALID_MARKET: 400,
};

const LANGUAGES = new Set(['en', 'fr']);
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Optional audience: a language ('en' | 'fr'), a sport id and a market id. Anything else means everyone. */
function parseAudience(language: unknown, sportId: unknown, marketId: unknown) {
  return {
    language: typeof language === 'string' && LANGUAGES.has(language) ? language : null,
    sportId: typeof sportId === 'string' && UUID_RE.test(sportId) ? sportId : null,
    marketId: typeof marketId === 'string' && UUID_RE.test(marketId) ? marketId : null,
  };
}

/** GET /api/admin/announcements?language=&sportId=&marketId= : how many players the audience reaches. */
export async function GET(request: NextRequest) {
  try {
    const supabase = await createClient();
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();
    if (authError || !user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }
    const { allowed } = await requireApiRight(user.id, 'announcements.send');
    if (!allowed) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const params = new URL(request.url).searchParams;
    const audience = parseAudience(
      params.get('language'),
      params.get('sportId'),
      params.get('marketId')
    );
    const { data, error } = await supabase.rpc('count_announcement_audience', {
      p_language: audience.language ?? undefined,
      p_sport_id: audience.sportId ?? undefined,
      p_market_id: audience.marketId ?? undefined,
    });
    if (error) {
      Sentry.captureException(error);
      return NextResponse.json({ error: error.message }, { status: 500 });
    }
    return NextResponse.json({ count: data ?? 0 });
  } catch (error) {
    if (error instanceof AdminCheckError) {
      return NextResponse.json({ error: 'Admin check unavailable' }, { status: 503 });
    }
    Sentry.captureException(error);
    return NextResponse.json({ error: 'Unexpected error' }, { status: 500 });
  }
}

export async function POST(request: NextRequest) {
  try {
    // User-scoped client on purpose: post_global_announcement is SECURITY DEFINER
    // and gates on is_admin()/auth.uid() and stamps metadata.posted_by = auth.uid().
    // The service-role client has no auth.uid(), so it would fail the DB gate.
    const supabase = await createClient();
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();

    if (authError || !user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const { allowed } = await requireApiRight(user.id, 'announcements.send');
    if (!allowed) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const { content, language, sportId, marketId } = await request.json();
    const audience = parseAudience(language, sportId, marketId);

    if (!content || typeof content !== 'string' || content.trim() === '') {
      return NextResponse.json({ error: 'EMPTY_CONTENT' }, { status: 400 });
    }

    const { data: messageId, error } = await supabase.rpc('post_global_announcement', {
      p_content: content.trim(),
      p_language: audience.language ?? undefined,
      p_sport_id: audience.sportId ?? undefined,
      p_market_id: audience.marketId ?? undefined,
    });

    if (error) {
      Sentry.captureException(error);
      const status = RPC_ERROR_STATUS[error.message] ?? 500;
      return NextResponse.json({ error: error.message }, { status });
    }

    // Audit the broadcast. Best-effort — never fails the request. Direct insert
    // rather than log_admin_action(): that RPC has two overloads this arg set
    // matches ambiguously, so the call would silently error.
    try {
      const adminDb = createServiceRoleClient();
      const { error: auditError } = await adminDb.from('admin_audit_log').insert({
        admin_id: user.id,
        action_type: 'create',
        entity_type: 'system',
        entity_id: messageId,
        new_data: {
          kind: 'global_announcement',
          messageId,
          contentLength: content.trim().length,
          language: audience.language,
          sportId: audience.sportId,
          marketId: audience.marketId,
        },
      });
      if (auditError) {
        console.error('[Admin Announcements] audit log failed', auditError);
      }
    } catch (logError) {
      console.error('[Admin Announcements] audit log threw', logError);
    }

    return NextResponse.json({ success: true, messageId }, { status: 201 });
  } catch (error) {
    if (error instanceof AdminCheckError) {
      return NextResponse.json({ error: 'Admin check unavailable' }, { status: 503 });
    }
    Sentry.captureException(error);
    console.error('[Admin Announcements POST]', error);
    return NextResponse.json({ error: 'Unexpected error' }, { status: 500 });
  }
}
