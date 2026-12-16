/** Shared shapes for the admin facility-report review queue. */

export const FACILITY_REPORT_STATUSES = [
  'pending',
  'under_review',
  'escalated',
  'action_taken',
  'dismissed',
] as const;

export const OPEN_FACILITY_REPORT_STATUSES = ['pending', 'under_review', 'escalated'] as const;

export const FACILITY_REPORT_ACTIONS = ['apply', 'resolve', 'dismiss'] as const;

export type FacilityReportStatus = (typeof FACILITY_REPORT_STATUSES)[number];
export type FacilityReportAction = (typeof FACILITY_REPORT_ACTIONS)[number];

export interface FacilityReportSuggestion {
  first_come?: boolean | null;
  membership_required?: boolean | null;
  court_count?: number | null;
  address?: string | null;
}

export interface AdminFacilityReport {
  id: string;
  reason: string;
  description: string | null;
  suggested_value: FacilityReportSuggestion | null;
  status: string;
  admin_notes: string | null;
  reviewed_at: string | null;
  created_at: string;
  facility: {
    id: string;
    name: string;
    address: string | null;
    city: string | null;
    is_first_come_first_serve: boolean | null;
    membership_required: boolean | null;
    is_active: boolean | null;
    organization: { slug: string } | null;
  } | null;
  reporter: { id: string; name: string } | null;
}

export function isOpenFacilityReport(report: AdminFacilityReport): boolean {
  return (OPEN_FACILITY_REPORT_STATUSES as readonly string[]).includes(report.status);
}

/** Mirrors resolve_facility_report: which reports the one-step apply supports. */
export function canApplyFacilityReport(report: AdminFacilityReport): boolean {
  if (report.reason === 'permanently_closed') return true;
  if (report.reason !== 'booking_rules') return false;
  const s = report.suggested_value;
  return typeof s?.first_come === 'boolean' || typeof s?.membership_required === 'boolean';
}

export const FACILITY_REPORT_STATUS_VARIANT: Record<
  string,
  'default' | 'secondary' | 'destructive' | 'outline'
> = {
  pending: 'default',
  under_review: 'secondary',
  escalated: 'destructive',
  action_taken: 'outline',
  dismissed: 'outline',
};
