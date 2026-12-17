'use client';

import { ArrowRight, Check, Loader2, MapPinOff, Wand2, X } from 'lucide-react';
import { useLocale, useTranslations } from 'next-intl';
import { useState } from 'react';

import {
  DataTable,
  DataTableFilters,
  type ColumnDef,
  type FilterDef,
} from '@/components/data-table';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { Link, useRouter } from '@/i18n/navigation';
import {
  canApplyFacilityReport,
  FACILITY_REPORT_STATUSES,
  FACILITY_REPORT_STATUS_VARIANT,
  isOpenFacilityReport,
  type AdminFacilityReport,
  type FacilityReportAction,
} from '@/lib/facility-reports';

const MAX_NOTES = 2000;

interface AdminFacilityReportsTableProps {
  reports: AdminFacilityReport[];
  currentPage: number;
  totalPages: number;
  totalItems: number;
  pageSize: number;
  sortBy?: string;
  sortOrder?: 'asc' | 'desc';
}

export function AdminFacilityReportsTable(props: AdminFacilityReportsTableProps) {
  const t = useTranslations('admin.facilityReports');
  const locale = useLocale();
  const [pending, setPending] = useState<{
    report: AdminFacilityReport;
    action: FacilityReportAction;
  } | null>(null);

  const formatDate = (value: string) =>
    new Intl.DateTimeFormat(locale, { year: 'numeric', month: 'short', day: 'numeric' }).format(
      new Date(value)
    );

  const columns: ColumnDef<AdminFacilityReport>[] = [
    {
      key: 'facility',
      header: t('table.facility'),
      render: item => <FacilityCell report={item} />,
    },
    {
      key: 'reason',
      header: t('table.reason'),
      render: item => (
        <Badge variant="outline" className="text-xs">
          {t(`reason.${item.reason}`)}
        </Badge>
      ),
    },
    {
      key: 'change',
      header: t('table.change'),
      render: item => <ChangeCell report={item} />,
    },
    {
      key: 'description',
      header: t('table.description'),
      render: item =>
        item.description?.trim() ? (
          <p className="text-sm whitespace-pre-wrap max-w-xs line-clamp-4 m-0">
            {item.description}
          </p>
        ) : (
          <span className="text-muted-foreground">-</span>
        ),
    },
    {
      key: 'reporter',
      header: t('table.reporter'),
      render: item =>
        item.reporter ? (
          <Link href={`/admin/users/${item.reporter.id}`} className="text-primary hover:underline">
            {item.reporter.name}
          </Link>
        ) : (
          <span className="text-muted-foreground">{t('unknownReporter')}</span>
        ),
    },
    {
      key: 'created_at',
      header: t('table.reportedOn'),
      sortable: true,
      render: item => <span className="text-muted-foreground">{formatDate(item.created_at)}</span>,
    },
    {
      key: 'status',
      header: t('table.status'),
      sortable: true,
      render: item => (
        <div className="flex flex-col gap-1 max-w-xs">
          <Badge
            variant={FACILITY_REPORT_STATUS_VARIANT[item.status] ?? 'outline'}
            className="text-xs w-fit"
          >
            {t(`status.${item.status}`)}
          </Badge>
          {item.admin_notes && (
            <p className="text-xs text-muted-foreground m-0 line-clamp-3">{item.admin_notes}</p>
          )}
        </div>
      ),
    },
    {
      key: 'actions',
      header: t('table.actions'),
      render: item =>
        isOpenFacilityReport(item) ? (
          <div className="flex flex-wrap gap-2">
            {canApplyFacilityReport(item) && (
              <Button
                size="sm"
                variant={item.reason === 'permanently_closed' ? 'destructive' : 'default'}
                onClick={() => setPending({ report: item, action: 'apply' })}
              >
                <Wand2 />
                {t('actions.apply')}
              </Button>
            )}
            <Button
              size="sm"
              variant="outline"
              onClick={() => setPending({ report: item, action: 'resolve' })}
            >
              <Check />
              {t('actions.resolve')}
            </Button>
            <Button
              size="sm"
              variant="ghost"
              onClick={() => setPending({ report: item, action: 'dismiss' })}
            >
              <X />
              {t('actions.dismiss')}
            </Button>
          </div>
        ) : (
          <span className="text-muted-foreground">-</span>
        ),
    },
  ];

  return (
    <>
      <DataTable<AdminFacilityReport>
        items={props.reports}
        columns={columns}
        idField="id"
        currentPage={props.currentPage}
        totalPages={props.totalPages}
        totalItems={props.totalItems}
        pageSize={props.pageSize}
        sortBy={props.sortBy}
        sortOrder={props.sortOrder}
        emptyIcon={<MapPinOff className="h-12 w-12 text-muted-foreground/50" />}
        emptyMessage={t('empty')}
        selectable={false}
        paginationNamespace="admin.facilityReports.pagination"
      />

      <FacilityReportActionDialog
        report={pending?.report ?? null}
        action={pending?.action ?? null}
        onClose={() => setPending(null)}
      />
    </>
  );
}

function FacilityCell({ report }: { report: AdminFacilityReport }) {
  const t = useTranslations('admin.facilityReports');
  const facility = report.facility;
  if (!facility) return <span className="text-muted-foreground">{t('unknownFacility')}</span>;

  const location = [facility.address, facility.city].filter(Boolean).join(', ');
  const slug = facility.organization?.slug;

  return (
    <div className="flex flex-col gap-0.5 max-w-xs">
      {slug ? (
        <Link
          href={`/admin/organizations/${slug}/facilities/${facility.id}`}
          className="font-medium text-primary hover:underline"
        >
          {facility.name}
        </Link>
      ) : (
        <span className="font-medium">{facility.name}</span>
      )}
      {location && <span className="text-xs text-muted-foreground">{location}</span>}
      {facility.is_active === false && (
        <Badge variant="secondary" className="text-xs w-fit">
          {t('facilityHidden')}
        </Badge>
      )}
    </div>
  );
}

function ChangeRow({
  label,
  current,
  suggested,
}: {
  label: string;
  current?: string;
  suggested?: string;
}) {
  return (
    <div className="flex flex-wrap items-center gap-1.5 text-sm">
      <span className="text-muted-foreground">{label}</span>
      {current !== undefined && <span>{current}</span>}
      {current !== undefined && suggested !== undefined && (
        <ArrowRight className="h-3.5 w-3.5 text-muted-foreground" />
      )}
      {suggested !== undefined && <span className="font-medium">{suggested}</span>}
    </div>
  );
}

function ChangeCell({ report }: { report: AdminFacilityReport }) {
  const t = useTranslations('admin.facilityReports');
  const facility = report.facility;
  const s = report.suggested_value ?? {};
  const yesNo = (v: boolean | null | undefined) =>
    v === true ? t('change.yes') : v === false ? t('change.no') : t('change.unknown');

  const rows: React.ReactNode[] = [];

  if (report.reason === 'booking_rules') {
    if (typeof s.first_come === 'boolean') {
      rows.push(
        <ChangeRow
          key="first_come"
          label={t('change.firstCome')}
          current={yesNo(facility?.is_first_come_first_serve)}
          suggested={yesNo(s.first_come)}
        />
      );
    }
    if (typeof s.membership_required === 'boolean') {
      rows.push(
        <ChangeRow
          key="membership"
          label={t('change.membership')}
          current={yesNo(facility?.membership_required)}
          suggested={yesNo(s.membership_required)}
        />
      );
    }
  } else if (report.reason === 'permanently_closed') {
    rows.push(
      <ChangeRow key="active" label={t('change.activeNow')} current={yesNo(facility?.is_active)} />
    );
  } else if (report.reason === 'wrong_court_count' && typeof s.court_count === 'number') {
    rows.push(
      <ChangeRow
        key="courts"
        label={t('change.suggestedCourts')}
        suggested={t('change.courtCount', { count: s.court_count })}
      />
    );
  } else if (report.reason === 'wrong_address' && s.address?.trim()) {
    const current = [facility?.address, facility?.city].filter(Boolean).join(', ');
    rows.push(
      <div key="address" className="flex flex-col gap-1 text-sm max-w-xs">
        <span>
          <span className="text-muted-foreground">{t('change.currentAddress')} </span>
          {current || t('change.unknown')}
        </span>
        <span>
          <span className="text-muted-foreground">{t('change.suggestedAddress')} </span>
          <span className="font-medium">{s.address}</span>
        </span>
      </div>
    );
  }

  if (rows.length === 0) return <span className="text-muted-foreground">-</span>;
  return <div className="flex flex-col gap-1">{rows}</div>;
}

function FacilityReportActionDialog({
  report,
  action,
  onClose,
}: {
  report: AdminFacilityReport | null;
  action: FacilityReportAction | null;
  onClose: () => void;
}) {
  const t = useTranslations('admin.facilityReports');
  const router = useRouter();
  const [notes, setNotes] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const open = !!report && !!action;
  const closesFacility = action === 'apply' && report?.reason === 'permanently_closed';

  const handleClose = () => {
    if (submitting) return;
    setNotes('');
    setError(null);
    onClose();
  };

  const handleConfirm = async () => {
    if (!report || !action) return;
    setSubmitting(true);
    setError(null);
    let ok = false;
    try {
      const response = await fetch(`/api/admin/facility-reports/${report.id}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ action, notes }),
      });
      if (response.ok) {
        ok = true;
      } else {
        const body = (await response.json().catch(() => null)) as { error?: string } | null;
        const code = body?.error;
        setError(code && ERROR_KEYS.has(code) ? t(`errors.${code}`) : t('errors.generic'));
      }
    } catch {
      setError(t('errors.generic'));
    }
    setSubmitting(false);
    if (ok) {
      setNotes('');
      onClose();
      router.refresh();
    }
  };

  const titleKey =
    action === 'apply'
      ? closesFacility
        ? 'dialog.closeTitle'
        : 'dialog.applyTitle'
      : action === 'resolve'
        ? 'dialog.resolveTitle'
        : 'dialog.dismissTitle';
  const descriptionKey =
    action === 'apply'
      ? closesFacility
        ? 'dialog.closeDescription'
        : 'dialog.applyDescription'
      : action === 'resolve'
        ? 'dialog.resolveDescription'
        : 'dialog.dismissDescription';
  const confirmKey =
    action === 'apply'
      ? closesFacility
        ? 'dialog.closeConfirm'
        : 'actions.apply'
      : action === 'resolve'
        ? 'actions.resolve'
        : 'actions.dismiss';

  return (
    <Dialog open={open} onOpenChange={v => !v && handleClose()}>
      <DialogContent className="sm:max-w-lg">
        <DialogHeader>
          <DialogTitle>{t(titleKey)}</DialogTitle>
          <DialogDescription>
            {t(descriptionKey, { facility: report?.facility?.name ?? t('unknownFacility') })}
          </DialogDescription>
        </DialogHeader>

        <div className="space-y-1.5">
          <Label htmlFor="facility-report-notes">{t('dialog.notesLabel')}</Label>
          <Textarea
            id="facility-report-notes"
            value={notes}
            onChange={e => setNotes(e.target.value)}
            placeholder={t('dialog.notesPlaceholder')}
            rows={3}
            maxLength={MAX_NOTES}
          />
        </div>

        {error && <p className="text-sm text-destructive m-0">{error}</p>}

        <DialogFooter>
          <Button variant="outline" onClick={handleClose} disabled={submitting}>
            {t('dialog.cancel')}
          </Button>
          <Button
            variant={closesFacility ? 'destructive' : 'default'}
            onClick={() => void handleConfirm()}
            disabled={submitting}
          >
            {submitting && <Loader2 className="animate-spin" />}
            {t(confirmKey)}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

const ERROR_KEYS = new Set([
  'ALREADY_RESOLVED',
  'REPORT_NOT_FOUND',
  'NOT_APPLICABLE',
  'NOTHING_TO_APPLY',
  'NOTES_TOO_LONG',
]);

export function FacilityReportsFilters() {
  const t = useTranslations('admin.facilityReports');

  const filters: FilterDef[] = [
    {
      key: 'filter[status]',
      type: 'select',
      placeholder: t('filters.open'),
      options: [
        { value: 'all', label: t('filters.all') },
        ...FACILITY_REPORT_STATUSES.map(s => ({ value: s, label: t(`status.${s}`) })),
      ],
    },
  ];

  return <DataTableFilters filters={filters} clearLabel={t('filters.clearFilters')} />;
}
