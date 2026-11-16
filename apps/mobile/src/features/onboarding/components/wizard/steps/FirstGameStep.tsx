/**
 * FirstGameStep - first screen after signup completes: post a first game with
 * the quick game form, or join one instead, or skip. Once the game is posted,
 * the notification primer shows here if the OS permission was never asked.
 */

import React, { useCallback, useEffect, useRef, useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { ScrollView as SheetScrollView } from 'react-native-actions-sheet';
import * as Notifications from 'expo-notifications';
import { Ionicons } from '@expo/vector-icons';
import { Button, Text } from '@rallia/shared-components';
import { base, hexToRgba, radiusPixels, spacingPixels } from '@rallia/design-system';
import { Logger } from '@rallia/shared-services';

import { QuickGameFields } from '#/features/matches/components/quickGame/QuickGameFields';
import {
  useQuickGameForm,
  type QuickGameCreated,
} from '#/features/matches/components/quickGame/useQuickGameForm';
import { NotificationPrimer } from '#/features/notifications/NotificationPrimer';
import { useThemeStyles, useTranslation } from '#/hooks';
import * as Analytics from '#/services/analytics';

import type { FirstGameInfo, Sport } from './SuccessStep';

interface FirstGameStepProps {
  onCreated: (game: FirstGameInfo) => void;
  onJoinInstead: () => void;
  /** False when nothing is joinable, so the button would just close the wizard. */
  canJoinInstead: boolean;
  onLater: () => void;
  selectedSports: Sport[];
  currentSport: Sport | null;
  onSelectInitialSport: (sport: Sport) => void | Promise<void>;
}

export const FirstGameStep: React.FC<FirstGameStepProps> = ({
  onCreated,
  onJoinInstead,
  canJoinInstead,
  onLater,
  selectedSports,
  currentSport,
  onSelectInitialSport,
}) => {
  const { colors } = useThemeStyles();
  const { t } = useTranslation();
  const [pendingGame, setPendingGame] = useState<FirstGameInfo | null>(null);
  const [sportName, setSportName] = useState<string | undefined>(undefined);
  const hasAutoSelected = useRef(false);

  useEffect(() => {
    Analytics.onboardingFirstGameAction({ action: 'shown' });
  }, []);

  // The game's sport defaults to the current one, so pin it to a sport the player picked.
  useEffect(() => {
    if (hasAutoSelected.current || selectedSports.length === 0) return;
    const stillSelected = currentSport && selectedSports.some(s => s.id === currentSport.id);
    void onSelectInitialSport(stillSelected ? currentSport : selectedSports[0]);
    hasAutoSelected.current = true;
  }, [selectedSports, currentSport, onSelectInitialSport]);

  const handleCreated = useCallback(
    async (created: QuickGameCreated) => {
      const game: FirstGameInfo = {
        matchId: created.match.id,
        dateKey: created.dateKey,
        startTime: created.startTime,
        timezone: created.timezone,
      };
      setSportName(created.sportName.toLowerCase());
      const permission = await Notifications.getPermissionsAsync().catch((error: unknown) => {
        Logger.warn('Notification permission check failed', { error });
        return null;
      });
      if (
        permission?.status === Notifications.PermissionStatus.UNDETERMINED &&
        permission.canAskAgain !== false
      ) {
        Analytics.notificationPrimerShown({ source: 'first_game' });
        setPendingGame(game);
        return;
      }
      onCreated(game);
    },
    [onCreated]
  );

  const form = useQuickGameForm({ source: 'onboarding', onCreated: handleCreated });

  const handleJoinInstead = () => {
    Analytics.onboardingFirstGameAction({ action: 'join_instead' });
    onJoinInstead();
  };

  const handleLater = () => {
    Analytics.onboardingFirstGameAction({ action: 'later' });
    onLater();
  };

  if (pendingGame) {
    return (
      <View style={[styles.wrapper, styles.primerWrapper]}>
        <NotificationPrimer
          source="first_game"
          primarySportName={sportName}
          onDone={() => onCreated(pendingGame)}
        />
      </View>
    );
  }

  return (
    <View style={styles.wrapper}>
      <SheetScrollView
        style={styles.scroll}
        contentContainerStyle={styles.content}
        showsVerticalScrollIndicator={false}
      >
        <View style={[styles.iconContainer, { backgroundColor: hexToRgba(colors.primary, 0.15) }]}>
          <Ionicons name="calendar" size={32} color={colors.primary} />
        </View>
        <Text size="xl" weight="bold" color={colors.text} style={styles.title}>
          {t('onboarding.firstGame.title')}
        </Text>
        <Text size="sm" color={colors.textMuted} style={styles.subtitle}>
          {t('onboarding.firstGame.subtitle')}
        </Text>

        <QuickGameFields form={form} />
      </SheetScrollView>

      <View style={[styles.footer, { borderTopColor: colors.border }]}>
        <Button
          variant="primary"
          size="lg"
          fullWidth
          loading={form.submitting}
          disabled={!form.canSubmit}
          onPress={form.submit}
          leftIcon={<Ionicons name="megaphone-outline" size={18} color={base.white} />}
        >
          {t('onboarding.firstGame.submit')}
        </Button>
        {canJoinInstead ? (
          <Button variant="ghost" size="md" fullWidth onPress={handleJoinInstead}>
            {t('onboarding.firstGame.joinInstead')}
          </Button>
        ) : null}
        <Button variant="link" size="sm" onPress={handleLater}>
          {t('onboarding.firstGame.later')}
        </Button>
      </View>
    </View>
  );
};

const styles = StyleSheet.create({
  wrapper: {
    flex: 1,
  },
  primerWrapper: {
    paddingTop: spacingPixels[6],
  },
  scroll: {
    flex: 1,
  },
  content: {
    padding: spacingPixels[4],
    paddingTop: spacingPixels[6],
    paddingBottom: spacingPixels[6],
  },
  iconContainer: {
    width: spacingPixels[16],
    height: spacingPixels[16],
    borderRadius: radiusPixels.full,
    alignItems: 'center',
    justifyContent: 'center',
    alignSelf: 'center',
    marginBottom: spacingPixels[4],
  },
  title: {
    textAlign: 'center',
    marginBottom: spacingPixels[2],
  },
  subtitle: {
    textAlign: 'center',
    lineHeight: 20,
    marginBottom: spacingPixels[6],
  },
  footer: {
    paddingHorizontal: spacingPixels[4],
    paddingTop: spacingPixels[3],
    paddingBottom: spacingPixels[4],
    borderTopWidth: StyleSheet.hairlineWidth,
    alignItems: 'center',
    gap: spacingPixels[1],
  },
});

export default FirstGameStep;
