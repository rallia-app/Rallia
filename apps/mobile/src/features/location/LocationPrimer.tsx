/**
 * LocationPrimer - explains device location, then hands off to the OS prompt.
 * One neutral Continue and no skip (Apple 5.1.1(iv)). Granting switches the
 * feeds to the player's current position; the location switch can go back.
 */

import React, { useCallback, useState } from 'react';
import { View, StyleSheet } from 'react-native';
import Animated, { FadeInDown, FadeInUp } from 'react-native-reanimated';
import { LinearGradient } from 'expo-linear-gradient';
import { Ionicons } from '@expo/vector-icons';
import * as Location from 'expo-location';
import { Text, Button } from '@rallia/shared-components';
import { Logger } from '@rallia/shared-services';
import {
  spacingPixels,
  radiusPixels,
  primary,
  neutral,
  shadowsNative,
  hexToRgba,
} from '@rallia/design-system';
import { mediumHaptic } from '@rallia/shared-utils';

import { useLocationMode } from '#/context/LocationModeContext';
import { useThemeStyles, useTranslation } from '#/hooks';
import * as Analytics from '#/services/analytics';

interface LocationPrimerProps {
  source: Analytics.LocationPermissionSource;
  /** Called once the OS prompt resolves, whatever the answer. */
  onDone: (granted: boolean) => void;
}

export function LocationPrimer({ source, onDone }: LocationPrimerProps) {
  const { colors, isDark } = useThemeStyles();
  const { t } = useTranslation();
  const { setLocationMode } = useLocationMode();
  const [isRequesting, setIsRequesting] = useState(false);

  const handleContinue = useCallback(() => {
    if (isRequesting) return;
    setIsRequesting(true);
    void mediumHaptic();

    // Promise chaining rather than try/catch: React Compiler bails on try.
    void Location.requestForegroundPermissionsAsync()
      .then(async ({ granted }) => {
        if (granted) await setLocationMode('current');
        return granted;
      })
      .catch((error: unknown) => {
        Logger.error('Location permission request failed', error as Error);
        return false;
      })
      .then(granted => {
        Analytics.locationPermissionResult({ granted, source });
        setIsRequesting(false);
        onDone(granted);
      });
  }, [isRequesting, setLocationMode, source, onDone]);

  const benefits = [
    {
      icon: 'navigate' as const,
      title: t('locationPrimer.benefits.distance.title'),
      description: t('locationPrimer.benefits.distance.description'),
    },
    {
      icon: 'location' as const,
      title: t('locationPrimer.benefits.courts.title'),
      description: t('locationPrimer.benefits.courts.description'),
    },
    {
      icon: 'map' as const,
      title: t('locationPrimer.benefits.away.title'),
      description: t('locationPrimer.benefits.away.description'),
    },
  ];

  return (
    <View style={styles.container}>
      <View style={styles.inner}>
        <Animated.View entering={FadeInDown.delay(50).springify()} style={styles.headerSection}>
          <LinearGradient
            colors={isDark ? [primary[800], primary[900]] : [primary[50], primary[100]]}
            style={styles.iconContainer}
          >
            <Ionicons
              name="navigate-outline"
              size={36}
              color={isDark ? primary[200] : primary[600]}
            />
          </LinearGradient>

          <Text size="xl" weight="bold" color={colors.foreground} style={styles.title}>
            {t('locationPrimer.title')}
          </Text>
          <Text size="sm" color={colors.textMuted} style={styles.subtitle}>
            {t('locationPrimer.subtitle')}
          </Text>
        </Animated.View>

        <View style={styles.benefitsSection}>
          {benefits.map((benefit, index) => (
            <Animated.View
              key={benefit.icon}
              entering={FadeInDown.delay(150 + index * 80).springify()}
              style={styles.benefitRow}
            >
              <View
                style={[
                  styles.benefitIconContainer,
                  { backgroundColor: isDark ? hexToRgba(neutral[500], 0.18) : neutral[100] },
                ]}
              >
                <Ionicons
                  name={benefit.icon}
                  size={18}
                  color={isDark ? neutral[400] : neutral[500]}
                />
              </View>
              <View style={styles.benefitContent}>
                <Text size="base" weight="semibold" color={colors.foreground}>
                  {benefit.title}
                </Text>
                <Text size="sm" color={colors.textMuted} style={styles.benefitDescription}>
                  {benefit.description}
                </Text>
              </View>
            </Animated.View>
          ))}
        </View>
      </View>

      <Animated.View entering={FadeInUp.delay(400).springify()} style={styles.bottomSection}>
        <Button
          variant="primary"
          onPress={handleContinue}
          loading={isRequesting}
          disabled={isRequesting}
          style={styles.continueButton}
        >
          {t('common.continue')}
        </Button>

        <View style={styles.privacyContainer}>
          <Ionicons
            name="shield-checkmark"
            size={14}
            color={isDark ? primary[400] : primary[600]}
          />
          <Text size="xs" color={colors.textMuted} style={styles.privacyText}>
            {t('locationPrimer.privacyNote')}
          </Text>
        </View>
      </Animated.View>
    </View>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  inner: {
    flex: 1,
    paddingHorizontal: spacingPixels[5],
  },
  headerSection: {
    paddingTop: spacingPixels[8],
    alignItems: 'center',
  },
  iconContainer: {
    width: spacingPixels[16],
    height: spacingPixels[16],
    borderRadius: radiusPixels.full,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: spacingPixels[3],
    ...shadowsNative.md,
    shadowColor: primary[500],
    shadowOpacity: 0.25,
  },
  title: {
    textAlign: 'center',
    marginBottom: spacingPixels[1],
  },
  subtitle: {
    textAlign: 'center',
    lineHeight: 20,
    paddingHorizontal: spacingPixels[2],
    paddingTop: spacingPixels[2],
  },
  benefitsSection: {
    marginTop: spacingPixels[10],
    gap: spacingPixels[6],
  },
  benefitRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  benefitIconContainer: {
    width: spacingPixels[8],
    height: spacingPixels[8],
    borderRadius: radiusPixels.md,
    alignItems: 'center',
    justifyContent: 'center',
    marginRight: spacingPixels[3],
  },
  benefitContent: {
    flex: 1,
  },
  benefitDescription: {
    marginTop: spacingPixels[0.5],
    lineHeight: 16,
  },
  bottomSection: {
    paddingHorizontal: spacingPixels[5],
    paddingTop: spacingPixels[3],
    paddingBottom: spacingPixels[4],
    alignItems: 'center',
  },
  continueButton: {
    width: '100%',
  },
  privacyContainer: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    marginTop: spacingPixels[5],
    paddingHorizontal: spacingPixels[8],
  },
  privacyText: {
    marginLeft: spacingPixels[2],
    textAlign: 'center',
    lineHeight: 18,
    flexShrink: 1,
  },
});

export default LocationPrimer;
