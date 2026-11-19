/**
 * QuickMatchCreateSheet
 *
 * The fastest path from "I want to play" to a real, joinable game. Opened from
 * a community chat, where the habit today is to type a message and hope someone
 * answers.
 *
 * It asks only for what a reader cannot guess — day, time, how long, and
 * singles or doubles. Everything else is inferred: the sport
 * from the community (or the player's current one), and the duration and the
 * play style from their sport preferences. The inferred parts are shown as a
 * summary line rather than hidden, so nobody is surprised by what they posted.
 *
 * Place defaults to TBD — who is in usually decides where — but the player's
 * own courts are one tap away, and the strip re-ranks as the day and time
 * change: courts with a free slot AT THE CHOSEN HOUR lead, because that is what
 * "relevant" means once a slot is picked. Their remaining favourites fill in
 * behind, since most park courts have no booking provider at all and a court
 * without bookable inventory is still a fine place to play.
 *
 * The game is public and request-to-join: it goes out to a whole community, so
 * the host still gets the last word on who actually plays. It is recruitment,
 * not consensus. (Consensus among a known set is the Match Organizer's job.)
 *
 * Form state and fields live in quickGame/ (shared with the onboarding
 * first-game step).
 */

import React, { useCallback } from 'react';
import { StyleSheet } from 'react-native';
import { SheetManager, SheetProps } from 'react-native-actions-sheet';
import { Ionicons } from '@expo/vector-icons';
import { Button, Text } from '@rallia/shared-components';
import { spacingPixels, base } from '@rallia/design-system';
import { lightHaptic } from '@rallia/shared-utils';

import { BaseActionSheet } from '#/components/BaseActionSheet';
import { useThemeStyles, useTranslation } from '#/hooks';

import { QuickGameFields } from './quickGame/QuickGameFields';
import { useQuickGameForm } from './quickGame/useQuickGameForm';

const SHEET_ID = 'quick-match-create';

export function QuickMatchCreateActionSheet({ payload }: SheetProps<'quick-match-create'>) {
  const conversationId = payload?.conversationId;
  const networkId = payload?.networkId ?? null;
  const networkSportId = payload?.networkSportId ?? null;
  const networkName = payload?.networkName ?? null;

  const { colors } = useThemeStyles();
  const { t } = useTranslation();

  const handleCreated = useCallback(async () => {
    await SheetManager.hide(SHEET_ID);
  }, []);

  const form = useQuickGameForm({
    source: 'community',
    conversationId,
    networkId,
    networkSportId,
    onCreated: handleCreated,
  });

  const handleClose = useCallback(() => {
    void lightHaptic();
    void SheetManager.hide(SHEET_ID);
  }, []);

  return (
    <BaseActionSheet
      title={t('quickGame.sheet.title')}
      onClose={handleClose}
      flex={false}
      scrollable
      footer={
        <Button
          variant="primary"
          size="lg"
          fullWidth
          loading={form.submitting}
          disabled={!form.canSubmit || !conversationId}
          onPress={form.submit}
          leftIcon={<Ionicons name="megaphone-outline" size={18} color={base.white} />}
        >
          {t('quickGame.sheet.submit')}
        </Button>
      }
    >
      {networkName ? (
        <Text size="sm" color={colors.textMuted} style={styles.intro}>
          {t('quickGame.sheet.intro').replace('{community}', networkName)}
        </Text>
      ) : null}

      <QuickGameFields form={form} />
    </BaseActionSheet>
  );
}

export default QuickMatchCreateActionSheet;

const styles = StyleSheet.create({
  intro: {
    marginBottom: spacingPixels[4],
  },
});
