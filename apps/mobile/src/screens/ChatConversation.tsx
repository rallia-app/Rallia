/**
 * ChatConversation Screen
 * The actual chat view for a conversation
 */

import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { View, StyleSheet, KeyboardAvoidingView, Platform, Alert, Keyboard } from 'react-native';
import { Skeleton, SkeletonChatMessages, useToast } from '@rallia/shared-components';
import { spacingPixels } from '@rallia/design-system';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { useNavigation, useRoute } from '@react-navigation/native';
import type { NativeStackNavigationProp } from '@react-navigation/native-stack';
import type { RouteProp } from '@react-navigation/native';
import {
  getCoverImageUrl,
  getHumanName,
  lightHaptic,
  getProfilePictureUrl,
} from '@rallia/shared-utils';
import {
  useConversation,
  useMessages,
  useSendMessage,
  useMarkMessagesAsRead,
  useToggleReaction,
  useChatRealtime,
  useReactionsRealtime,
  useMatchVotesRealtime,
  useChatAgreement,
  useAgreeToChatRules,
  useEditMessage,
  useToggleMuteConversation,
  useBlockedStatus,
  useBlockedUserIds,
  useFavoriteStatus,
  usePairingScoreContext,
  chatKeys,
  useTournament,
  useTournamentRoundDeadlines,
  useTournamentPhaseAvailability,
  tournamentKeys,
  leagueKeys,
} from '@rallia/shared-hooks';
import { useQueryClient } from '@tanstack/react-query';
import {
  getMessagesReactions,
  getNetworkByConversationId,
  getMatchWithDetails,
  deleteMessage,
  isGroupConversationType,
  hideBlockedMessages,
  hideBlockedReactions,
  isHiddenSender,
  Logger,
  type ReactionSummary,
  type MessageWithSender,
} from '@rallia/shared-services';
import { SheetManager } from 'react-native-actions-sheet';
import { BlockPlayerConfirmation } from '#/components/BlockPlayerConfirmation';
import { PoolRoomBoard } from '#/features/tournaments/components/PoolRoomBoard';

import {
  ChatHeader,
  MessageList,
  MessageInput,
  MatchOrganizerBanner,
  QuickGameBanner,
  ChatActionBanner,
  AnnouncementNotice,
  PoolRoomLockedNotice,
  ChatSearchBar,
  BlockedNotice,
} from '#/features/chat';
import {
  useThemeStyles,
  useAuth,
  useTranslation,
  useNavigateToPlayerProfile,
  useActiveConversation,
  type TranslationKey,
} from '#/hooks';
import { formatTimeOfDay } from '#/utils/dateFormatting';
import { useMatchDetailSheet } from '#/context/MatchDetailSheetContext';
import type { MatchDetailData } from '#/context/MatchDetailSheetContext';
import type { MessageListRef } from '#/features/chat';
import type { RootStackParamList } from '#/navigation/types';
import * as Analytics from '#/services/analytics';

type NavigationProp = NativeStackNavigationProp<RootStackParamList>;
type ChatRouteProp = RouteProp<RootStackParamList, 'ChatConversation'>;

interface NetworkInfo {
  id: string;
  name: string;
  cover_image_url: string | null;
  member_count: number;
  type: 'community' | 'player_group' | string | null;
  /** Null when the network spans every sport. */
  sport_id: string | null;
}

const NOBODY: ReadonlySet<string> = new Set<string>();

export default function ChatConversationScreen() {
  const navigation = useNavigation<NavigationProp>();
  const route = useRoute<ChatRouteProp>();
  const { conversationId, title: routeTitle } = route.params;

  const { colors } = useThemeStyles();
  const { session } = useAuth();
  const toast = useToast();
  const { t, locale } = useTranslation();
  const playerId = session?.user?.id;
  const insets = useSafeAreaInsets();
  const queryClient = useQueryClient();
  const { openSheet: openMatchDetailSheet } = useMatchDetailSheet();

  const [reactions, setReactions] = useState<Map<string, ReactionSummary[]>>(new Map());
  const [networkInfo, setNetworkInfo] = useState<NetworkInfo | null>(null);
  const [derivedMatchTitle, setDerivedMatchTitle] = useState<string | null>(null);

  // Reply state
  const [replyToMessage, setReplyToMessage] = useState<MessageWithSender | null>(null);

  // Search bar state
  const [showSearchBar, setShowSearchBar] = useState(false);
  const [showBlockConfirm, setShowBlockConfirm] = useState(false);
  const [searchQuery, setSearchQuery] = useState('');
  const [highlightedMessageIds, setHighlightedMessageIds] = useState<string[]>([]);
  const [currentHighlightedId, setCurrentHighlightedId] = useState<string | undefined>();
  const [isKeyboardVisible, setIsKeyboardVisible] = useState(false);

  // Ref for MessageList to scroll to messages
  const messageListRef = React.useRef<MessageListRef>(null);

  // Ref to track if agreement modal has been shown (prevents showing twice)
  const agreementModalShownRef = React.useRef(false);

  // Check if user has agreed to chat rules
  const { data: hasAgreed, isLoading: isLoadingAgreement } = useChatAgreement(playerId);
  const agreeToChatRulesMutation = useAgreeToChatRules();

  // Mute mutation
  const { mutate: toggleMuteMutation } = useToggleMuteConversation();

  // Handle agreeing to chat rules
  const handleAgreeToRules = useCallback(() => {
    if (!playerId) return;
    agreeToChatRulesMutation.mutate(playerId);
  }, [playerId, agreeToChatRulesMutation]);

  // Handle declining chat rules - navigate back
  const handleDeclineRules = useCallback(() => {
    navigation.goBack();
  }, [navigation]);

  // Show agreement modal if user hasn't agreed yet (only once)
  useEffect(() => {
    if (!isLoadingAgreement && hasAgreed === false && !agreementModalShownRef.current) {
      agreementModalShownRef.current = true;
      SheetManager.show('chat-agreement', {
        payload: {
          onAgree: handleAgreeToRules,
          onDecline: handleDeclineRules,
        },
      });
    }
    // Reset ref when agreement status changes to true (user agreed)
    if (hasAgreed === true) {
      agreementModalShownRef.current = false;
    }
  }, [hasAgreed, isLoadingAgreement, routeTitle, handleAgreeToRules, handleDeclineRules]);

  // Fetch conversation details
  const { data: conversation, isLoading: isLoadingConversation } = useConversation(conversationId);

  // Get current participant's mute status (needed early for haptic feedback)
  const isMuted = useMemo(() => {
    if (!conversation?.participants || !playerId) return false;
    const currentParticipant = conversation.participants.find(p => p.player_id === playerId);
    return currentParticipant?.is_muted ?? false;
  }, [conversation, playerId]);

  // Fetch messages with infinite scroll
  const {
    data: messagesData,
    isLoading: isLoadingMessages,
    fetchNextPage,
    hasNextPage,
    isFetchingNextPage,
    refetch: refetchMessages,
  } = useMessages(conversationId);

  // Flatten pages into a single array
  const allMessages = useMemo(() => messagesData?.pages.flat() || [], [messagesData]);

  // In a direct chat the history stays readable; everywhere else, what blocked
  // people write is hidden.
  const { data: blockedUserIds, isLoading: isLoadingBlocks } = useBlockedUserIds(playerId);
  const hiddenSenderIds =
    conversation?.conversation_type === 'direct' ? NOBODY : (blockedUserIds ?? NOBODY);
  const isPairingChat = !!conversation?.tournament_match_id || !!conversation?.session_match_id;
  const messages = useMemo(
    () => hideBlockedMessages(allMessages, hiddenSenderIds, isPairingChat),
    [allMessages, hiddenSenderIds, isPairingChat]
  );
  const visibleReactions = useMemo(
    () => hideBlockedReactions(reactions, hiddenSenderIds),
    [reactions, hiddenSenderIds]
  );

  // Mutations
  const sendMessageMutation = useSendMessage();
  const markAsReadMutation = useMarkMessagesAsRead();
  const toggleReactionMutation = useToggleReaction();
  const editMessageMutation = useEditMessage();

  // Real-time subscriptions for messages (including edits and deletes)
  // Includes haptic feedback for incoming messages (respecting mute status)
  useChatRealtime(conversationId, playerId, {
    onNewMessage: message => {
      // Only trigger haptic for messages from other users, and only if not muted
      if (
        message.sender_id !== playerId &&
        !isMuted &&
        !isHiddenSender(message.sender_id, hiddenSenderIds)
      ) {
        lightHaptic();
      }
      // Mark messages as read since user is viewing the conversation
      if (playerId && conversationId) {
        markAsReadMutation.mutate({ conversationId, playerId });
      }
    },
    onMissedMessages: () => {
      if (playerId && conversationId) {
        markAsReadMutation.mutate({ conversationId, playerId });
      }
    },
  });

  // Real-time subscription for reactions
  useReactionsRealtime(conversationId, playerId);

  // Real-time subscription for Match Organizer votes
  useMatchVotesRealtime(conversationId, playerId);

  // Suppress new-message notifications for this conversation while it's open
  useActiveConversation(conversationId);

  // Invalidate messages cache and mark as read when entering the conversation
  // This ensures message statuses (sent → read) are fresh from the server
  useEffect(() => {
    if (conversationId && playerId) {
      queryClient.invalidateQueries({
        queryKey: chatKeys.messages(conversationId),
      });
      markAsReadMutation.mutate({ conversationId, playerId });
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [conversationId, playerId]);

  // Avoid bottom safe area spacer when keyboard is open (removes gap between input and keyboard)
  useEffect(() => {
    const showSub = Keyboard.addListener(
      Platform.OS === 'ios' ? 'keyboardWillShow' : 'keyboardDidShow',
      () => setIsKeyboardVisible(true)
    );
    const hideSub = Keyboard.addListener(
      Platform.OS === 'ios' ? 'keyboardWillHide' : 'keyboardDidHide',
      () => setIsKeyboardVisible(false)
    );
    return () => {
      showSub.remove();
      hideSub.remove();
    };
  }, []);

  // Fetch network info for group chats (for cover image)
  useEffect(() => {
    const fetchNetworkInfo = async () => {
      if (!conversation || !isGroupConversationType(conversation.conversation_type)) {
        setNetworkInfo(null);
        return;
      }

      try {
        const info = await getNetworkByConversationId(conversationId);
        setNetworkInfo(info);
      } catch (error) {
        console.error('Error fetching network info:', error);
      }
    };

    fetchNetworkInfo();
  }, [conversation, conversationId]);

  // Derive match title from match data when routeTitle is absent (e.g. deep links)
  useEffect(() => {
    if (
      conversation?.conversation_type !== 'match' ||
      !conversation.match_id ||
      routeTitle ||
      conversation.title
    ) {
      return;
    }
    getMatchWithDetails(conversation.match_id).then(match => {
      if (!match) return;
      const format = match.format ?? 'singles';
      const formatLabel =
        format === 'doubles' ? t('match.format.doubles') : t('match.format.singles');
      const matchDate = (match as { match_date?: string | null }).match_date;
      const dateStr = matchDate
        ? new Date(matchDate).toLocaleDateString(locale, { month: 'short', day: 'numeric' })
        : '';
      const startTime = (match as { start_time?: string | null }).start_time;
      const timeStr = startTime
        ? (() => {
            const [h, m] = startTime.split(':').map(Number);
            const d = new Date();
            d.setHours(h, m, 0, 0);
            return formatTimeOfDay(d, locale);
          })()
        : '';
      const datePart = [dateStr, timeStr].filter(Boolean).join(', ');
      setDerivedMatchTitle(datePart ? `${formatLabel} - ${datePart}` : formatLabel);
    });
  }, [conversation, routeTitle, t, locale]);

  // Fetch reactions for visible messages
  const fetchReactions = useCallback(async () => {
    if (allMessages.length === 0 || !playerId) return;

    try {
      // Exclude optimistic placeholders — their temp ids aren't real UUIDs and
      // can't have reactions yet (they're replaced by the server row on success).
      const messageIds = allMessages.map(m => m.id).filter(id => !id.startsWith('optimistic-'));

      if (messageIds.length === 0) return;

      const reactionsMap = await getMessagesReactions(messageIds, playerId);
      setReactions(reactionsMap);
    } catch (error) {
      console.error('Error fetching reactions:', error);
    }
  }, [allMessages, playerId]);

  useEffect(() => {
    fetchReactions();
  }, [fetchReactions]);

  // Get conversation info for header
  const headerTitle = useMemo(() => {
    if (routeTitle) return routeTitle;
    if (conversation?.title) return conversation.title;
    if (derivedMatchTitle) return derivedMatchTitle;

    // For direct conversations, show the other participant's name
    if (conversation?.conversation_type === 'direct' && conversation.participants) {
      const otherParticipant = conversation.participants.find(p => p.player_id !== playerId);
      return getHumanName(otherParticipant?.player?.profile, t('common.formerPlayer'));
    }

    return t('chat.title');
  }, [routeTitle, conversation, playerId, t, derivedMatchTitle]);

  const isAnnouncement = conversation?.conversation_type === 'announcement';

  // Pool room: a tournament conversation scoped to one pool. Reading is open
  // to every member; the composer waits for the viewer's gate answer, and the
  // organizer is never locked (scheduling-funnel.md § 4).
  const poolNumber =
    conversation?.conversation_type === 'tournament'
      ? (conversation.tournament_pool_number ?? null)
      : null;
  const poolRoomTournamentId =
    poolNumber != null ? (conversation?.tournament_id ?? undefined) : undefined;
  const { data: poolTournament } = useTournament(poolRoomTournamentId);
  const { data: poolDeadlines = [] } = useTournamentRoundDeadlines(poolRoomTournamentId);
  const poolFunnelEnabled = !!poolTournament?.scheduling_funnel_enabled;
  const { data: poolGateAnswers = [] } = useTournamentPhaseAvailability(
    poolRoomTournamentId,
    'pool',
    0,
    poolFunnelEnabled
  );
  const poolComposerLocked =
    !!poolRoomTournamentId &&
    poolFunnelEnabled &&
    poolTournament?.organizer_id !== playerId &&
    !poolGateAnswers.some(a => a.player_id === playerId);
  const handlePoolGiveAvailability = useCallback(() => {
    if (!poolRoomTournamentId) return;
    void SheetManager.show('tournament-availability-gate', {
      payload: {
        tournamentId: poolRoomTournamentId,
        bracketSide: 'pool',
        roundNumber: 0,
        phaseLabel: t('tournamentDetail.availabilityGate.poolPhase'),
        deadlineAt: poolDeadlines.find(d => d.bracket_side === 'pool')?.deadline_at ?? null,
        minHours: poolTournament?.min_availability_hours ?? null,
      },
    });
  }, [poolRoomTournamentId, poolDeadlines, poolTournament, t]);

  const headerSubtitle = useMemo(() => {
    if (!conversation) return undefined;

    // Announcement rosters are the whole user base and RLS only exposes your
    // own participant row, so a count here would always read "1 participant".
    if (conversation.conversation_type === 'announcement') {
      return t('chat.announcement.subtitle');
    }

    if (
      isGroupConversationType(conversation.conversation_type) ||
      conversation.conversation_type === 'match' ||
      conversation.conversation_type === 'tournament'
    ) {
      const count = networkInfo?.member_count || conversation.participants?.length || 0;
      const participants = t('chat.participants', { count });
      // The pool number stays out of the shared title (it is one string for
      // every reader), so the room names itself here, per locale.
      if (conversation.tournament_pool_number != null) {
        return `${t('chat.poolRoom.subtitle').replace(
          '{n}',
          String(conversation.tournament_pool_number)
        )} · ${participants}`;
      }
      return participants;
    }

    return undefined;
  }, [conversation, networkInfo, t]);

  // Get group avatar (if it's a group conversation linked to a network)
  const headerImage = useMemo(() => {
    // For group chats linked to a network, use network cover image
    if (
      conversation &&
      isGroupConversationType(conversation.conversation_type) &&
      networkInfo?.cover_image_url
    ) {
      return getCoverImageUrl(networkInfo.cover_image_url, {
        width: 400,
        height: 400,
        quality: 75,
      });
    }

    // For simple group chats (no network), use conversation picture_url
    if (
      conversation &&
      isGroupConversationType(conversation.conversation_type) &&
      conversation.picture_url
    ) {
      return getCoverImageUrl(conversation.picture_url, { width: 400, height: 400, quality: 75 });
    }

    // For direct messages, show the other participant's avatar
    if (conversation?.conversation_type === 'direct' && conversation.participants) {
      const otherParticipant = conversation.participants.find(p => p.player_id !== playerId);
      return getProfilePictureUrl(otherParticipant?.player?.profile?.profile_picture_url) || null;
    }

    return null;
  }, [conversation, playerId, networkInfo]);

  // Check if this is a direct (user-to-user) chat
  const isDirectChat = useMemo(() => {
    return conversation?.conversation_type === 'direct';
  }, [conversation]);

  // Participant ids (used by the Match Organizer)
  const participantIds = useMemo(
    () => conversation?.participants?.map(p => p.player_id) ?? [],
    [conversation]
  );

  // Match Organizer is offered in small direct / group chats (2-4 players), and
  // in pairing chats: a tournament round chat (tournament_match_id) or a league
  // session pairing chat (session_match_id).
  // Once a game has been created from the chat (match_id set), it's hidden.
  const canOrganizeMatch = useMemo(() => {
    if (!conversation || !playerId) return false;
    if (conversation.match_id) return false; // a game was already created here
    const isRoundChat = !!conversation.tournament_match_id || !!conversation.session_match_id;
    const type = conversation.conversation_type;
    const isSmallChat = type === 'direct' || type === 'group_chat';
    if (!isRoundChat && !isSmallChat) return false;
    return participantIds.length >= 2 && participantIds.length <= 4;
  }, [conversation, playerId, participantIds]);

  // A community chat has too many members for the Organizer (its engine only
  // offers slots EVERY participant is free for, and its card needs a vote from
  // each of them). The question here is the opposite one anyway: not "when can
  // we all play" but "here is a game, who's in". Hence a separate quick path.
  const canQuickCreateGame = useMemo(() => {
    if (!conversation || !playerId) return false;
    // Wait for the network so the game records which community it came from.
    return conversation.conversation_type === 'community' && !!networkInfo;
  }, [conversation, playerId, networkInfo]);

  const handleQuickCreateGame = useCallback(() => {
    if (!conversationId || !playerId) return;
    lightHaptic();
    Analytics.quickGameOpened({
      conversation_type: conversation?.conversation_type ?? 'unknown',
      member_count: networkInfo?.member_count ?? null,
    });
    SheetManager.show('quick-match-create', {
      payload: {
        conversationId,
        networkId: networkInfo?.id ?? null,
        networkSportId: networkInfo?.sport_id ?? null,
        networkName: networkInfo?.name ?? null,
      },
    });
  }, [conversationId, playerId, conversation, networkInfo]);

  const handleOrganizeMatch = useCallback(() => {
    if (!playerId || !conversationId || participantIds.length < 2) return;
    lightHaptic();
    const conversationType = conversation?.conversation_type ?? 'unknown';
    const isRoundChat = !!conversation?.tournament_match_id || !!conversation?.session_match_id;
    Analytics.matchOrganizerOpened({
      conversation_type: conversationType,
      is_round_chat: isRoundChat,
      participant_count: participantIds.length,
    });
    SheetManager.show('match-organizer-setup', {
      payload: {
        conversationId,
        organizerId: playerId,
        participantIds,
        // Pairing chats force the competition's sport; the sheet resolves it.
        tournamentMatchId: conversation?.tournament_match_id ?? null,
        sessionMatchId: conversation?.session_match_id ?? null,
        conversationType,
        isRoundChat,
      },
    });
  }, [playerId, conversationId, participantIds, conversation]);

  // A pairing chat is where the two players actually talk, so it is also where
  // the score is easiest to reach: when they played without ever creating the
  // game, the result would otherwise wait on the organizer. The verdict is the
  // server's (guards mirrored in lt_pairing_score_context), so the entry point
  // can never offer a submit the write RPC would refuse.
  const { data: scoreContext } = usePairingScoreContext(
    conversation?.tournament_match_id,
    conversation?.session_match_id
  );
  const canEnterScore = !!scoreContext?.can_self_score;

  const handleEnterScore = useCallback(() => {
    if (!scoreContext?.can_self_score) return;
    void lightHaptic();
    const isPickleball = scoreContext.sport_name === 'pickleball';

    if (scoreContext.kind === 'tournament') {
      void SheetManager.show('tournament-record-score', {
        payload: {
          tournamentMatchId: scoreContext.tournament_match_id,
          tournamentId: scoreContext.tournament_id,
          player1RegId: scoreContext.player1_registration_id,
          player2RegId: scoreContext.player2_registration_id,
          player1Name: scoreContext.player1_name,
          player2Name: scoreContext.player2_name,
          isPickleball,
          matchFormat: scoreContext.match_format ?? undefined,
          pointsPerGame: scoreContext.points_per_game,
          isFinal: scoreContext.is_final,
          isPoolMatch: scoreContext.is_pool_match,
          mode: 'participant',
          onSuccess: () => {
            toast.success(t('chat.pairingScore.saved'));
            void queryClient.invalidateQueries({
              queryKey: chatKeys.pairingScoreContext(scoreContext.tournament_match_id, null),
            });
            void queryClient.invalidateQueries({ queryKey: tournamentKeys.all });
          },
        },
      });
      return;
    }

    void SheetManager.show('session-record-score', {
      payload: {
        sessionMatchId: scoreContext.session_match_id,
        sessionId: scoreContext.session_id,
        seasonId: scoreContext.season_id,
        versionWas: scoreContext.version_was,
        teamAName: scoreContext.team_a_name,
        teamBName: scoreContext.team_b_name,
        isPickleball,
        matchFormat: scoreContext.match_format,
        pointsPerGame: scoreContext.points_per_game,
        isDecider: scoreContext.is_decider,
        mode: 'participant',
        onSuccess: () => {
          toast.success(t('chat.pairingScore.saved'));
          void queryClient.invalidateQueries({
            queryKey: chatKeys.pairingScoreContext(null, scoreContext.session_match_id),
          });
          void queryClient.invalidateQueries({ queryKey: leagueKeys.all });
        },
      },
    });
  }, [scoreContext, queryClient, toast, t]);

  // Get the other user's ID for direct chats (used for blocking)
  const otherUserId = useMemo(() => {
    if (!isDirectChat || !conversation?.participants || !playerId) return undefined;
    const otherParticipant = conversation.participants.find(p => p.player_id !== playerId);
    return otherParticipant?.player_id;
  }, [isDirectChat, conversation, playerId]);

  // Get the other user's name for the blocked notice
  const otherUserName = useMemo(() => {
    if (!isDirectChat || !conversation?.participants || !playerId) return t('chat.thisUser');
    const otherParticipant = conversation.participants.find(p => p.player_id !== playerId);
    if (otherParticipant?.player?.profile) {
      const { first_name, last_name } = otherParticipant.player.profile;
      return last_name ? `${first_name} ${last_name}` : first_name || t('chat.thisUser');
    }
    return t('chat.thisUser');
  }, [isDirectChat, conversation, playerId, t]);

  const otherFirstName =
    conversation?.participants?.find(p => p.player_id === otherUserId)?.player?.profile
      ?.first_name || otherUserName;

  // Block status for direct chats
  const {
    isBlocked,
    isToggling: isTogglingBlock,
    blockUser,
    unblockUser,
  } = useBlockedStatus(playerId, otherUserId);
  // Nobody can leave a one-to-one chat: alone in it, the other account is gone.
  const otherParticipant = conversation?.participants?.find(p => p.player_id !== playerId);
  const isFormerPlayer =
    isDirectChat &&
    (otherParticipant
      ? otherParticipant.player?.profile?.account_status === 'deleted'
      : conversation?.participants?.length === 1);
  const closedByBlock = isDirectChat && isBlocked && !isFormerPlayer;
  const isClosed = closedByBlock || isFormerPlayer;

  // Favorite status for direct chats
  const { isFavorite, toggleFavorite } = useFavoriteStatus(playerId, otherUserId);

  const handleBack = useCallback(() => {
    navigation.goBack();
  }, [navigation]);

  const navigateToPlayerProfile = useNavigateToPlayerProfile();
  // Navigate to player profile (direct chat), group info (group chat), or match detail (match chat) when tapping header
  const handleTitlePress = useCallback(async () => {
    lightHaptic();
    if (isDirectChat && otherUserId) {
      navigateToPlayerProfile(otherUserId);
    } else if (conversation?.conversation_type === 'match' && conversation.match_id) {
      try {
        const match = await getMatchWithDetails(conversation.match_id);
        if (match) {
          openMatchDetailSheet(match as MatchDetailData, {
            source: 'chat',
            onMatchRemoved: () => {
              // Optimistically remove this conversation from the cached list
              if (playerId) {
                queryClient.setQueryData(
                  chatKeys.playerConversations(playerId),
                  (old: { id: string }[] | undefined) => old?.filter(c => c.id !== conversationId)
                );
              }
              navigation.goBack();
            },
          });
        }
      } catch (error) {
        console.error('Error fetching match details:', error);
      }
    } else if (conversation?.conversation_type === 'tournament' && conversation.tournament_id) {
      navigation.navigate('TournamentDetail', { tournamentId: conversation.tournament_id });
    } else if (conversation && isGroupConversationType(conversation.conversation_type)) {
      // Network-backed conversations (player_group, community, club) navigate to their detail screen
      // since membership is managed at the network level, not the chat level
      if (networkInfo?.id && networkInfo.type === 'community') {
        navigation.navigate('CommunityDetail', { communityId: networkInfo.id, fromChat: true });
      } else if (
        networkInfo?.id &&
        (networkInfo.type === 'player_group' || networkInfo.type === 'club')
      ) {
        navigation.navigate('GroupDetail', { groupId: networkInfo.id, fromChat: true });
      } else {
        // Manually created group chats (no network) go to GroupChatInfo
        navigation.navigate('GroupChatInfo', { conversationId });
      }
    }
  }, [
    isDirectChat,
    otherUserId,
    conversation,
    conversationId,
    networkInfo,
    navigation,
    navigateToPlayerProfile,
    openMatchDetailSheet,
    playerId,
    queryClient,
  ]);

  // Header menu handlers
  const handleSearchPress = useCallback(() => {
    setShowSearchBar(true);
  }, []);

  const handleToggleMute = useCallback(() => {
    if (!playerId || !conversationId) return;
    toggleMuteMutation({
      conversationId,
      playerId,
      isMuted: !isMuted,
    });
  }, [playerId, conversationId, isMuted, toggleMuteMutation]);

  const handleUnblock = useCallback(async () => {
    try {
      await unblockUser();
    } catch (error) {
      Logger.error('Failed to unblock player', error as Error);
      toast.error(t('alerts.failedToUnblockPlayer'));
    }
  }, [unblockUser, toast, t]);

  const handleToggleBlock = useCallback(() => {
    if (!isDirectChat || !otherUserId) return;
    if (isBlocked) {
      void handleUnblock();
      return;
    }
    // iOS drops a modal opened while the header menu is still closing.
    setTimeout(() => setShowBlockConfirm(true), 300);
  }, [isDirectChat, otherUserId, isBlocked, handleUnblock]);

  const handleConfirmBlock = useCallback(async () => {
    try {
      await blockUser();
      Analytics.playerBlocked();
      setReplyToMessage(null);
    } catch (error) {
      Logger.error('Failed to block player', error as Error);
      toast.error(t('alerts.failedToBlockPlayer'));
    }
    setShowBlockConfirm(false);
  }, [blockUser, toast, t]);

  // Handle toggle favorite
  const handleToggleFavorite = useCallback(async () => {
    if (!isDirectChat || !otherUserId) return;
    try {
      await toggleFavorite();
    } catch (error) {
      console.error('Failed to toggle favorite:', error);
    }
  }, [isDirectChat, otherUserId, toggleFavorite]);

  const handleReport = useCallback(() => {
    if (!isDirectChat || !otherUserId || !playerId) {
      Alert.alert(t('chat.alerts.cannotReport'), t('chat.alerts.cannotReportMessage'));
      return;
    }
    SheetManager.show('report-user', {
      payload: {
        reporterId: playerId,
        reportedId: otherUserId,
        reportedName: headerTitle,
        conversationId,
      },
    });
  }, [isDirectChat, otherUserId, playerId, t, headerTitle, conversationId]);

  const handleClearChat = useCallback(() => {
    if (!playerId) return;

    Alert.alert(t('chat.alerts.clearYourMessages'), t('chat.alerts.clearYourMessagesConfirm'), [
      { text: t('common.cancel'), style: 'cancel' },
      {
        text: t('chat.alerts.clear'),
        style: 'destructive',
        onPress: async () => {
          try {
            const { clearChatForUser } = await import('@rallia/shared-services');
            const deletedCount = await clearChatForUser(conversationId, playerId);
            refetchMessages();
            toast.success(t('chat.alerts.messagesDeleted', { count: deletedCount }));
          } catch (error) {
            console.error('Failed to clear chat:', error);
            toast.error(t('chat.alerts.failedToClear'));
          }
        },
      },
    ]);
  }, [conversationId, playerId, refetchMessages, toast, t]);

  const handleCloseSearch = useCallback(() => {
    setShowSearchBar(false);
    setSearchQuery('');
    setHighlightedMessageIds([]);
    setCurrentHighlightedId(undefined);
  }, []);

  // Handle search query change from ChatSearchBar
  const handleSearchChange = useCallback((query: string, matchedIds: string[]) => {
    setSearchQuery(query);
    setHighlightedMessageIds(matchedIds);
    if (matchedIds.length > 0) {
      setCurrentHighlightedId(matchedIds[0]);
    } else {
      setCurrentHighlightedId(undefined);
    }
  }, []);

  // Handle navigation to a matched message
  const handleNavigateToMatch = useCallback((messageId: string) => {
    setCurrentHighlightedId(messageId);
    // Scroll to the message
    messageListRef.current?.scrollToMessage(messageId);
  }, []);

  const handleSendMessage = useCallback(
    (content: string, replyToMessageId?: string) => {
      if (!playerId || !conversationId) return;

      Analytics.messageSent({
        conversation_type: conversation?.conversation_type ?? 'unknown',
      });

      sendMessageMutation.mutate(
        {
          conversation_id: conversationId,
          sender_id: playerId,
          content,
          reply_to_message_id: replyToMessageId,
        },
        {
          onError: () => {
            // At the bottom, the keyboard covers it.
            toast.error(t('chat.alerts.failedToSend'), { position: 'top' });
          },
        }
      );

      // Clear reply state after sending
      setReplyToMessage(null);
    },
    [playerId, conversationId, sendMessageMutation, conversation?.conversation_type, toast, t]
  );

  const handleReact = useCallback(
    (messageId: string, emoji: string) => {
      if (!playerId || isClosed) return;

      toggleReactionMutation.mutate(
        {
          messageId,
          playerId,
          emoji,
          conversationId,
        },
        {
          onSuccess: () => {
            // Refetch reactions to update the count
            fetchReactions();
          },
        }
      );
    },
    [playerId, isClosed, conversationId, toggleReactionMutation, fetchReactions]
  );

  // Open a player's profile when tapping their avatar in a message
  const handleAvatarPress = useCallback(
    (senderId: string) => {
      lightHaptic();
      navigateToPlayerProfile(senderId);
    },
    [navigateToPlayerProfile]
  );

  // Handle reply to message
  const handleReplyToMessage = useCallback((message: MessageWithSender) => {
    setReplyToMessage(message);
  }, []);

  // Handle cancel reply
  const handleCancelReply = useCallback(() => {
    setReplyToMessage(null);
  }, []);

  // Handle long press on message (show actions sheet)
  const handleLongPressMessage = useCallback(
    (message: MessageWithSender, pageY?: number) => {
      const handleReply = () => {
        setReplyToMessage(message);
      };

      const handleEdit = () => {
        // Show edit message sheet after a brief delay
        setTimeout(() => {
          SheetManager.show('edit-message', {
            payload: {
              message,
              onSave: async (newContent: string) => {
                if (!playerId || !conversationId) return;
                try {
                  await editMessageMutation.mutateAsync({
                    messageId: message.id,
                    senderId: playerId,
                    newContent,
                    conversationId,
                  });
                  refetchMessages();
                } catch (error) {
                  console.error('Error editing message:', error);
                }
              },
              isSaving: editMessageMutation.isPending,
            },
          });
        }, 350);
      };

      const handleDelete = async () => {
        if (!playerId) return;
        try {
          await deleteMessage(message.id, playerId);
          refetchMessages();
        } catch (error) {
          console.error('Error deleting message:', error);
        }
      };

      const handleReact = (emoji: string) => {
        if (!playerId) return;
        toggleReactionMutation.mutate(
          { messageId: message.id, playerId, emoji, conversationId },
          { onSuccess: () => fetchReactions() }
        );
      };

      SheetManager.show('message-actions', {
        payload: {
          message,
          isOwnMessage: message.sender_id === playerId,
          messageY: pageY,
          onReply: handleReply,
          onEdit: handleEdit,
          onDelete: handleDelete,
          onReact: handleReact,
        },
      });
    },
    [
      playerId,
      conversationId,
      editMessageMutation,
      refetchMessages,
      toggleReactionMutation,
      fetchReactions,
    ]
  );

  const handleLoadMore = useCallback(() => {
    if (hasNextPage && !isFetchingNextPage) {
      fetchNextPage();
    }
  }, [hasNextPage, isFetchingNextPage, fetchNextPage]);

  const isLoading = isLoadingConversation || isLoadingMessages;

  // Waiting for the block list avoids showing text that is about to be hidden.
  if ((isLoading && messages.length === 0) || isLoadingBlocks) {
    return (
      <View style={[styles.container, { backgroundColor: colors.background }]}>
        <ChatHeader
          title={headerTitle}
          subtitle={headerSubtitle}
          imageUrl={headerImage}
          avatarSeed={otherUserId}
          onBack={handleBack}
          onTitlePress={handleTitlePress}
          isDirectChat={isDirectChat}
          isFormerPlayer={isFormerPlayer}
          isMuted={isMuted}
          isBlocked={isBlocked}
          isFavorite={isFavorite}
          onSearchPress={handleSearchPress}
          onToggleMute={handleToggleMute}
          onToggleFavorite={handleToggleFavorite}
          onToggleBlock={handleToggleBlock}
          onReport={handleReport}
          onClearChat={handleClearChat}
        />
        <SkeletonChatMessages
          backgroundColor={colors.skeletonBackground}
          highlightColor={colors.skeletonHighlight}
        />
        {/* Input bar placeholder mirroring MessageInput so layout doesn't jump on load */}
        <View style={[styles.inputSkeletonContainer, { borderTopColor: colors.border }]}>
          <Skeleton
            height={44}
            borderRadius={22}
            backgroundColor={colors.skeletonBackground}
            highlightColor={colors.skeletonHighlight}
            style={styles.inputSkeletonField}
          />
          <Skeleton
            width={34}
            height={34}
            circle
            backgroundColor={colors.skeletonBackground}
            highlightColor={colors.skeletonHighlight}
          />
        </View>
      </View>
    );
  }

  return (
    <KeyboardAvoidingView
      style={[styles.container, { backgroundColor: colors.background }]}
      behavior={Platform.OS === 'ios' ? 'padding' : 'height'}
      keyboardVerticalOffset={0}
    >
      <ChatHeader
        title={headerTitle}
        subtitle={headerSubtitle}
        imageUrl={headerImage}
        avatarSeed={otherUserId}
        onBack={handleBack}
        onTitlePress={handleTitlePress}
        isDirectChat={isDirectChat}
        isFormerPlayer={isFormerPlayer}
        isMuted={isMuted}
        isBlocked={isBlocked}
        isFavorite={isFavorite}
        onSearchPress={handleSearchPress}
        onToggleMute={handleToggleMute}
        onToggleFavorite={handleToggleFavorite}
        onToggleBlock={handleToggleBlock}
        onReport={handleReport}
        onClearChat={handleClearChat}
      />

      {/* Search bar - shown when search is activated from menu */}
      {showSearchBar && (
        <ChatSearchBar
          conversationId={conversationId}
          visible={showSearchBar}
          onClose={handleCloseSearch}
          onSearchChange={handleSearchChange}
          onNavigateToMatch={handleNavigateToMatch}
          hiddenSenderIds={hiddenSenderIds}
        />
      )}

      {/* Prominent pinned entry point into the Match Organizer. */}
      {canOrganizeMatch && !isClosed && <MatchOrganizerBanner onPress={handleOrganizeMatch} />}

      {/* Community chats get the quick game instead: post an open game here. */}
      {canQuickCreateGame && <QuickGameBanner onPress={handleQuickCreateGame} />}

      {poolRoomTournamentId && poolNumber != null && (
        <PoolRoomBoard tournamentId={poolRoomTournamentId} poolNumber={poolNumber} />
      )}

      {/* The game already happened but was never created here: record it from
          the chat rather than hunting for the pairing in the event screen. */}
      {canEnterScore && (
        <ChatActionBanner
          icon="trophy"
          title={t('chat.pairingScore.title')}
          subtitle={t('chat.pairingScore.subtitle')}
          onPress={handleEnterScore}
          tone="accent"
          testID="cta-pairing-score"
        />
      )}

      <MessageList
        ref={messageListRef}
        messages={messages}
        currentUserId={playerId || ''}
        onReact={handleReact}
        onLoadMore={handleLoadMore}
        isLoadingMore={isFetchingNextPage}
        hasMore={hasNextPage || false}
        reactions={visibleReactions}
        onReplyToMessage={isClosed ? undefined : handleReplyToMessage}
        onLongPressMessage={isClosed ? undefined : handleLongPressMessage}
        onAvatarPress={handleAvatarPress}
        searchQuery={searchQuery}
        highlightedMessageIds={highlightedMessageIds}
        currentHighlightedId={currentHighlightedId}
      />

      {closedByBlock ? (
        <BlockedNotice
          userName={otherUserName}
          onUnblock={handleUnblock}
          onReport={handleReport}
          isUnblocking={isTogglingBlock}
        />
      ) : isFormerPlayer ? (
        <AnnouncementNotice formerPlayer />
      ) : isAnnouncement ? (
        <AnnouncementNotice />
      ) : poolComposerLocked ? (
        <PoolRoomLockedNotice onGivePress={handlePoolGiveAvailability} />
      ) : (
        <MessageInput
          onSend={handleSendMessage}
          replyToMessage={replyToMessage}
          onCancelReply={handleCancelReply}
          keyboardVisible={isKeyboardVisible}
        />
      )}

      {/* Bottom safe area spacer when keyboard is closed (skip when keyboard open to avoid gap above keyboard) */}
      <View
        style={{
          height: isKeyboardVisible ? 0 : Platform.OS === 'ios' ? 0 : insets.bottom,
        }}
      />

      <BlockPlayerConfirmation
        visible={showBlockConfirm}
        playerName={otherFirstName}
        onClose={() => setShowBlockConfirm(false)}
        onConfirm={() => void handleConfirmBlock()}
        isLoading={isTogglingBlock}
      />
    </KeyboardAvoidingView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
  },
  inputSkeletonContainer: {
    flexDirection: 'row',
    alignItems: 'flex-end',
    gap: spacingPixels[2],
    paddingHorizontal: spacingPixels[4],
    paddingTop: spacingPixels[2],
    paddingBottom: spacingPixels[6],
    borderTopWidth: 1,
  },
  inputSkeletonField: {
    flex: 1,
  },
});
