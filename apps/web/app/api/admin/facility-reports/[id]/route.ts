import * as Sentry from '@sentry/nextjs';
import { NextRequest, NextResponse } from 'next/server';

import { FACILITY_REPORT_ACTIONS, type FacilityReportAction } from '@/lib/facility-reports';
import { AdminCheckError, requireApiRole } from '@/lib/supabase/check-admin';
import { createClient, createServiceRoleClient } from '@/lib/supabase/server';

const MAX_NOTES = 2000;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Domain errors raised by resolve_facility_report.
const RPC_ERROR_STATUS: Record<string, number> = {
  INVALID_ACTION: 400,
  REPORT_NOT_FOUND: 404,
  ALREADY_RESOLVED: 409,
  NOT_APPLICABLE: 422,
  NOTHING_TO_APPLY: 422,
};

/**
 * Resolve one facility report: apply the suggestion, mark it fixed by hand, or dismiss it.
 * resolve_facility_report is service-role only; the role gate here is the credential.
 */
export async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  try {
    const { id } = await params;
    const supabase = await createClient();
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser();

    if (authError || !user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 });
    }

    const { allowed } = await requireApiRole(user.id, ['super_admin', 'moderator']);
    if (!allowed) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 });
    }

    if (!UUID_RE.test(id)) {
      return NextResponse.json({ error: 'REPORT_NOT_FOUND' }, { status: 404 });
    }

    const body = (await request.json().catch(() => null)) as {
      action?: unknown;
      notes?: unknown;
    } | null;
    const action = body?.action;
    if (
      typeof action !== 'string' ||
      !FACILITY_REPORT_ACTIONS.includes(action as FacilityReportAction)
    ) {
      return NextResponse.json({ error: 'INVALID_ACTION' }, { status: 400 });
    }
    const notes = typeof body?.notes === 'string' ? body.notes.trim() : '';
    if (notes.length > MAX_NOTES) {
      return NextResponse.json({ error: 'NOTES_TOO_LONG' }, { status: 400 });
    }

    const adminDb = createServiceRoleClient();
    const { data: report, error } = await adminDb.rpc('resolve_facility_report', {
      p_report_id: id,
      p_action: action,
      p_admin_id: user.id,
      p_notes: notes || undefined,
    });

    if (error) {
      const code = Object.keys(RPC_ERROR_STATUS).find(c => error.message?.includes(c));
      if (code) {
        return NextResponse.json({ error: code }, { status: RPC_ERROR_STATUS[code] });
      }
      Sentry.captureException(error);
      console.error('[Admin Facility Reports] resolve failed', error);
      return NextResponse.json({ error: 'Failed to resolve report' }, { status: 500 });
    }

    // Best-effort audit; direct insert because log_admin_action has ambiguous overloads.
    try {
      const closedFacility = action === 'apply' && report?.reason === 'permanently_closed';
      const { error: auditError } = await adminDb.from('admin_audit_log').insert({
        admin_id: user.id,
        action_type: 'update',
        entity_type: 'report',
        entity_id: id,
        new_data: { status: report?.status ?? null, admin_notes: report?.admin_notes ?? null },
        metadata: {
          kind: 'facility_report',
          action,
          reason: report?.reason ?? null,
          facility_id: report?.facility_id ?? null,
          suggested_value: report?.suggested_value ?? null,
        },
        severity: closedFacility ? 'warning' : 'info',
      });
      if (auditError) {
        console.error('[Admin Facility Reports] audit log failed', auditError);
      }
    } catch (logError) {
      console.error('[Admin Facility Reports] audit log threw', logError);
    }

    return NextResponse.json({ report });
  } catch (error) {
    if (error instanceof AdminCheckError) {
      return NextResponse.json({ error: 'Admin check unavailable' }, { status: 503 });
    }
    Sentry.captureException(error);
    console.error('[Admin Facility Reports POST]', error);
    return NextResponse.json({ error: 'Unexpected error' }, { status: 500 });
  }
}
