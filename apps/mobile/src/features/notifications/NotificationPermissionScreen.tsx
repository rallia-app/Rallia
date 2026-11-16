/**
 * NotificationPermissionScreen - the notification primer as a navigator
 * modal, presented by the launch-prompt coordinator. No close button and no
 * swipe-to-dismiss: Continue always reaches the OS prompt (Apple 5.1.1(iv)).
 */

import React, { useCallback, useEffect } from 'react';
import { StyleSheet } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';

import { useSport } from '#/context';
import { useThemeStyles } from '#/hooks';
import { useAppNavigation } from '#/navigation/hooks';
import * as Analytics from '#/services/analytics';

import { NotificationPrimer } from './NotificationPrimer';

export function NotificationPermissionScreen() {
  const { colors } = useThemeStyles();
  const navigation = useAppNavigation();
  const { selectedSport } = useSport();

  useEffect(() => {
    Analytics.notificationPrimerShown({ source: 'launch_prompt' });
  }, []);

  const handleDone = useCallback(() => {
    if (navigation.canGoBack()) navigation.goBack();
  }, [navigation]);

  return (
    <SafeAreaView
      edges={['top', 'bottom']}
      style={[styles.container, { backgroundColor: colors.background }]}
    >
      <NotificationPrimer
        source="launch_prompt"
        onDone={handleDone}
        primarySportName={selectedSport?.name}
      />
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
});

export default NotificationPermissionScreen;
