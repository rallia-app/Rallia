/**
 * SuspendPlayerSheet
 *
 * The one way an admin suspends a player: reason, duration, optional message
 * and note, and what it changes for their games before confirming.
 */

import React, { useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { SheetManager, type SheetProps } from 'react-native-actions-sheet';
import {
  Button,
  Callout,
  Input,
  SelectableChip,
  Skeleton,
  Text,
  useToast,
} from '@rallia/shared-components';
import { spacingPixels } from '@rallia/design-system';
import { useSuspendPlayers, useSuspensionPreview } from '@rallia/shared-hooks';
import {
  SUSPENSION_DURATIONS,
  SUSPENSION_MESSAGE_MAX,
  SUSPENSION_REASONS,
  suspensionEndsAt,
  type SuspensionDuration,
  type SuspensionReason,
} from '@rallia/shared-services';
import { mediumHaptic } from '@rallia/shared-utils';

import { BaseActionSheet } from '#/components/BaseActionSheet';
import { useThemeStyles, useTranslation } from '#/hooks';

const SHEET_ID = 'suspend-player';

export function SuspendPlayerActionSheet({ payload }: SheetProps<'suspend-player'>) {
  const { colors } = useThemeStyles();
  const { t } = useTranslation();
  const toast = useToast();
  const playerId = payload?.playerId ?? '';

  const [reason, setReason] = useState<SuspensionReason | null>(payload?.reasonCode ?? null);
  const [duration, setDuration] = useState<SuspensionDuration>('day7');
  const [message, setMessage] = useState('');
  const [note, setNote] = useState(payload?.internalNote ?? '');

  const preview = useSuspensionPreview([playerId], playerId !== '');
  const suspend = useSuspendPlayers();

  const close = () => void SheetManager.hide(SHEET_ID);

  const handleConfirm = async () => {
    if (!reason) return;
    mediumHaptic();
    try {
      const [result] = await suspend.mutateAsync({
        playerIds: [playerId],
        reasonCode: reason,
        playerMessage: message,
        internalNote: note,
        endsAt: suspensionEndsAt(duration),
      });
      if (!result?.ok) {
        toast.error(t(`admin.suspension.errors.${result?.error ?? 'generic'}`));
        return;
      }
      await SheetManager.hide(SHEET_ID);
      toast.success(t('admin.suspension.success'));
      payload?.onSuspended?.();
    } catch {
      toast.error(t('admin.suspension.errors.generic'));
    }
  };

  const data = preview.data;
  const competitions = [...(data?.tournaments ?? []), ...(data?.leagues ?? [])];
  const effects = data
    ? [
        data.games_to_cancel === 0 && data.games_to_leave === 0 && t('admin.suspension.noGames'),
        data.games_to_cancel > 0 &&
          t('admin.suspension.gamesToCancel', { count: data.games_to_cancel }),
        data.games_to_leave > 0 &&
          t('admin.suspension.gamesToLeave', { count: data.games_to_leave }),
        competitions.length > 0 &&
          t('admin.suspension.competitions', { names: competitions.join(', ') }),
      ].filter((line): line is string => typeof line === 'string')
    : [];

  return (
    <BaseActionSheet
      title={t('admin.suspension.title', { name: payload?.playerName ?? '' })}
      onClose={close}
      scrollable
      footer={
        <Button
          destructive
          fullWidth
          disabled={!reason}
          loading={suspend.isPending}
          onPress={() => void handleConfirm()}
          testID="suspend-player-confirm"
        >
          {t('admin.suspension.confirm')}
        </Button>
      }
    >
      <View style={styles.sections}>
        <Text size="sm" color={colors.textMuted}>
          {t('admin.suspension.intro')}
        </Text>

        <View style={styles.section}>
          <Text variant="label" color={colors.text}>
            {t('admin.suspension.reasonLabel')}
          </Text>
          <View style={styles.chips}>
            {SUSPENSION_REASONS.map(code => (
              <SelectableChip
                key={code}
                variant="tinted"
                label={t(`admin.moderation.reportType.${code}`)}
                selected={reason === code}
                onPress={() => setReason(code)}
              />
            ))}
          </View>
        </View>

        <View style={styles.section}>
          <Text variant="label" color={colors.text}>
            {t('admin.suspension.durationLabel')}
          </Text>
          <View style={styles.chips}>
            {SUSPENSION_DURATIONS.map(key => (
              <SelectableChip
                key={key}
                variant="tinted"
                label={t(`admin.suspension.durations.${key}`)}
                selected={duration === key}
                onPress={() => setDuration(key)}
              />
            ))}
          </View>
        </View>

        <Input
          label={t('admin.suspension.messageLabel')}
          helperText={t('admin.suspension.messageHelp')}
          value={message}
          onChangeText={setMessage}
          maxLength={SUSPENSION_MESSAGE_MAX}
          multiline
        />
        <Input
          label={t('admin.suspension.noteLabel')}
          helperText={t('admin.suspension.noteHelp')}
          value={note}
          onChangeText={setNote}
          multiline
        />

        {preview.isPending ? (
          <Skeleton height={spacingPixels[12]} />
        ) : (
          <Callout
            tone="warning"
            message={preview.isError ? t('admin.suspension.previewFailed') : effects.join('\n')}
          />
        )}
      </View>
    </BaseActionSheet>
  );
}

const styles = StyleSheet.create({
  sections: { gap: spacingPixels[4] },
  section: { gap: spacingPixels[2] },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: spacingPixels[2] },
});
