/**
 * Says what blocking does before it happens. Used wherever a player can block
 * someone, so the explanation is the same everywhere.
 */

import React from 'react';
import { StyleSheet, View } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Text } from '@rallia/shared-components';
import { spacingPixels } from '@rallia/design-system';

import { ConfirmationModal } from '#/components/ConfirmationModal';
import { useThemeStyles, useTranslation } from '#/hooks';

interface BlockPlayerConfirmationProps {
  visible: boolean;
  /** First name of the person about to be blocked. */
  playerName: string;
  onClose: () => void;
  onConfirm: () => void;
  isLoading?: boolean;
}

const EFFECTS = [
  { icon: 'chatbubble-outline', key: 'chat.blockConfirm.messages' },
  { icon: 'people-outline', key: 'chat.blockConfirm.sharedChats' },
  { icon: 'eye-off-outline', key: 'chat.blockConfirm.games' },
  { icon: 'heart-dislike-outline', key: 'chat.blockConfirm.favorite' },
  { icon: 'calendar-outline', key: 'chat.blockConfirm.planned' },
] as const;

export const BlockPlayerConfirmation: React.FC<BlockPlayerConfirmationProps> = ({
  visible,
  playerName,
  onClose,
  onConfirm,
  isLoading = false,
}) => {
  const { colors } = useThemeStyles();
  const { t } = useTranslation();

  return (
    <ConfirmationModal
      visible={visible}
      onClose={onClose}
      onConfirm={onConfirm}
      title={t('chat.blockConfirm.title', { name: playerName })}
      message={t('chat.blockConfirm.notTold')}
      confirmLabel={t('chat.blockConfirm.confirm')}
      cancelLabel={t('common.cancel')}
      destructive
      isLoading={isLoading}
      confirmTestID="block-confirm"
      cancelTestID="block-cancel"
    >
      <View style={styles.effects}>
        {EFFECTS.map(({ icon, key }) => (
          <View key={key} style={styles.effect}>
            <Ionicons name={icon} size={18} color={colors.textMuted} />
            <Text size="sm" color={colors.text} style={styles.effectText}>
              {t(key)}
            </Text>
          </View>
        ))}
      </View>
    </ConfirmationModal>
  );
};

const styles = StyleSheet.create({
  effects: {
    gap: spacingPixels[3],
    marginBottom: spacingPixels[5],
  },
  effect: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: spacingPixels[3],
  },
  effectText: {
    flex: 1,
  },
});
