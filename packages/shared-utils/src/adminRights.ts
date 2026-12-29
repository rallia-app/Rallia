export type AdminRoleName = 'super_admin' | 'moderator' | 'support' | 'analyst';

/** What each admin role may do. Same list as private.admin_right in the database. */
export const ADMIN_RIGHTS = {
  'people.read': ['super_admin', 'moderator', 'support'],
  'people.manage': ['super_admin', 'moderator'],
  'people.export': ['super_admin'],
  'levels.manage': ['super_admin', 'moderator'],
  'reports.manage': ['super_admin', 'moderator'],
  'communities.read': ['super_admin', 'moderator'],
  'communities.manage': ['super_admin', 'moderator'],
  'feedback.manage': ['super_admin', 'moderator'],
  'activity_log.read': ['super_admin', 'moderator'],
  'alerts.read': ['super_admin', 'moderator', 'support'],
  'map.read': ['super_admin'],
  'broadcasts.read': ['super_admin', 'moderator'],
  'communications.send': ['super_admin', 'moderator'],
  'announcements.send': ['super_admin'],
  'analytics.read': ['super_admin', 'analyst'],
  'campaigns.manage': ['super_admin', 'analyst'],
  'app_statistics.read': ['super_admin', 'moderator', 'support', 'analyst'],
  'clubs.read': ['super_admin', 'moderator', 'support'],
  'clubs.manage': ['super_admin'],
  'courts.manage': ['super_admin'],
  'catalogue.manage': ['super_admin'],
  'contests.manage': ['super_admin'],
  'settings.manage': ['super_admin'],
  'admins.manage': ['super_admin'],
} as const satisfies Record<string, readonly AdminRoleName[]>;

export type AdminRight = keyof typeof ADMIN_RIGHTS;

export function adminCan(role: string | null | undefined, right: AdminRight): boolean {
  return !!role && (ADMIN_RIGHTS[right] as readonly string[]).includes(role);
}

/**
 * The accounts an admin may not suspend, ban or delete: their own, and those of
 * other admins unless they are a super admin.
 */
export function protectedAccounts(
  actor: { id: string; role: string | null },
  targetIds: string[],
  adminIds: string[]
): string[] {
  return targetIds.filter(
    id => id === actor.id || (actor.role !== 'super_admin' && adminIds.includes(id))
  );
}
