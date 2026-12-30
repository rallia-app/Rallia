import { assert, assertEquals, assertRejects } from 'jsr:@std/assert@1';

import {
  deliverReport,
  type DeliveryDeps,
  type Email,
  isReportNotice,
  TEAM_EMAILS,
} from '../send-report-notification/delivery.ts';
import { renderReportEmail, type ReportNotice } from '../send-report-notification/template.ts';

const report: ReportNotice = {
  reportId: 'r1',
  reportType: 'safety',
  priority: 'high',
  afterGame: true,
  photoCount: 0,
};
const SITE = 'https://www.rallia.app';

function mailbox(errors: string[] = []) {
  const sent: Array<{ email: Email; key: string }> = [];
  const deps: DeliveryDeps = {
    siteUrl: SITE,
    send: (email, key) => {
      sent.push({ email, key });
      return Promise.resolve({ error: errors.shift() ?? null });
    },
    emailOfAdmin: id => Promise.resolve(id === 'gone' ? null : `${id}@example.test`),
    wait: () => Promise.resolve(),
  };
  return { sent, deps };
}

Deno.test('a report goes to the team address', async () => {
  const { sent, deps } = mailbox();
  assertEquals(await deliverReport(report, deps), 1);
  assertEquals(
    sent.map(s => s.email.to),
    [TEAM_EMAILS]
  );
});

Deno.test('a report about an admin goes to the other admins only', async () => {
  const { sent, deps } = mailbox();
  assertEquals(await deliverReport({ ...report, adminIds: ['a', 'b', 'gone'] }, deps), 2);
  assertEquals(
    sent.map(s => s.email.to),
    [['a@example.test', 'b@example.test']]
  );
});

Deno.test('without any other admin, nothing is sent, not even to the team address', async () => {
  const { sent, deps } = mailbox();
  assertEquals(await deliverReport({ ...report, adminIds: ['gone'] }, deps), 0);
  assertEquals(await deliverReport({ ...report, adminIds: [] }, deps), 0);
  assertEquals(sent.length, 0);
});

Deno.test('a busy mail service is tried again with the same key', async () => {
  const { sent, deps } = mailbox(['rate limit', 'rate limit']);
  assertEquals(await deliverReport(report, deps), 1);
  assertEquals(
    sent.map(s => s.key),
    ['player-report/r1', 'player-report/r1', 'player-report/r1']
  );
});

Deno.test('a mail service that stays down is reported', async () => {
  const { sent, deps } = mailbox(['down', 'down', 'down', 'down']);
  await assertRejects(() => deliverReport(report, deps), Error, 'down');
  assertEquals(sent.length, 3);
});

Deno.test('the e-mail says the reason and where it came from, and opens the admin page', () => {
  const { subject, html } = renderReportEmail({ ...report, photoCount: 2 }, SITE);
  assertEquals(subject, 'Player report: Safety concern (high priority)');
  for (const part of ['Safety concern', 'Feedback after a game', '>2<', `${SITE}/admin/moderation`])
    assert(html.includes(part), part);
  assert(
    renderReportEmail({ ...report, afterGame: false }, SITE).html.includes('A chat or a profile')
  );
});

Deno.test('an unknown reason never puts raw text in the e-mail', () => {
  const { subject, html } = renderReportEmail(
    { ...report, reportType: '<b>x</b>', priority: '<i>' },
    SITE
  );
  assertEquals(subject, 'Player report: Other (normal priority)');
  assert(!html.includes('<b>x</b>'));
});

Deno.test('a request without a report is refused', () => {
  assert(isReportNotice(report));
  for (const bad of [null, {}, 'x', { ...report, reportId: 1 }, { ...report, adminIds: 'a' }])
    assert(!isReportNotice(bad));
});
