/** The e-mail the team gets for a new report about a player. It names nobody and leaves the text out. */

import { renderCtaButton, renderDetailCard, wrapInLayout } from '../_shared/email-layout.ts';

export interface ReportNotice {
  reportId: string;
  reportType: string;
  priority: string;
  /** Made in the feedback form after a game, not from a chat or a profile. */
  afterGame: boolean;
  photoCount: number;
  /** Set when the report is about an admin: the only people who may be told. */
  adminIds?: string[];
}

const TYPE_LABELS: Record<string, string> = {
  harassment: 'Harassment',
  safety: 'Safety concern',
  cheating: 'Cheating',
  inappropriate_content: 'Inappropriate behaviour',
  spam: 'Spam',
  impersonation: 'Impersonation',
  no_show: 'No-show',
  unsportsmanlike: 'Unsportsmanlike conduct',
  misrepresented_level: 'Misrepresented level',
  other: 'Other',
};
const PRIORITY_LABELS: Record<string, string> = {
  urgent: 'Urgent',
  high: 'High',
  normal: 'Normal',
  low: 'Low',
};

export function renderReportEmail(
  report: ReportNotice,
  siteUrl: string
): { subject: string; html: string } {
  const reason = TYPE_LABELS[report.reportType] ?? 'Other';
  const priority = PRIORITY_LABELS[report.priority] ?? 'Normal';
  const intro = report.adminIds
    ? 'A member of the Rallia team was reported. Only the other admins who handle reports get this e-mail.'
    : 'A player was reported and is waiting for a review.';

  return {
    subject: `Player report: ${reason} (${priority.toLowerCase()} priority)`,
    html: wrapInLayout({
      title: 'New player report',
      siteUrl,
      content:
        `<p style="margin: 0 0 20px 0;">${intro}</p>` +
        renderDetailCard([
          { label: 'Reason', value: reason },
          { label: 'Priority', value: priority },
          {
            label: 'Sent from',
            value: report.afterGame ? 'Feedback after a game' : 'A chat or a profile',
          },
          { label: 'Photos', value: String(Number(report.photoCount) || 0) },
        ]) +
        renderCtaButton('Open the reports', `${siteUrl}/admin/moderation`),
      footerNote: 'Who is involved, the full text and the photos are on the admin page only.',
    }),
  };
}
