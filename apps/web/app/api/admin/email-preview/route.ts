import { AdminCheckError, requireApiRight } from '@/lib/supabase/check-admin';
import { createClient } from '@/lib/supabase/server';
import { NextRequest, NextResponse } from 'next/server';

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

    const { allowed } = await requireApiRight(user.id, 'communications.send');
    if (!allowed) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const {
      data: { session },
    } = await supabase.auth.getSession();

    const { searchParams } = request.nextUrl;
    const template = searchParams.get('template') || '';
    const locale = searchParams.get('locale') || 'en-US';
    const mode = searchParams.get('mode') || 'light';
    const title = searchParams.get('title');
    const body = searchParams.get('body');
    const ctaText = searchParams.get('ctaText');
    const ctaUrl = searchParams.get('ctaUrl');

    const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
    const anonKey =
      process.env.SUPABASE_ANON_KEY || process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;

    if (!supabaseUrl || !anonKey) {
      return NextResponse.json({ error: 'Supabase configuration missing' }, { status: 500 });
    }

    const url = new URL(`${supabaseUrl}/functions/v1/email-preview`);
    url.searchParams.set('template', template);
    url.searchParams.set('locale', locale);
    url.searchParams.set('mode', mode);
    url.searchParams.set('raw', '1');
    if (title) url.searchParams.set('title', title);
    if (body) url.searchParams.set('body', body);
    if (ctaText) url.searchParams.set('ctaText', ctaText);
    if (ctaUrl) url.searchParams.set('ctaUrl', ctaUrl);

    const response = await fetch(url.toString(), {
      headers: {
        Authorization: `Bearer ${anonKey}`,
        // The function checks this session itself: its address is public.
        'x-admin-token': session?.access_token ?? '',
      },
    });

    if (!response.ok) {
      return new NextResponse('Failed to fetch email preview', {
        status: response.status,
      });
    }

    const html = await response.text();

    return new NextResponse(html, {
      headers: {
        'Content-Type': 'text/html; charset=utf-8',
        'Cache-Control': 'no-store',
      },
    });
  } catch (error) {
    if (error instanceof AdminCheckError) {
      return NextResponse.json({ error: 'Admin check unavailable' }, { status: 503 });
    }
    console.error('Email preview error:', error);
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 });
  }
}
