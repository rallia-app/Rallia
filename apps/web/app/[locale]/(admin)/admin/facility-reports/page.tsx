import type { Metadata } from 'next';
import { getTranslations } from 'next-intl/server';

import {
  AdminFacilityReportsTable,
  FacilityReportsFilters,
} from '@/components/admin-facility-reports-table';
import { Badge } from '@/components/ui/badge';
import { Card, CardContent } from '@/components/ui/card';
import { requireAdminRole } from '@/lib/admin-rbac.server';
import {
  FACILITY_REPORT_STATUSES,
  OPEN_FACILITY_REPORT_STATUSES,
  type AdminFacilityReport,
  type FacilityReportStatus,
  type FacilityReportSuggestion,
} from '@/lib/facility-reports';
import { buildTableQuery } from '@/lib/supabase-table-query';
import { createServiceRoleClient } from '@/lib/supabase/server';
import { parseTableParams } from '@/lib/table-params';

export async function generateMetadata(): Promise<Metadata> {
  const t = await getTranslations('admin.facilityReports');
  return { title: `${t('title')} - Rallia`, description: t('subtitle') };
}

type ReportRow = Omit<AdminFacilityReport, 'reporter' | 'suggested_value'> & {
  suggested_value: unknown;
  reporter: {
    id: string;
    first_name: string | null;
    last_name: string | null;
    display_name: string | null;
  } | null;
};

export default async function AdminFacilityReportsPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  await requireAdminRole(['super_admin', 'moderator']);
  const t = await getTranslations('admin.facilityReports');
  const params = await searchParams;
  const adminDb = createServiceRoleClient();

  const tableParams = parseTableParams(params);
  if (!tableParams.sortBy) {
    tableParams.sortBy = 'created_at';
    tableParams.sortOrder = 'desc';
  }

  const query = adminDb.from('facility_report').select(
    `id, reason, description, suggested_value, status, admin_notes, reviewed_at, created_at,
       facility:facility!facility_report_facility_id_fkey(
         id, name, address, city, is_first_come_first_serve, membership_required, is_active,
         organization:organization!facility_organization_id_fkey(slug)
       ),
       reporter:profile!facility_report_reporter_id_fkey(id, first_name, last_name, display_name)`,
    { count: 'exact' }
  );

  // No status filter means the open queue; 'all' shows everything.
  const statusFilter = tableParams.filters?.status;
  if (statusFilter && (FACILITY_REPORT_STATUSES as readonly string[]).includes(statusFilter)) {
    query.eq('status', statusFilter as FacilityReportStatus);
  } else if (statusFilter !== 'all') {
    query.in('status', [...OPEN_FACILITY_REPORT_STATUSES]);
  }

  let result: Awaited<ReturnType<typeof buildTableQuery<ReportRow>>> | null = null;
  let loadError: string | null = null;

  try {
    result = await buildTableQuery<ReportRow>(query, tableParams, {
      allowedSortFields: ['created_at', 'status'],
      allowedFilterFields: [],
    });
  } catch (error) {
    console.error('Error fetching facility reports:', error);
    loadError = t('loadError');
  }

  const reports: AdminFacilityReport[] = (result?.data ?? []).map(({ reporter, ...row }) => ({
    ...row,
    suggested_value:
      row.suggested_value && typeof row.suggested_value === 'object'
        ? (row.suggested_value as FacilityReportSuggestion)
        : null,
    reporter: reporter
      ? {
          id: reporter.id,
          name:
            [reporter.first_name, reporter.last_name].filter(Boolean).join(' ') ||
            reporter.display_name ||
            reporter.id,
        }
      : null,
  }));

  const countResults = await Promise.all(
    FACILITY_REPORT_STATUSES.map(status =>
      adminDb
        .from('facility_report')
        .select('id', { count: 'exact', head: true })
        .eq('status', status)
    )
  );
  const counts = FACILITY_REPORT_STATUSES.map((status, i) => ({
    status,
    count: countResults[i].count ?? 0,
  }));

  return (
    <div className="flex flex-col w-full gap-6">
      <div>
        <h1 className="text-3xl font-bold">{t('title')}</h1>
        <p className="text-sm text-muted-foreground mt-1">{t('subtitle')}</p>
      </div>

      <div className="flex flex-wrap items-center gap-2">
        {counts.map(({ status, count }) => (
          <Badge key={status} variant="outline" className="text-xs">
            {t(`status.${status}`)}: {count}
          </Badge>
        ))}
      </div>

      <FacilityReportsFilters />

      {loadError ? (
        <Card>
          <CardContent className="py-10 text-center text-muted-foreground">{loadError}</CardContent>
        </Card>
      ) : (
        <AdminFacilityReportsTable
          reports={reports}
          currentPage={result?.page ?? 1}
          totalPages={result?.totalPages ?? 0}
          totalItems={result?.total ?? 0}
          pageSize={result?.pageSize ?? tableParams.pageSize}
          sortBy={tableParams.sortBy ?? undefined}
          sortOrder={tableParams.sortOrder}
        />
      )}
    </div>
  );
}
