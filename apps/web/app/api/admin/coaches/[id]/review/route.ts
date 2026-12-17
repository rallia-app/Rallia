import { NextRequest, NextResponse } from 'next/server';
import { CoachServiceError, reviewCoach } from '@rallia/shared-services';

import { requireApiRole } from '@/lib/supabase/check-admin';
import { createClient } from '@/lib/supabase/server';

const DECISIONS = ['approved', 'rejected', 'suspended'] as const;
type Decision = (typeof DECISIONS)[number];

/** User-scoped client on purpose: admin_review_coach gates on is_admin() and stamps auth.uid(). */
export async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
  }

  const { allowed } = await requireApiRole(user.id, ['super_admin', 'moderator']);
  if (!allowed) {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
  }

  const body = await request.json().catch(() => null);
  const status = body?.status as Decision;
  if (!DECISIONS.includes(status)) {
    return NextResponse.json({ error: 'INVALID_STATUS' }, { status: 400 });
  }
  const note = typeof body?.note === 'string' ? body.note : undefined;

  try {
    const coach = await reviewCoach(supabase, id, status, note);
    return NextResponse.json({ status: coach.status });
  } catch (e) {
    const code = e instanceof CoachServiceError ? e.code : 'UNKNOWN';
    if (code === 'UNKNOWN') console.error('[admin/coaches/review]', e);
    return NextResponse.json({ error: code }, { status: code === 'NOT_ADMIN' ? 403 : 400 });
  }
}
