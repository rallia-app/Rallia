/**
 * ConversationItem Component
 * A single conversation row in the Inbox/Conversations list
 * Includes online status indicator for direct messages and pin/mute status
 */

import React, { memo } from 'react';
import { View, TouchableOpacity, StyleSheet, Image } from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import { Avatar, Text } from '@rallia/shared-components';
import { getCoverImageUrl, getHumanName } from '@rallia/shared-utils';
import { spacingPixels, fontSizePixels, primary, neutral, status } from '@rallia/design-system';
import type { ConversationPreview } from '@rallia/shared-services';
import { getConversationDisplayName } from '@rallia/shared-services';

import { useThemeStyles, useTranslation, type TranslationKey } from '#/hooks';
import { formatTimeOfDay } from '#/utils/dateFormatting';
import { SportIcon } from '#/components/SportIcon';

interface ConversationItemProps {
  conversation: ConversationPreview;
  onPress: () => void;
  onLongPress?: () => void;
  isBlocked?: boolean;
}

// Format time for display
function formatTime(dateString: string | null, locale: string, t: TranslateFn): string {
  if (!dateString) return '';

  const date = new Date(dateString);
  const now = new Date();
  const diffMs = now.getTime() - date.getTime();
  const diffDays = Math.floor(diffMs / (1000 * 60 * 60 * 24));

  if (diffDays === 0) {
    return formatTimeOfDay(date, locale, { hour: '2-digit' });
  } else if (diffDays === 1) {
    return t('chat.yesterday');
  } else if (diffDays < 7) {
    return date.toLocaleDateString(locale, { weekday: 'short' });
  } else {
    return date.toLocaleDateString(locale, { day: '2-digit', month: 'short' });
  }
}

// Format last seen for display (returns a full localized "Last seen ..." string)
function formatLastSeen(
  dateString: string | null | undefined,
  locale: string,
  t: TranslateFn
): string {
  if (!dateString) return '';

  const date = new Date(dateString);
  const now = new Date();
  const diffMs = now.getTime() - date.getTime();
  const diffMinutes = Math.floor(diffMs / (1000 * 60));
  const diffHours = Math.floor(diffMs / (1000 * 60 * 60));
  const diffDays = Math.floor(diffMs / (1000 * 60 * 60 * 24));

  if (diffMinutes < 1) return t('chat.conversation.lastSeenJustNow');
  if (diffMinutes < 60) return t('chat.conversation.lastSeenMinutesAgo', { count: diffMinutes });
  if (diffHours < 24) return t('chat.conversation.lastSeenHoursAgo', { count: diffHours });
  if (diffDays === 1) return t('chat.conversation.lastSeenYesterday');
  if (diffDays < 7) return t('chat.conversation.lastSeenDaysAgo', { count: diffDays });
  return t('chat.conversation.lastSeenOn', {
    date: date.toLocaleDateString(locale, { day: '2-digit', month: 'short' }),
  });
}

// Translation function type that accepts any key (for internal use)
type TranslateFn = (key: string, options?: Record<string, string | number | boolean>) => string;

// Map conversation type to a fallback icon
function getIconForType(type: string): keyof typeof Ionicons.glyphMap {
  switch (type) {
    case 'direct':
      return 'person';
    case 'group_chat':
      return 'people';
    case 'player_group':
      return 'people-circle';
    case 'community':
      return 'earth';
    case 'club':
      return 'business';
    case 'match':
      return 'trophy';
    case 'tournament':
      return 'podium';
    case 'announcement':
      return 'megaphone';
    default:
      return 'people';
  }
}

// Get conversation display info
function getConversationInfo(
  conversation: ConversationPreview,
  t: TranslateFn,
  locale: string
): {
  name: string;
  avatar: string | null;
  iconName: keyof typeof Ionicons.glyphMap;
  sportIconName: string | null;
  isOnline: boolean;
  lastSeen: string | null;
} {
  const name = getConversationDisplayName(conversation, t, locale);

  if (conversation.conversation_type === 'direct' && conversation.other_participant) {
    return {
      name,
      avatar: null,
      iconName: 'person',
      sportIconName: null,
      isOnline: conversation.other_participant.is_online ?? false,
      lastSeen: conversation.other_participant.last_seen_at ?? null,
    };
  }

  if (conversation.conversation_type === 'match') {
    return {
      name,
      avatar:
        getCoverImageUrl(conversation.cover_image_url, { width: 400, height: 400, quality: 75 }) ||
        null,
      iconName: 'trophy',
      sportIconName: conversation.match_info?.sport_name ?? null,
      isOnline: false,
      lastSeen: null,
    };
  }

  if (conversation.conversation_type === 'tournament') {
    return {
      name,
      avatar:
        getCoverImageUrl(conversation.cover_image_url, { width: 400, height: 400, quality: 75 }) ||
        null,
      iconName: 'podium',
      sportIconName: conversation.tournament_info?.sport_name ?? null,
      isOnline: false,
      lastSeen: null,
    };
  }

  return {
    name,
    avatar:
      getCoverImageUrl(conversation.cover_image_url, { width: 400, height: 400, quality: 75 }) ||
      null,
    iconName: getIconForType(conversation.conversation_type),
    sportIconName: null,
    isOnline: false,
    lastSeen: null,
  };
}

/**
 * Localized preview line for messages whose stored `content` is not in the
 * reader's language. Server-posted cards and system notes are written once and
 * read by people in different locales, so the text has to come from the message
 * type + metadata instead. Returns null when there is nothing special to say and
 * the caller should fall back to `content`.
 */
function localizedPreview(
  conversation: ConversationPreview,
  t: (key: TranslationKey) => string
): string | null {
  const meta = conversation.last_message_meta;

  if (meta?.system_note === 'availability_updated') {
    return t('availabilityOverlay.systemNote.updated').replace('{name}', meta.actor_name ?? '');
  }

  if (meta?.system_note === 'custom_option_added') {
    return t('matchOrganizer.custom.systemNote').replace('{name}', meta.actor_name ?? '');
  }

  if (conversation.last_message_type === 'match_organizer') {
    return meta?.no_overlap
      ? t('matchOrganizer.card.noOverlapTitle')
      : t('matchOrganizer.card.previewSuggestions');
  }

  return null;
}

function ConversationItemComponent({
  conversation,
  onPress,
  onLongPress,
  isBlocked = false,
}: ConversationItemProps) {
  const { colors, isDark } = useThemeStyles();
  const { t, locale } = useTranslation();
  // Cast t to TranslateFn for getConversationInfo which uses dynamic keys
  const { name, avatar, iconName, sportIconName, isOnline, lastSeen } = getConversationInfo(
    conversation,
    t as TranslateFn,
    locale
  );
  const hasUnread = conversation.unread_count > 0;
  const isPinned = conversation.is_pinned ?? false;
  const isMuted = conversation.is_muted ?? false;

  // Build preview message
  let previewText = '';
  let isBlockedPreview = false;

  if (isBlocked && conversation.conversation_type === 'direct') {
    // Show blocked message for direct chats where user has blocked the other person
    previewText = t('chat.conversation.blockedUser');
    isBlockedPreview = true;
  } else if (conversation.last_message_meta?.hidden) {
    previewText = t('chat.message.hidden');
  } else if (conversation.last_message_content) {
    // Structured cards and system notes are written server-side, so their stored
    // `content` cannot be in the reader's language. Localize those here from the
    // message type + trimmed metadata; everything else echoes `content`.
    const localized = localizedPreview(conversation, t);
    const body = localized ?? conversation.last_message_content;
    // A system note already names the actor, so the sender prefix would just
    // repeat it ("Rallia: Mathis updated...").
    const skipSenderPrefix = !!conversation.last_message_meta?.system_note;

    if (
      !skipSenderPrefix &&
      conversation.conversation_type !== 'direct' &&
      conversation.last_message_sender_name
    ) {
      previewText = `${conversation.last_message_sender_name}: ${body}`;
    } else {
      previewText = body;
    }
  }

  return (
    <TouchableOpacity
      style={[
        styles.container,
        isPinned && {
          backgroundColor: isDark ? 'rgba(139, 92, 246, 0.08)' : 'rgba(139, 92, 246, 0.05)',
        },
      ]}
      onPress={onPress}
      onLongPress={onLongPress}
      activeOpacity={0.7}
    >
      {/* Avatar with Online Indicator */}
      <View style={styles.avatarContainer}>
        {conversation.conversation_type === 'direct' && conversation.other_participant ? (
          <Avatar
            uri={conversation.other_participant.profile_picture_url}
            name={getHumanName(conversation.other_participant, '')}
            seed={conversation.other_participant.id}
            size={50}
          />
        ) : avatar ? (
          <Image source={{ uri: avatar }} style={styles.avatar} />
        ) : (
          <View style={[styles.avatarPlaceholder, { backgroundColor: primary[100] }]}>
            {sportIconName ? (
              <SportIcon sportName={sportIconName} size={24} color={primary[500]} />
            ) : (
              <Ionicons name={iconName} size={24} color={primary[500]} />
            )}
          </View>
        )}

        {/* Online Status Indicator */}
        {conversation.conversation_type === 'direct' && isOnline && (
          <View style={[styles.onlineIndicatorRing, { backgroundColor: colors.background }]}>
            <View style={styles.onlineIndicatorDot} />
          </View>
        )}
      </View>

      {/* Content */}
      <View style={styles.content}>
        <View style={styles.topRow}>
          <View style={styles.nameRow}>
            {isPinned && (
              <Ionicons name="pin" size={14} color={primary[500]} style={styles.pinIcon} />
            )}
            <Text
              weight={hasUnread ? 'bold' : 'semibold'}
              style={[styles.name, { color: colors.text }]}
              numberOfLines={1}
            >
              {name}
            </Text>
          </View>
          <View style={styles.timeRow}>
            {isMuted && (
              <Ionicons
                name="notifications-off"
                size={14}
                color={neutral[400]}
                style={styles.muteIcon}
              />
            )}
            <Text style={[styles.time, { color: colors.textMuted }]}>
              {formatTime(conversation.last_message_at, locale, t as TranslateFn)}
            </Text>
          </View>
        </View>

        <View style={styles.bottomRow}>
          <Text
            weight={hasUnread ? 'medium' : 'regular'}
            style={[
              styles.preview,
              {
                color: isBlockedPreview
                  ? status.error.DEFAULT
                  : hasUnread
                    ? colors.text
                    : colors.textMuted,
                fontStyle: isBlockedPreview ? 'italic' : 'normal',
              },
            ]}
            numberOfLines={1}
          >
            {previewText ||
              (isOnline
                ? t('chat.conversation.online')
                : lastSeen
                  ? formatLastSeen(lastSeen, locale, t as TranslateFn)
                  : t('chat.conversation.noMessages'))}
          </Text>

          {/* Unread badge */}
          {hasUnread && (
            <View style={[styles.unreadBadge, { backgroundColor: status.error.DEFAULT }]}>
              <Text style={styles.unreadText}>
                {conversation.unread_count > 99 ? '99+' : conversation.unread_count}
              </Text>
            </View>
          )}
        </View>
      </View>
    </TouchableOpacity>
  );
}

export const ConversationItem = memo(ConversationItemComponent);

const styles = StyleSheet.create({
  container: {
    flexDirection: 'row',
    paddingHorizontal: spacingPixels[4],
    paddingVertical: spacingPixels[3],
    alignItems: 'center',
  },
  avatarContainer: {
    marginRight: spacingPixels[3],
    position: 'relative',
  },
  avatar: {
    width: 50,
    height: 50,
    borderRadius: 25,
  },
  avatarPlaceholder: {
    width: 50,
    height: 50,
    borderRadius: 25,
    alignItems: 'center',
    justifyContent: 'center',
  },
  onlineIndicatorRing: {
    position: 'absolute',
    bottom: 0,
    right: 0,
    width: 14,
    height: 14,
    borderRadius: 7,
    alignItems: 'center',
    justifyContent: 'center',
  },
  onlineIndicatorDot: {
    width: 10,
    height: 10,
    borderRadius: 5,
    backgroundColor: '#22C55E',
  },
  content: {
    flex: 1,
  },
  topRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
    marginBottom: 2,
  },
  nameRow: {
    flexDirection: 'row',
    alignItems: 'center',
    flex: 1,
    marginRight: spacingPixels[2],
  },
  pinIcon: {
    marginRight: spacingPixels[1],
  },
  name: {
    fontSize: fontSizePixels.base,
    flex: 1,
  },
  timeRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  muteIcon: {
    marginRight: spacingPixels[1],
  },
  time: {
    fontSize: fontSizePixels.sm,
  },
  bottomRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  preview: {
    fontSize: fontSizePixels.sm,
    flex: 1,
    marginRight: spacingPixels[2],
  },
  unreadBadge: {
    minWidth: 20,
    height: 20,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 5,
  },
  unreadText: {
    color: '#FFFFFF',
    fontSize: 11,
    fontWeight: '700',
    textAlign: 'center',
    lineHeight: 20,
    includeFontPadding: false,
  },
});
