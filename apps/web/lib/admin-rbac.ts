import type { AdminRole } from '@rallia/shared-hooks';
import { adminCan, type AdminRight } from '@rallia/shared-utils';

/** The right each admin page asks for. The menu and the pages both read it. */
const PAGE_RIGHTS = {
  '/admin/dashboard': 'app_statistics.read',
  '/admin/organizations': 'clubs.read',
  '/admin/organizations/create': 'clubs.manage',
  '/admin/users': 'people.read',
  '/admin/networks': 'communities.manage',
  '/admin/map': 'map.read',
  '/admin/moderation': 'reports.manage',
  '/admin/rating-proofs': 'levels.manage',
  '/admin/bug-reports': 'feedback.manage',
  '/admin/facility-reports': 'reports.manage',
  '/admin/alerts': 'alerts.read',
  '/admin/activity-log': 'activity_log.read',
  '/admin/broadcasts': 'broadcasts.read',
  '/admin/broadcasts/[id]': 'announcements.send',
  '/admin/analytics': 'analytics.read',
  '/admin/referral-contests': 'contests.manage',
  '/admin/settings': 'settings.manage',
} as const satisfies Record<string, AdminRight>;

export type AdminPage = keyof typeof PAGE_RIGHTS;

export function canOpenPage(role: AdminRole | null, page: AdminPage): boolean {
  return adminCan(role, PAGE_RIGHTS[page]);
}

/** The right behind each button that changes something. */
const ACTION_RIGHTS = {
  'organizations:create': 'clubs.manage',
  'organizations:edit': 'clubs.manage',
  'players:suspend': 'people.manage',
  'ratings:clear-ceiling': 'levels.manage',
  'bug-reports:triage': 'feedback.manage',
  'invitations:create': 'admins.manage',
  'broadcasts:send': 'announcements.send',
  'referral-contests:create': 'contests.manage',
} as const satisfies Record<string, AdminRight>;

export function canPerformAction(role: AdminRole, action: keyof typeof ACTION_RIGHTS): boolean {
  return adminCan(role, ACTION_RIGHTS[action]);
}
