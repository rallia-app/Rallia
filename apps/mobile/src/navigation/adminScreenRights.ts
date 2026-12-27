import type { AdminRight } from '@rallia/shared-utils';

export const ADMIN_SCREEN_RIGHTS = {
  AdminPanel: 'app_statistics.read',
  AdminDashboard: 'app_statistics.read',
  AdminUsers: 'people.read',
  AdminUserDetail: 'people.read',
  AdminNetworks: 'communities.read',
  AdminNetworkDetail: 'communities.read',
  AdminActivityLog: 'activity_log.read',
  AdminAlerts: 'alerts.read',
  AdminSettings: 'settings.manage',
  AdminModeration: 'reports.manage',
  AdminOnboardingAnalytics: 'app_statistics.read',
  AdminUserAnalytics: 'app_statistics.read',
  AdminMatchAnalytics: 'app_statistics.read',
  AdminEngagementAnalytics: 'app_statistics.read',
  AdminMessagingAnalytics: 'app_statistics.read',
  AdminRatingAnalytics: 'app_statistics.read',
  AdminModerationAnalytics: 'app_statistics.read',
  AdminCommunityAnalytics: 'app_statistics.read',
  AdminSportAnalytics: 'app_statistics.read',
} as const satisfies Record<string, AdminRight>;

export type AdminScreenName = keyof typeof ADMIN_SCREEN_RIGHTS;
