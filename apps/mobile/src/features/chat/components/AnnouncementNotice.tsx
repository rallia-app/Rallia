/**
 * AnnouncementNotice Component
 * Replaces the composer where nobody can write: announcement channels, and
 * one-to-one chats with someone who deleted their account
 */

import React, { memo } from 'react';
import { View, StyleSheet } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Text } from '@rallia/shared-components';
import { spacingPixels, fontSizePixels } from '@rallia/design-system';

import { useThemeStyles, useTranslation } from '#/hooks';

interface AnnouncementNoticeProps {
  formerPlayer?: boolean;
}

function AnnouncementNoticeComponent({ formerPlayer = false }: AnnouncementNoticeProps) {
  const { colors } = useThemeStyles();
  const { t } = useTranslation();

  return (
    <View style={[styles.container, { borderTopColor: colors.border }]}>
      <Ionicons
        name={formerPlayer ? 'person-remove-outline' : 'megaphone-outline'}
        size={16}
        color={colors.textMuted}
      />
      <Text style={[styles.text, { color: colors.textMuted }]}>
        {t(formerPlayer ? 'chat.formerPlayerNotice' : 'chat.announcement.readOnly')}
      </Text>
    </View>
  );
}

export const AnnouncementNotice = memo(AnnouncementNoticeComponent);

const styles = StyleSheet.create({
  container: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: spacingPixels[2],
    paddingHorizontal: spacingPixels[4],
    paddingTop: spacingPixels[4],
    paddingBottom: spacingPixels[6],
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  text: {
    flexShrink: 1,
    fontSize: fontSizePixels.sm,
    textAlign: 'center',
  },
});
