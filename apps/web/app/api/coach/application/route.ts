import { NextRequest, NextResponse } from 'next/server';
import { CoachServiceError, submitCoachApplication } from '@rallia/shared-services';

import { createClient } from '@/lib/supabase/server';

const str = (v: unknown) => (typeof v === 'string' ? v : '');

export async function POST(request: NextRequest) {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return NextResponse.json({ error: 'NOT_AUTHENTICATED' }, { status: 401 });
  }

  const body = await request.json().catch(() => null);
  if (!body || typeof body !== 'object') {
    return NextResponse.json({ error: 'INVALID_BODY' }, { status: 400 });
  }

  const sportIds = Array.isArray(body.sportIds)
    ? body.sportIds.filter((s: unknown): s is string => typeof s === 'string')
    : [];
  const languages = Array.isArray(body.languages)
    ? body.languages.filter((s: unknown): s is string => typeof s === 'string')
    : [];
  const years =
    typeof body.yearsExperience === 'number' && Number.isInteger(body.yearsExperience)
      ? body.yearsExperience
      : null;

  try {
    const coach = await submitCoachApplication(supabase, {
      firstName: str(body.firstName),
      lastName: str(body.lastName),
      headline: str(body.headline),
      bio: str(body.bio),
      sportIds,
      city: str(body.city),
      languages,
      yearsExperience: years,
      certifications: str(body.certifications) || null,
      websiteUrl: str(body.websiteUrl) || null,
    });
    return NextResponse.json({ status: coach.status });
  } catch (e) {
    if (e instanceof CoachServiceError && e.code !== 'UNKNOWN') {
      return NextResponse.json({ error: e.code }, { status: 400 });
    }
    // Table CHECK constraints (lengths) surface here as UNKNOWN.
    console.error('[coach/application]', e);
    return NextResponse.json({ error: 'UNKNOWN' }, { status: 400 });
  }
}
