import { deletePlayer, getDeletionPlan } from '@/lib/admin/delete-player';
import { AdminCheckError, requireApiRight } from '@/lib/supabase/check-admin';
import { createClient, createServiceRoleClient } from '@/lib/supabase/server';
import { protectedAccounts, type AccountDeletionPlan } from '@rallia/shared-utils';
import { NextRequest, NextResponse } from 'next/server';

const DEMO_ACCOUNT_EMAIL = 'demo@rallia.ca';
const PROTECTED_MESSAGE = 'You cannot do this to your own account or to another admin';

async function touchesProtectedAccount(
  adminDb: ReturnType<typeof createServiceRoleClient>,
  actor: { id: string; role: string | null },
  playerIds: string[]
): Promise<boolean> {
  const { data: admins, error } = await adminDb.from('admin').select('id').in('id', playerIds);
  if (error) throw new AdminCheckError(error);
  return (
    protectedAccounts(
      actor,
      playerIds,
      admins.map(a => a.id)
    ).length > 0
  );
}

/** What deleting this player would do to their events and money. Changes nothing. */
export async function GET(request: NextRequest) {
  try {
    const supabase = await createClient();
    const {
      data: { user },
    } = await supabase.auth.getUser();
    if (!user) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });

    const { allowed } = await requireApiRight(user.id, 'people.manage');
    if (!allowed) return NextResponse.json({ error: 'Forbidden' }, { status: 403 });

    const playerId = request.nextUrl.searchParams.get('deletionPlan');
    if (!playerId) return NextResponse.json({ error: 'Missing player ID' }, { status: 400 });

    return NextResponse.json({ plan: await getDeletionPlan(createServiceRoleClient(), playerId) });
  } catch (error) {
    if (error instanceof AdminCheckError) {
      return NextResponse.json({ error: 'Admin check unavailable' }, { status: 503 });
    }
    console.error('Admin players GET error:', error);
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 });
  }
}

export async function DELETE(request: NextRequest) {
  try {
    const supabase = await createClient();

    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();

    if (authError || !user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const { allowed, role } = await requireApiRight(user.id, 'people.manage');
    if (!allowed) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    const body = await request.json();
    const playerIds = Array.isArray(body.playerIds) ? [...new Set<string>(body.playerIds)] : [];
    // One plan was shown for one player: a token never covers a whole selection.
    const token = playerIds.length === 1 && typeof body.token === 'string' ? body.token : undefined;

    if (playerIds.length === 0) {
      return NextResponse.json({ error: 'Missing player IDs' }, { status: 400 });
    }

    const adminDb = createServiceRoleClient();

    if (await touchesProtectedAccount(adminDb, { id: user.id, role }, playerIds)) {
      return NextResponse.json({ error: PROTECTED_MESSAGE }, { status: 403 });
    }

    // Guard: check for demo account
    const { data: profiles } = await adminDb
      .from('profile')
      .select('id, email')
      .in('id', playerIds);

    const demoPlayer = profiles?.find(p => p.email === DEMO_ACCOUNT_EMAIL);
    if (demoPlayer) {
      return NextResponse.json({ error: 'Demo account cannot be deleted' }, { status: 403 });
    }

    const anonymized: string[] = [];
    const pending: string[] = [];
    const blocked: string[] = [];
    let planToConfirm: AccountDeletionPlan | null = null;
    const errors: { id: string; error: string }[] = [];

    for (const playerId of playerIds) {
      try {
        const outcome = await deletePlayer(adminDb, user.id, playerId, token);
        if (outcome.result === 'confirm') {
          blocked.push(playerId);
          planToConfirm = outcome.plan;
        } else {
          ({ anonymized, pending })[outcome.result].push(playerId);
        }
      } catch (err) {
        errors.push({ id: playerId, error: err instanceof Error ? err.message : 'Unknown error' });
      }
    }

    if (errors.length === playerIds.length) {
      return NextResponse.json(
        { error: 'Failed to delete players', details: errors },
        { status: 500 }
      );
    }

    return NextResponse.json({
      success: true,
      anonymizedIds: anonymized,
      pendingIds: pending,
      blockedIds: blocked,
      ...(playerIds.length === 1 && planToConfirm && { plan: planToConfirm }),
      ...(errors.length > 0 && { errors }),
    });
  } catch (error) {
    if (error instanceof AdminCheckError) {
      return NextResponse.json({ error: 'Admin check unavailable' }, { status: 503 });
    }
    console.error('Admin players DELETE error:', error);
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 });
  }
}
