/**
 * TrackingPermissionStep — Third step of the iOS pre-onboarding wizard.
 *
 * Informational pre-prompt screen that runs before Apple's system ATT
 * (App Tracking Transparency) dialog, explaining what the next system
 * prompt will ask. Per App Review guideline 5.1.1(iv), the only action is
 * "Continue", which always proceeds to the system prompt — there is no
 * button that lets the user bypass or delay it. The user's actual choice
 * happens in Apple's dialog (Allow / Ask App Not to Track).
 *
 * Behavior:
 *   - "Continue" → triggers Apple's system ATT prompt, then flips Meta SDK
 *     advertiser tracking ON for granted, OFF for denied.
 *
 * Android is handled at app launch in `initMeta()` — this step is only
 * rendered on iOS by PreOnboardingScreen.
 */

import React, { useCallback, useEffect, useRef, useState } from 'react';
import { View, StyleSheet, ScrollView } from 'react-native';
import Animated, { FadeInDown, FadeInUp } from 'react-native-reanimated';
import { LinearGradient } from 'expo-linear-gradient';
import { Ionicons } from '@expo/vector-icons';
import { getTrackingPermissionsAsync } from 'expo-tracking-transparency';
import { Text, Button } from '@rallia/shared-components';
import {
  spacingPixels,
  radiusPixels,
  primary,
  neutral,
  shadowsNative,
} from '@rallia/design-system';
import { mediumHaptic } from '@rallia/shared-utils';

import { useThemeStyles, useTranslation } from '#/hooks';
import * as Analytics from '#/services/analytics';
import { requestATTAndConfigureMeta } from '#/lib/meta';

interface TrackingPermissionStepProps {
  /** Called after the user resolves the ATT prompt (granted/denied) or skips. */
  onContinue: (trackingGranted: boolean) => void;
  /** Whether the step is currently active. */
  isActive?: boolean;
}

export function TrackingPermissionStep({
  onContinue,
  isActive = true,
}: TrackingPermissionStepProps) {
  const { colors, isDark } = useThemeStyles();
  const { t } = useTranslation();
  const [isRequesting, setIsRequesting] = useState(false);
  const [isAlreadyAnswered, setIsAlreadyAnswered] = useState(false);

  const hasContinuedRef = useRef(false);

  const continueOnce = useCallback(
    (granted: boolean, skipped: boolean) => {
      if (hasContinuedRef.current) return;
      hasContinuedRef.current = true;
      Analytics.trackingPermissionResult({ granted, skipped, source: 'pre_onboarding' });
      onContinue(granted);
    },
    [onContinue]
  );

  // Apple's ATT prompt is one-shot per install. If the user already answered
  // (granted/denied) on a previous run — common after a reinstall scenario
  // or if iOS Settings has been used to reset Rallia's ATT decision — the
  // system dialog will silently no-op when we call it. Showing the pre-prompt
  // in that case is confusing UX (the "Allow Tracking" button does nothing
  // visible). So we auto-onContinue when status is already determined, and
  // only render the pre-prompt UI when status is 'undetermined'.
  // All steps mount at once: continuing while hidden would end the whole intro.
  useEffect(() => {
    if (!isActive || hasContinuedRef.current) return;
    let cancelled = false;
    getTrackingPermissionsAsync()
      .then(({ status }) => {
        if (cancelled || status === 'undetermined') return; // show pre-prompt as usual
        setIsAlreadyAnswered(true);
        continueOnce(status === 'granted', true);
      })
      .catch(() => {
        // Non-iOS or API unavailable — fall through to render the pre-prompt;
        // the button handler is defensive enough to handle either case.
      });
    return () => {
      cancelled = true;
    };
  }, [isActive, continueOnce]);

  const handleAllowTracking = useCallback(async () => {
    if (isRequesting) return;
    setIsRequesting(true);
    mediumHaptic();
    try {
      const result = await requestATTAndConfigureMeta();
      continueOnce(result === 'granted', false);
    } catch (error) {
      console.error('Failed to request ATT:', error);
      continueOnce(false, false);
    } finally {
      setIsRequesting(false);
    }
  }, [isRequesting, continueOnce]);

  // Nothing to explain while the app moves on: iOS won't ask.
  if (isAlreadyAnswered) return <View style={styles.container} />;

  return (
    <View style={styles.container}>
      <ScrollView
        style={styles.inner}
        contentContainerStyle={styles.innerContent}
        showsVerticalScrollIndicator={false}
      >
        {/* Header Section */}
        <Animated.View entering={FadeInDown.delay(50).springify()} style={styles.headerSection}>
          <LinearGradient
            colors={isDark ? [primary[800], primary[900]] : [primary[50], primary[100]]}
            style={styles.iconContainer}
          >
            <Ionicons
              name="shield-checkmark-outline"
              size={36}
              color={isDark ? primary[200] : primary[600]}
            />
          </LinearGradient>

          <Text size="xl" weight="bold" color={colors.foreground} style={styles.title}>
            {t('preOnboarding.trackingPermission.title')}
          </Text>

          <Text size="sm" color={colors.textMuted} style={styles.subtitle}>
            {t('preOnboarding.trackingPermission.subtitle')}
          </Text>
        </Animated.View>

        {/* Benefits Section */}
        <View style={styles.benefitsSection}>
          {[
            {
              icon: 'sparkles' as const,
              title: t('preOnboarding.trackingPermission.benefits.betterMatches.title'),
              description: t('preOnboarding.trackingPermission.benefits.betterMatches.description'),
            },
            {
              icon: 'trending-up' as const,
              title: t('preOnboarding.trackingPermission.benefits.improveApp.title'),
              description: t('preOnboarding.trackingPermission.benefits.improveApp.description'),
            },
            {
              icon: 'lock-closed' as const,
              title: t('preOnboarding.trackingPermission.benefits.privacy.title'),
              description: t('preOnboarding.trackingPermission.benefits.privacy.description'),
            },
          ].map((benefit, index) => (
            <Animated.View
              key={benefit.icon}
              entering={FadeInDown.delay(150 + index * 80).springify()}
              style={styles.benefitRow}
            >
              <View
                style={[
                  styles.benefitIconContainer,
                  {
                    backgroundColor: isDark ? 'rgba(115, 115, 115, 0.18)' : neutral[100],
                  },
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
      </ScrollView>

      {/* Bottom Section (pinned) */}
      <Animated.View entering={FadeInUp.delay(400).springify()} style={styles.bottomSection}>
        <Button
          variant="primary"
          onPress={handleAllowTracking}
          disabled={isRequesting}
          style={styles.enableButton}
        >
          {isRequesting ? t('common.loading') : t('preOnboarding.trackingPermission.enable')}
        </Button>

        <View style={styles.privacyContainer}>
          <Ionicons
            name="shield-checkmark"
            size={14}
            color={isDark ? primary[400] : primary[600]}
          />
          <Text size="xs" color={colors.textMuted} style={styles.privacyText}>
            {t('preOnboarding.trackingPermission.privacyNote')}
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
  },
  innerContent: {
    paddingHorizontal: spacingPixels[5],
    paddingBottom: spacingPixels[4],
  },

  // Header section
  headerSection: {
    paddingTop: spacingPixels[2],
    alignItems: 'center',
  },
  iconContainer: {
    width: 64,
    height: 64,
    borderRadius: 32,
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

  // Benefits section
  benefitsSection: {
    marginTop: spacingPixels[8],
    gap: spacingPixels[6],
  },
  benefitRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  benefitIconContainer: {
    width: 32,
    height: 32,
    borderRadius: radiusPixels.md,
    alignItems: 'center',
    justifyContent: 'center',
    marginRight: spacingPixels[3],
  },
  benefitContent: {
    flex: 1,
  },
  benefitDescription: {
    marginTop: 2,
    lineHeight: 16,
  },

  // Privacy note
  privacyContainer: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    marginTop: spacingPixels[4],
    paddingHorizontal: spacingPixels[8],
  },
  privacyText: {
    marginLeft: spacingPixels[2],
    textAlign: 'center',
    lineHeight: 18,
    flexShrink: 1,
  },

  // Bottom section (pinned outside scroll)
  bottomSection: {
    paddingHorizontal: spacingPixels[5],
    paddingTop: spacingPixels[3],
    paddingBottom: spacingPixels[4],
    alignItems: 'center',
  },
  enableButton: {
    width: '100%',
  },
});

export default TrackingPermissionStep;
