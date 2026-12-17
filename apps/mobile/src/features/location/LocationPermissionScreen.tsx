/**
 * LocationPermissionScreen - the location primer as a navigator modal. No
 * close button and no swipe-to-dismiss: Continue always reaches the OS prompt
 * (Apple 5.1.1(iv)).
 */

import React, { useCallback, useEffect } from 'react';
import { StyleSheet } from 'react-native';
import { SafeAreaView } from 'react-native-safe-area-context';
import { useRoute, type RouteProp } from '@react-navigation/native';

import { useThemeStyles } from '#/hooks';
import { useAppNavigation } from '#/navigation/hooks';
import type { RootStackParamList } from '#/navigation/types';
import * as Analytics from '#/services/analytics';

import { LocationPrimer } from './LocationPrimer';

export function LocationPermissionScreen() {
  const { colors } = useThemeStyles();
  const navigation = useAppNavigation();
  const route = useRoute<RouteProp<RootStackParamList, 'LocationPermission'>>();
  const source = route.params?.source ?? 'games_directory';

  useEffect(() => {
    Analytics.locationPrimerShown({ source });
  }, [source]);

  const handleDone = useCallback(() => {
    if (navigation.canGoBack()) navigation.goBack();
  }, [navigation]);

  return (
    <SafeAreaView
      edges={['top', 'bottom']}
      style={[styles.container, { backgroundColor: colors.background }]}
    >
      <LocationPrimer source={source} onDone={handleDone} />
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
});

export default LocationPermissionScreen;
