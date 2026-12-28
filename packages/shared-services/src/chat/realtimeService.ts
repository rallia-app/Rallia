/**
 * Realtime Service
 * Real-time subscriptions for messages and conversations
 */

import { REALTIME_SUBSCRIBE_STATES } from '@supabase/supabase-js';
import type { RealtimeChannel } from '@supabase/supabase-js';

import { supabase } from '../supabase';

import type { Message } from './chatTypes';

// ============================================================================
// MESSAGE SUBSCRIPTIONS
// ============================================================================

/**
 * Callback types for message events
 */
export type MessageEventCallback = {
  /** The channel is live: on the first connection, then after every reconnection. */
  onSubscribed?: () => void;
  onInsert?: (message: Message) => void;
  onUpdate?: (message: Message) => void;
  onDelete?: (messageId: string) => void;
};

/**
 * Body delivered by realtime.broadcast_changes() (see the 20260526
 * chat_broadcast_from_database migration). The DB trigger sends the row under
 * `record`, and the pre-image under `old_record` for UPDATE/DELETE.
 */
type BroadcastBody<TRecord> = {
  operation?: string;
  table?: string;
  schema?: string;
  record?: TRecord;
  old_record?: TRecord;
};

// Pending trailing-edge timers per channel, cleared by unsubscribeFromChannel.
const channelCleanups = new WeakMap<RealtimeChannel, () => void>();

/**
 * Join a private channel only after the Realtime socket carries the current
 * auth token. Private channels are authorized via RLS on realtime.messages;
 * joining while the session is still hydrating sends the anon key, the policy
 * denies, and realtime-js then rejoins forever. Deferring subscribe() until
 * setAuth() settles removes that race, and any Unauthorized that remains means
 * the viewer isn't a conversation participant: one fresh-token retry, then
 * leave the channel instead of retrying into the Realtime error logs.
 */
function subscribePrivate(channel: RealtimeChannel, onSubscribed?: () => void): RealtimeChannel {
  let cancelled = false;
  let unauthorizedCount = 0;
  channelCleanups.set(channel, () => {
    cancelled = true;
  });
  void supabase.realtime
    .setAuth()
    .catch(() => undefined)
    .then(() => {
      if (cancelled) return;
      channel.subscribe((status, err) => {
        if (status === REALTIME_SUBSCRIBE_STATES.SUBSCRIBED) onSubscribed?.();
        if (status !== REALTIME_SUBSCRIBE_STATES.CHANNEL_ERROR) return;
        const reason = err instanceof Error ? err.message : String(err ?? '');
        if (!reason.includes('You do not have permissions')) return;
        unauthorizedCount += 1;
        if (unauthorizedCount === 1) {
          void supabase.realtime.setAuth();
        } else {
          void channel.unsubscribe();
        }
      });
    });
  return channel;
}

/**
 * Leading + trailing throttle: fires immediately when idle, then coalesces any
 * burst into a single trailing call at most once per `waitMs`.
 */
function throttleWithTrailing(
  fn: () => void,
  waitMs: number
): { call: () => void; cancel: () => void } {
  let lastRun = 0;
  let timer: ReturnType<typeof setTimeout> | null = null;
  return {
    call() {
      const now = Date.now();
      if (now - lastRun >= waitMs) {
        lastRun = now;
        fn();
        return;
      }
      if (!timer) {
        timer = setTimeout(
          () => {
            timer = null;
            lastRun = Date.now();
            fn();
          },
          waitMs - (now - lastRun)
        );
      }
    },
    cancel() {
      if (timer) clearTimeout(timer);
      timer = null;
    },
  };
}

type MessagesTopic = {
  channel: RealtimeChannel;
  listeners: Set<MessageEventCallback>;
  isLive: boolean;
};

// realtime-js hands out one channel per topic, and removing it cuts everyone
// off. A chat and its community page can both listen to the same conversation.
const messagesTopics = new Map<string, MessagesTopic>();

function openMessagesTopic(conversationId: string): MessagesTopic {
  const listeners = new Set<MessageEventCallback>();
  const channel = supabase
    .channel(`chat:${conversationId}`, { config: { private: true } })
    // New messages
    .on('broadcast', { event: 'INSERT' }, message => {
      const msg = (message.payload as BroadcastBody<Message>)?.record;
      if (msg) {
        listeners.forEach(l => l.onInsert?.({ ...msg, status: msg.status || 'sent' }));
      }
    })
    // Message edits
    .on('broadcast', { event: 'UPDATE' }, message => {
      const msg = (message.payload as BroadcastBody<Message>)?.record;
      if (msg) {
        listeners.forEach(l => l.onUpdate?.({ ...msg, status: msg.status || 'sent' }));
      }
    })
    // Message deletions
    .on('broadcast', { event: 'DELETE' }, message => {
      const oldMsg = (message.payload as BroadcastBody<{ id: string }>)?.old_record;
      if (oldMsg?.id) {
        listeners.forEach(l => l.onDelete?.(oldMsg.id));
      }
    });

  const topic: MessagesTopic = { channel, listeners, isLive: false };
  subscribePrivate(channel, () => {
    topic.isLive = true;
    listeners.forEach(l => l.onSubscribed?.());
  });
  return topic;
}

/**
 * Subscribe to all message events in a conversation (INSERT, UPDATE, DELETE).
 * Returns the function that ends this subscription.
 *
 * Uses a private Broadcast channel fed by a database trigger
 * (realtime.broadcast_changes -> topic 'chat:<conversationId>'), authorized by
 * RLS so only conversation participants receive events. This replaces the older
 * postgres_changes subscription.
 */
export function subscribeToMessages(
  conversationId: string,
  callbacks: MessageEventCallback
): () => void {
  const topic = messagesTopics.get(conversationId) ?? openMessagesTopic(conversationId);
  messagesTopics.set(conversationId, topic);

  const listener = { ...callbacks };
  topic.listeners.add(listener);
  if (topic.isLive) listener.onSubscribed?.();

  return () => {
    if (!topic.listeners.delete(listener) || topic.listeners.size > 0) return;
    messagesTopics.delete(conversationId);
    unsubscribeFromChannel(topic.channel);
  };
}

/**
 * Subscribe to message reactions in a conversation.
 *
 * Uses a private Broadcast channel fed by a database trigger
 * (realtime.broadcast_changes -> topic 'reactions:<conversationId>'). This
 * replaces the previous table-wide postgres_changes subscription on
 * message_reaction, so reactions are now scoped to the conversation and
 * authorized by RLS.
 */
export function subscribeToReactions(
  conversationId: string,
  onReactionChange: (payload: {
    eventType: 'INSERT' | 'DELETE';
    reaction: unknown;
    messageId: string;
  }) => void
): RealtimeChannel {
  const channel = supabase
    .channel(`reactions:${conversationId}`, { config: { private: true } })
    .on('broadcast', { event: 'INSERT' }, message => {
      const reaction = (message.payload as BroadcastBody<{ message_id?: string }>)?.record;
      if (reaction?.message_id) {
        onReactionChange({ eventType: 'INSERT', reaction, messageId: reaction.message_id });
      }
    })
    .on('broadcast', { event: 'DELETE' }, message => {
      const reaction = (message.payload as BroadcastBody<{ message_id?: string }>)?.old_record;
      if (reaction?.message_id) {
        onReactionChange({ eventType: 'DELETE', reaction, messageId: reaction.message_id });
      }
    });

  return subscribePrivate(channel);
}

/**
 * Subscribe to match-organizer vote changes in a conversation.
 *
 * Uses a private Broadcast channel fed by a database trigger
 * (realtime.broadcast_changes -> topic 'votes:<conversationId>', see
 * 20260626160000_match_time_vote). Lets both players see each other's option
 * votes live without polling. RLS-authorized to conversation participants.
 */
export function subscribeToMatchVotes(
  conversationId: string,
  onVoteChange: (payload: { eventType: 'INSERT' | 'DELETE'; messageId: string }) => void
): RealtimeChannel {
  const channel = supabase
    .channel(`votes:${conversationId}`, { config: { private: true } })
    .on('broadcast', { event: 'INSERT' }, message => {
      const vote = (message.payload as BroadcastBody<{ message_id?: string }>)?.record;
      if (vote?.message_id) {
        onVoteChange({ eventType: 'INSERT', messageId: vote.message_id });
      }
    })
    .on('broadcast', { event: 'DELETE' }, message => {
      const vote = (message.payload as BroadcastBody<{ message_id?: string }>)?.old_record;
      if (vote?.message_id) {
        onVoteChange({ eventType: 'DELETE', messageId: vote.message_id });
      }
    });

  return subscribePrivate(channel);
}

/**
 * Subscribe to conversation updates: new/removed messages in any conversation,
 * plus this player's own conversation_participant changes (e.g. last_read_at
 * updated from another device) so unread counts stay in sync across devices.
 *
 * NOTE: We deliberately ignore message UPDATE events. The unread count formula
 * is driven by conversation_participant.last_read_at — not by message.status —
 * and listening to message UPDATEs would race against mark_messages_as_read.
 */
export function subscribeToConversations(playerId: string, onUpdate: () => void): RealtimeChannel {
  // Every visible message INSERT/DELETE triggers a conversation-list refetch
  // (~120-170ms RPC), so bursts must coalesce instead of stampeding the DB.
  const throttled = throttleWithTrailing(onUpdate, 2000);
  const channel = supabase
    .channel(`conversations:${playerId}`)
    .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'message' }, () =>
      throttled.call()
    )
    .on('postgres_changes', { event: 'DELETE', schema: 'public', table: 'message' }, () =>
      throttled.call()
    )
    .on(
      'postgres_changes',
      {
        event: 'UPDATE',
        schema: 'public',
        table: 'conversation_participant',
        filter: `player_id=eq.${playerId}`,
      },
      () => throttled.call()
    )
    .subscribe();

  channelCleanups.set(channel, throttled.cancel);
  return channel;
}

/**
 * Unsubscribe from a channel
 */
export function unsubscribeFromChannel(channel: RealtimeChannel): void {
  channelCleanups.get(channel)?.();
  channelCleanups.delete(channel);
  void supabase.removeChannel(channel);
}
