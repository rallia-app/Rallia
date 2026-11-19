/**
 * WelcomeTourModal - first screen after pre-onboarding, plus the Settings
 * "restart tour" entry.
 *
 * Guests get the fork: create an account now (primary) or explore first,
 * which starts the guided tour. Signed-in players get the tour offer.
 * Shown until the welcome or main-navigation tour is marked complete.
 */

import React, { useEffect, useRef, useState } from 'react';
import { View, Modal, StyleSheet, Animated, Platform } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Ionicons } from '@expo/vector-icons';
import { Button, Text } from '@rallia/shared-components';
import { useAuth, useThemeStyles } from '@rallia/shared-hooks';
import { Logger } from '@rallia/shared-services';
import { base, hexToRgba, radiusPixels, shadowsNative, spacingPixels } from '@rallia/design-system';

import { useActionsSheet } from '#/context/ActionsSheetContext';
import { isLaunchPromptActive } from '#/features/launch-prompts/registry';
import { isWeeklyCheckInActive } from '#/features/weekly-checkin/isWizardActive';
import { navigationRef } from '#/navigation/navigationRef';
import { useTour } from '#/context/TourContext';
import { useTranslation } from '#/hooks';
import { WELCOME_TOUR_ENABLED } from '#/hooks/useTourSequence';
import * as Analytics from '#/services/analytics';
import { lightHaptic, mediumHaptic } from '#/utils/haptics';

import { setWelcomeModalVisible } from './welcomeModalState';

type Variant = Analytics.WelcomeScreenVariant;

const isNavigatorModalActive = () => isWeeklyCheckInActive() || isLaunchPromptActive();

/** Re-renders when the focused route changes, so the modal can wait out a navigator modal. */
function useNavigatorModalActive(): boolean {
  const [active, setActive] = useState(isNavigatorModalActive);
  useEffect(() => {
    const update = () => setActive(isNavigatorModalActive());
    const unsubscribe = navigationRef.addListener?.('state', update);
    update();
    return () => {
      if (typeof unsubscribe === 'function') unsubscribe();
    };
  }, []);
  return active;
}

interface WelcomeTourModalProps {
  /** Whether the splash animation is complete */
  splashComplete?: boolean;
  /** Whether permissions have been handled */
  permissionsHandled?: boolean;
}

export const WelcomeTourModal: React.FC<WelcomeTourModalProps> = ({
  splashComplete = true,
  permissionsHandled = true,
}) => {
  const { t } = useTranslation();
  const { colors } = useThemeStyles();
  const { session } = useAuth();
  const isGuest = !session?.user;
  const { openSheet } = useActionsSheet();
  const { startTour, completeTour, isLoading, tourStatus } = useTour();
  const insets = useSafeAreaInsets();
  const navigatorModalActive = useNavigatorModalActive();

  const [visible, setVisible] = useState(false);
  // Stays mounted after closing so iOS can fire onDismiss.
  const [hasShown, setHasShown] = useState(false);
  const [variant, setVariant] = useState<Variant>('welcome');
  const [fadeAnim] = useState(new Animated.Value(0));
  const [slideAnim] = useState(new Animated.Value(50));
  // Runs once the modal is gone, so a sheet never presents over a dismissing modal.
  const afterDismissRef = useRef<(() => void) | null>(null);
  // The tour status the modal last showed for; only a new status shows it again.
  const shownForStatusRef = useRef<typeof tourStatus | null>(null);

  useEffect(() => {
    if (!WELCOME_TOUR_ENABLED) return;
    if (isLoading || !splashComplete || !permissionsHandled) return;
    // Presenting an RN Modal over a navigator modal strands a touch-eating layer.
    if (navigatorModalActive || isNavigatorModalActive()) return;

    // Read the reactive tourStatus snapshot, not the ref-backed isTourCompleted:
    // a dismissal re-triggers this effect before the context's ref syncs.
    if (shownForStatusRef.current === tourStatus) return;
    const welcomeCompleted = tourStatus.welcome === true;
    const mainNavCompleted = tourStatus.main_navigation === true;
    if (welcomeCompleted || mainNavCompleted) return;

    const isReturning = Object.values(tourStatus).some(completed => completed === true);
    const nextVariant: Variant = isGuest ? 'fork' : isReturning ? 'returning' : 'welcome';
    setVariant(nextVariant);
    shownForStatusRef.current = tourStatus;
    setVisible(true);
    setWelcomeModalVisible(true);
    setHasShown(true);
    Analytics.welcomeScreenShown({ variant: nextVariant });

    Animated.parallel([
      Animated.timing(fadeAnim, { toValue: 1, duration: 300, useNativeDriver: true }),
      Animated.timing(slideAnim, { toValue: 0, duration: 300, useNativeDriver: true }),
    ]).start();
  }, [
    isLoading,
    splashComplete,
    permissionsHandled,
    tourStatus,
    isGuest,
    navigatorModalActive,
    fadeAnim,
    slideAnim,
  ]);

  const close = (after: () => void) => {
    Animated.parallel([
      Animated.timing(fadeAnim, { toValue: 0, duration: 200, useNativeDriver: true }),
      Animated.timing(slideAnim, { toValue: 50, duration: 200, useNativeDriver: true }),
    ]).start(() => {
      // iOS reports the dismissal through onDismiss; Android has no such callback.
      if (Platform.OS === 'ios') {
        afterDismissRef.current = after;
      }
      setVisible(false);
      if (Platform.OS !== 'ios') {
        setWelcomeModalVisible(false);
        after();
      }
    });
  };

  const handleModalDismiss = () => {
    setWelcomeModalVisible(false);
    const after = afterDismissRef.current;
    afterDismissRef.current = null;
    after?.();
  };

  const handleCreateAccount = () => {
    void mediumHaptic();
    Analytics.welcomeScreenChoice({ variant, choice: 'create_account' });
    close(() => {
      void completeTour('welcome');
      openSheet();
    });
  };

  const handleStartTour = () => {
    void mediumHaptic();
    Analytics.welcomeScreenChoice({ variant, choice: variant === 'fork' ? 'explore' : 'tour' });
    close(() => {
      void startTour('main_navigation');
    });
  };

  const handleSkipTour = () => {
    void lightHaptic();
    Analytics.welcomeScreenChoice({ variant, choice: 'skip' });
    close(() => {
      completeTour('welcome').catch((error: unknown) =>
        Logger.error('Failed to mark welcome tour complete', error as Error)
      );
    });
  };

  if (!hasShown) {
    return null;
  }

  const isFork = variant === 'fork';
  const title = isFork
    ? t('welcomeFork.title')
    : variant === 'returning'
      ? t('tour.welcome.returnUser.title')
      : t('tour.welcome.title');
  const subtitle = isFork
    ? t('welcomeFork.subtitle')
    : variant === 'returning'
      ? t('tour.welcome.returnUser.subtitle')
      : t('tour.welcome.subtitle');

  return (
    <Modal
      visible={visible}
      transparent
      animationType="none"
      statusBarTranslucent
      onDismiss={handleModalDismiss}
      onRequestClose={handleSkipTour}
    >
      <Animated.View
        style={[styles.overlay, { backgroundColor: hexToRgba(base.black, 0.6), opacity: fadeAnim }]}
      >
        <Animated.View
          style={[
            styles.container,
            {
              backgroundColor: colors.cardBackground,
              transform: [{ translateY: slideAnim }],
              paddingBottom: insets.bottom + spacingPixels[6],
            },
          ]}
        >
          <View
            style={[styles.iconContainer, { backgroundColor: hexToRgba(colors.primary, 0.15) }]}
          >
            <Ionicons name={isFork ? 'people' : 'map-outline'} size={48} color={colors.primary} />
          </View>

          <Text size="2xl" weight="bold" color={colors.text} style={styles.title}>
            {title}
          </Text>
          <Text size="base" color={colors.textMuted} style={styles.subtitle}>
            {subtitle}
          </Text>

          <View style={styles.buttonContainer}>
            {isFork ? (
              <>
                <Button variant="primary" size="lg" fullWidth onPress={handleCreateAccount}>
                  {t('welcomeFork.createAccount')}
                </Button>
                <Button variant="ghost" size="lg" fullWidth onPress={handleStartTour}>
                  {t('welcomeFork.explore')}
                </Button>
              </>
            ) : (
              <>
                <Button variant="primary" size="lg" fullWidth onPress={handleStartTour}>
                  {variant === 'returning'
                    ? t('tour.welcome.returnUser.takeTour')
                    : t('tour.welcome.startTour')}
                </Button>
                <Button variant="ghost" size="lg" fullWidth onPress={handleSkipTour}>
                  {variant === 'returning'
                    ? t('tour.welcome.returnUser.noThanks')
                    : t('tour.welcome.skipTour')}
                </Button>
              </>
            )}
          </View>
        </Animated.View>
      </Animated.View>
    </Modal>
  );
};

const styles = StyleSheet.create({
  overlay: {
    flex: 1,
    justifyContent: 'flex-end',
  },
  container: {
    borderTopLeftRadius: radiusPixels['3xl'],
    borderTopRightRadius: radiusPixels['3xl'],
    padding: spacingPixels[6],
    alignItems: 'center',
    ...shadowsNative.lg,
  },
  iconContainer: {
    width: spacingPixels[20],
    height: spacingPixels[20],
    borderRadius: radiusPixels.full,
    justifyContent: 'center',
    alignItems: 'center',
    marginTop: spacingPixels[3],
    marginBottom: spacingPixels[5],
  },
  title: {
    textAlign: 'center',
    marginBottom: spacingPixels[2],
  },
  subtitle: {
    textAlign: 'center',
    lineHeight: 24,
    marginBottom: spacingPixels[6],
    paddingHorizontal: spacingPixels[4],
  },
  buttonContainer: {
    width: '100%',
    gap: spacingPixels[3],
  },
});

export default WelcomeTourModal;
