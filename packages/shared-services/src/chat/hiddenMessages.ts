/**
 * What a player no longer sees from people they blocked, in shared chats.
 * Mirrors private.hidden_sender_ids and private.is_planning_card.
 */

import type { MessageWithSender, ReactionSummary } from './chatTypes';

/** Posts court bookings and planning notes: never hidden. */
export const RALLIA_PLAYER_ID = 'a11a0000-0000-4000-8000-000000000001';

export function isHiddenSender(senderId: string, blockedIds: ReadonlySet<string>): boolean {
  return senderId !== RALLIA_PLAYER_ID && blockedIds.has(senderId);
}

/**
 * Empties hidden messages and the quotes of them, so their text cannot surface
 * anywhere downstream. In a drawn game's chat, cards of times stay usable.
 */
export function hideBlockedMessages(
  messages: MessageWithSender[],
  blockedIds: ReadonlySet<string>,
  isPairingChat = false
): MessageWithSender[] {
  if (blockedIds.size === 0) return messages;

  return messages.map(message => {
    const isPlanningCard = isPairingChat && message.message_type === 'match_organizer';
    if (isHiddenSender(message.sender_id, blockedIds) && !isPlanningCard) {
      return {
        ...message,
        content: '',
        metadata: null,
        message_type: 'user',
        reply_to: null,
        is_hidden: true,
      };
    }
    const quote = message.reply_to;
    if (quote?.sender_id && isHiddenSender(quote.sender_id, blockedIds)) {
      return {
        ...message,
        reply_to: { ...quote, content: '', sender_name: '', is_hidden: true },
      };
    }
    return message;
  });
}

/** Drops reactions left by blocked people, and their share of each count. */
export function hideBlockedReactions(
  reactions: Map<string, ReactionSummary[]>,
  blockedIds: ReadonlySet<string>
): Map<string, ReactionSummary[]> {
  if (blockedIds.size === 0) return reactions;

  return new Map(
    [...reactions].map(([messageId, summaries]) => [
      messageId,
      summaries
        .map(summary => {
          const players = summary.players.filter(p => !isHiddenSender(p.id, blockedIds));
          return {
            ...summary,
            players,
            count: summary.count - (summary.players.length - players.length),
          };
        })
        .filter(summary => summary.count > 0),
    ])
  );
}
