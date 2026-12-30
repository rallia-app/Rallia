import { renderReportEmail, type ReportNotice } from './template.ts';

export const TEAM_EMAILS = ['contact@rallia.ca'];
const ATTEMPTS = 3;

export interface Email {
  to: string[];
  subject: string;
  html: string;
}

export interface DeliveryDeps {
  siteUrl: string;
  /** Sends one e-mail; the key makes a second try of the same report harmless. */
  send: (email: Email, idempotencyKey: string) => Promise<{ error: string | null }>;
  emailOfAdmin: (adminId: string) => Promise<string | null>;
  wait: (ms: number) => Promise<void>;
}

export function isReportNotice(value: unknown): value is ReportNotice {
  const v = value as Partial<ReportNotice> | null;
  return (
    typeof v?.reportId === 'string' &&
    typeof v.reportType === 'string' &&
    typeof v.priority === 'string' &&
    (v.adminIds === undefined || Array.isArray(v.adminIds))
  );
}

/** Returns the number of addresses reached. Throws when the e-mail could not be sent. */
export async function deliverReport(report: ReportNotice, deps: DeliveryDeps): Promise<number> {
  let to = TEAM_EMAILS;
  if (report.adminIds) {
    const found = await Promise.all(report.adminIds.map(deps.emailOfAdmin));
    to = found.filter((email): email is string => Boolean(email));
    if (to.length === 0) return 0;
  }

  const email = { to, ...renderReportEmail(report, deps.siteUrl) };
  let lastError = '';
  for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
    const { error } = await deps.send(email, `player-report/${report.reportId}`);
    if (!error) return to.length;
    lastError = error;
    if (attempt < ATTEMPTS) await deps.wait(attempt * 1000);
  }
  throw new Error(lastError);
}
