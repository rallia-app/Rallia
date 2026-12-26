/**
 * Replaces the composer in a direct chat with someone the viewer blocked. The
 * history above stays readable.
 */

import React, { memo } from 'react';
import { View, StyleSheet } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Button, Text } from '@rallia/shared-components';
import { spacingPixels, fontSizePixels } from '@rallia/design-system';

import { useThemeStyles, useTranslation } from '#/hooks';

interface BlockedNoticeProps {
  userName: string;
  onUnblock: () => void;
  onReport: () => void;
  isUnblocking?: boolean;
}

function BlockedNoticeComponent({
  userName,
  onUnblock,
  onReport,
  isUnblocking = false,
}: BlockedNoticeProps) {
  const { colors, isDark } = useThemeStyles();
  const { t } = useTranslation();

  return (
    <View style={[styles.container, { borderTopColor: colors.border }]}>
      <View style={styles.noticeRow}>
        <Ionicons name="ban-outline" size={16} color={colors.textMuted} />
        <Text style={[styles.text, { color: colors.textMuted }]}>
          {t('chat.blocked.notice', { name: userName })}
        </Text>
      </View>
      <View style={styles.actions}>
        <Button
          variant="outline"
          onPress={onReport}
          isDark={isDark}
          style={styles.action}
          testID="blocked-report"
        >
          {t('chat.blocked.report')}
        </Button>
        <Button
          onPress={onUnblock}
          loading={isUnblocking}
          disabled={isUnblocking}
          isDark={isDark}
          style={styles.action}
          testID="blocked-unblock"
        >
          {t('chat.blocked.unblock')}
        </Button>
      </View>
    </View>
  );
}

export const BlockedNotice = memo(BlockedNoticeComponent);

const styles = StyleSheet.create({
  container: {
    gap: spacingPixels[3],
    paddingHorizontal: spacingPixels[4],
    paddingTop: spacingPixels[3],
    paddingBottom: spacingPixels[6],
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  noticeRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: spacingPixels[2],
  },
  text: {
    fontSize: fontSizePixels.sm,
    textAlign: 'center',
    flexShrink: 1,
  },
  actions: {
    flexDirection: 'row',
    gap: spacingPixels[3],
  },
  action: {
    flex: 1,
  },
});
