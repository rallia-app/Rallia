/** Which right each admin screen asks for, and the screens wrapped with that check. */
import React from 'react';
import { StyleSheet, View } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { useNavigation } from '@react-navigation/native';
import { Button, Skeleton, Text } from '@rallia/shared-components';
import { spacingPixels } from '@rallia/design-system';
import { useAdminStatus, useThemeStyles } from '@rallia/shared-hooks';
import { adminCan } from '@rallia/shared-utils';

import { useTranslation } from '#/hooks';
import AdminActivityLogScreen from '#/screens/AdminActivityLogScreen';
import AdminAlertsScreen from '#/screens/AdminAlertsScreen';
import AdminDashboardScreen from '#/screens/AdminDashboardScreen';
import AdminModerationScreen from '#/screens/AdminModerationScreen';
import AdminNetworkDetailScreen from '#/screens/AdminNetworkDetailScreen';
import AdminNetworksScreen from '#/screens/AdminNetworksScreen';
import AdminPanelScreen from '#/screens/AdminPanelScreen';
import AdminSettingsScreen from '#/screens/AdminSettingsScreen';
import AdminUserDetailScreen from '#/screens/AdminUserDetailScreen';
import AdminUsersScreen from '#/screens/AdminUsersScreen';
import AdminCommunityAnalyticsScreen from '#/screens/admin/AdminCommunityAnalyticsScreen';
import AdminEngagementAnalyticsScreen from '#/screens/admin/AdminEngagementAnalyticsScreen';
import AdminMatchAnalyticsScreen from '#/screens/admin/AdminMatchAnalyticsScreen';
import AdminMessagingAnalyticsScreen from '#/screens/admin/AdminMessagingAnalyticsScreen';
import AdminModerationAnalyticsScreen from '#/screens/admin/AdminModerationAnalyticsScreen';
import AdminOnboardingAnalyticsScreen from '#/screens/admin/AdminOnboardingAnalyticsScreen';
import AdminRatingAnalyticsScreen from '#/screens/admin/AdminRatingAnalyticsScreen';
import AdminSportAnalyticsScreen from '#/screens/admin/AdminSportAnalyticsScreen';
import AdminUserAnalyticsScreen from '#/screens/admin/AdminUserAnalyticsScreen';

import { ADMIN_SCREEN_RIGHTS, type AdminScreenName } from './adminScreenRights';

function withAdminRight(name: AdminScreenName, Screen: React.ComponentType) {
  function GuardedAdminScreen() {
    const { role, loading } = useAdminStatus();
    const { colors } = useThemeStyles();
    const { t } = useTranslation();
    const navigation = useNavigation();

    if (adminCan(role, ADMIN_SCREEN_RIGHTS[name])) return <Screen />;

    return (
      <SafeAreaView
        style={[styles.container, { backgroundColor: colors.background }]}
        edges={['top', 'bottom']}
      >
        {loading ? (
          <Skeleton width="100%" height={spacingPixels[20]} />
        ) : (
          <View style={styles.denied}>
            <Text size="lg" weight="semibold" color={colors.text}>
              {t('admin.errors.accessDenied')}
            </Text>
            <Text size="base" color={colors.textMuted} style={styles.message}>
              {t('admin.errors.noPermission')}
            </Text>
            <Button variant="outline" onPress={() => navigation.goBack()}>
              {t('common.goBack')}
            </Button>
          </View>
        )}
      </SafeAreaView>
    );
  }
  return GuardedAdminScreen;
}

const styles = StyleSheet.create({
  container: { flex: 1, padding: spacingPixels[4] },
  denied: { flex: 1, alignItems: 'center', justifyContent: 'center', gap: spacingPixels[3] },
  message: { textAlign: 'center' },
});

export const adminScreens = {
  AdminPanel: withAdminRight('AdminPanel', AdminPanelScreen),
  AdminDashboard: withAdminRight('AdminDashboard', AdminDashboardScreen),
  AdminUsers: withAdminRight('AdminUsers', AdminUsersScreen),
  AdminUserDetail: withAdminRight('AdminUserDetail', AdminUserDetailScreen),
  AdminNetworks: withAdminRight('AdminNetworks', AdminNetworksScreen),
  AdminNetworkDetail: withAdminRight('AdminNetworkDetail', AdminNetworkDetailScreen),
  AdminActivityLog: withAdminRight('AdminActivityLog', AdminActivityLogScreen),
  AdminAlerts: withAdminRight('AdminAlerts', AdminAlertsScreen),
  AdminSettings: withAdminRight('AdminSettings', AdminSettingsScreen),
  AdminModeration: withAdminRight('AdminModeration', AdminModerationScreen),
  AdminOnboardingAnalytics: withAdminRight(
    'AdminOnboardingAnalytics',
    AdminOnboardingAnalyticsScreen
  ),
  AdminUserAnalytics: withAdminRight('AdminUserAnalytics', AdminUserAnalyticsScreen),
  AdminMatchAnalytics: withAdminRight('AdminMatchAnalytics', AdminMatchAnalyticsScreen),
  AdminEngagementAnalytics: withAdminRight(
    'AdminEngagementAnalytics',
    AdminEngagementAnalyticsScreen
  ),
  AdminMessagingAnalytics: withAdminRight('AdminMessagingAnalytics', AdminMessagingAnalyticsScreen),
  AdminRatingAnalytics: withAdminRight('AdminRatingAnalytics', AdminRatingAnalyticsScreen),
  AdminModerationAnalytics: withAdminRight(
    'AdminModerationAnalytics',
    AdminModerationAnalyticsScreen
  ),
  AdminCommunityAnalytics: withAdminRight('AdminCommunityAnalytics', AdminCommunityAnalyticsScreen),
  AdminSportAnalytics: withAdminRight('AdminSportAnalytics', AdminSportAnalyticsScreen),
} satisfies Record<AdminScreenName, React.ComponentType>;
