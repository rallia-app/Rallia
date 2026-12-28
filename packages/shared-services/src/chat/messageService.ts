/**
 * Message Service
 * Operations for messages within conversations
 */

import { generateUuidV4 } from '@rallia/shared-utils';

import { supabase } from '../supabase';
import type { Message, MessageWithSender, MessageStatus, SendMessageInput } from './chatTypes';

const MESSAGE_WITH_SENDER_SELECT = `
  id,
  conversation_id,
  sender_id,
  content,
  status,
  read_by,
  created_at,
  updated_at,
  reply_to_message_id,
  is_edited,
  edited_at,
  deleted_at,
  message_type,
  metadata,
  sender:player!message_sender_id_fkey (
    id,
    profile!player_id_fkey (
      first_name,
      last_name,
      display_name,
      profile_picture_url
    )
  )
`;

// ============================================================================
// READ OPERATIONS
// ============================================================================

/**
 * Get messages for a conversation with pagination
 * Includes reply_to message data for reply chains
 */
export async function getMessages(
  conversationId: string,
  options: {
    limit?: number;
    before?: Pick<Message, 'created_at' | 'id'> | null; // Only messages older than this one
  } = {}
): Promise<MessageWithSender[]> {
  const { limit = 50, before } = options;

  let query = supabase
    .from('message')
    .select(
      `
      id,
      conversation_id,
      sender_id,
      content,
      status,
      read_by,
      created_at,
      updated_at,
      reply_to_message_id,
      is_edited,
      edited_at,
      deleted_at,
      message_type,
      metadata,
      sender:player!message_sender_id_fkey (
        id,
        profile!player_id_fkey (
          first_name,
          last_name,
          display_name,
          profile_picture_url
        )
      )
    `
    )
    .eq('conversation_id', conversationId)
    .is('deleted_at', null) // Don't fetch soft-deleted messages
    .order('created_at', { ascending: false })
    .order('id', { ascending: false })
    .limit(limit);

  if (before) {
    query = query
      .lte('created_at', before.created_at)
      .or(`created_at.lt."${before.created_at}",id.lt.${before.id}`);
  }

  const { data, error } = await query;

  if (error) {
    console.error('Error fetching messages:', error);
    throw error;
  }

  // Get reply_to message data for messages that have replies
  const messagesWithReplies = data || [];
  const replyToIds = messagesWithReplies
    .filter(m => m.reply_to_message_id)
    .map(m => m.reply_to_message_id as string);

  const replyToMap = new Map<string, NonNullable<MessageWithSender['reply_to']>>();

  if (replyToIds.length > 0) {
    const { data: replyMessages } = await supabase
      .from('message')
      .select(
        `
        id,
        sender_id,
        content,
        sender:player!message_sender_id_fkey (
          profile!player_id_fkey (
            first_name
          )
        )
      `
      )
      .in('id', replyToIds);

    if (replyMessages) {
      for (const rm of replyMessages) {
        const sender = rm.sender as unknown as { profile: { first_name: string } | null };
        replyToMap.set(rm.id, {
          id: rm.id,
          sender_id: rm.sender_id,
          content: rm.content,
          sender_name: sender?.profile?.first_name || 'Unknown',
        });
      }
    }
  }

  return messagesWithReplies.map(msg => ({
    ...msg,
    status: (msg.status || 'sent') as MessageStatus,
    read_by: msg.read_by as string[] | null,
    sender: msg.sender as unknown as MessageWithSender['sender'],
    reply_to: msg.reply_to_message_id ? (replyToMap.get(msg.reply_to_message_id) ?? null) : null,
  }));
}

// ============================================================================
// WRITE OPERATIONS
// ============================================================================

/**
 * Send a new message (supports replies)
 * Returns the message with reply_to data populated if it's a reply
 */
export async function sendMessage(input: SendMessageInput): Promise<MessageWithSender> {
  if ((!input.message_type || input.message_type === 'user') && !input.content.trim()) {
    throw new Error('Cannot send an empty message');
  }

  // Client-generated id makes the insert idempotent: a network-stack replay of
  // the same request hits the primary key instead of creating a duplicate row.
  const messageId = input.id ?? generateUuidV4();

  const insertData: Record<string, unknown> = {
    id: messageId,
    conversation_id: input.conversation_id,
    sender_id: input.sender_id,
    content: input.content,
    status: 'sent',
  };

  // Add reply_to_message_id if provided
  if (input.reply_to_message_id) {
    insertData.reply_to_message_id = input.reply_to_message_id;
  }

  // Structured cards (e.g. 'match_organizer') carry a message_type + metadata.
  if (input.message_type && input.message_type !== 'user') {
    insertData.message_type = input.message_type;
  }
  if (input.metadata !== undefined) {
    insertData.metadata = input.metadata;
  }

  let { data, error } = await supabase
    .from('message')
    .insert(insertData)
    .select(MESSAGE_WITH_SENDER_SELECT)
    .single();

  // 23505 = the row already exists (duplicate delivery of the same send) —
  // treat as success and return the previously inserted row.
  if (error && error.code === '23505') {
    ({ data, error } = await supabase
      .from('message')
      .select(MESSAGE_WITH_SENDER_SELECT)
      .eq('id', messageId)
      .single());
  }

  if (error || !data) {
    console.error('Error sending message:', error);
    throw error ?? new Error('Failed to send message');
  }

  // Update conversation's updated_at
  await supabase
    .from('conversation')
    .update({ updated_at: new Date().toISOString() })
    .eq('id', input.conversation_id);

  // Build reply_to data if this is a reply
  let replyTo: MessageWithSender['reply_to'] = null;

  if (input.reply_to_message_id) {
    const { data: replyMessage } = await supabase
      .from('message')
      .select(
        `
        id,
        sender_id,
        content,
        sender:player!message_sender_id_fkey (
          profile!player_id_fkey (
            first_name
          )
        )
      `
      )
      .eq('id', input.reply_to_message_id)
      .single();

    if (replyMessage) {
      const sender = replyMessage.sender as unknown as { profile: { first_name: string } | null };
      replyTo = {
        id: replyMessage.id,
        sender_id: replyMessage.sender_id,
        content: replyMessage.content,
        sender_name: sender?.profile?.first_name || 'Unknown',
      };
    }
  }

  return {
    ...data,
    status: (data.status || 'sent') as MessageStatus,
    read_by: data.read_by as string[] | null,
    sender: data.sender as unknown as MessageWithSender['sender'],
    reply_to: replyTo,
  };
}

/**
 * Mark messages as read up to a certain point.
 * Atomically updates message.status and conversation_participant.last_read_at
 * inside a single RPC so a refetch triggered by the message UPDATE event
 * cannot observe a half-applied state.
 */
export async function markMessagesAsRead(conversationId: string, playerId: string): Promise<void> {
  const { error } = await supabase.rpc('mark_messages_as_read', {
    p_conversation_id: conversationId,
    p_reader_id: playerId,
  });

  if (error) {
    console.error('Error marking messages as read:', error);
    throw error;
  }
}

/**
 * Mark messages as delivered when recipient receives/fetches them
 * Called when messages are fetched or received via realtime
 * Uses RPC function to bypass RLS
 */
export async function markMessagesAsDelivered(
  conversationId: string,
  recipientId: string
): Promise<void> {
  // Use RPC function to update message status to 'delivered'
  const { error } = await supabase.rpc('mark_messages_as_delivered', {
    p_conversation_id: conversationId,
    p_recipient_id: recipientId,
  });

  if (error) {
    console.error('Error updating message status to delivered:', error);
    // Don't throw - this is a non-critical update
  }
}

/**
 * Mark a single message as delivered (for realtime incoming messages)
 * Uses RPC function to bypass RLS
 */
export async function markMessageAsDelivered(messageId: string): Promise<void> {
  const { error } = await supabase.rpc('mark_message_as_delivered', {
    p_message_id: messageId,
  });

  if (error) {
    console.error('Error updating single message status to delivered:', error);
  }
}

/**
 * Soft delete a message (shows "This message was deleted")
 * Only the sender can delete their own messages
 */
export async function deleteMessage(messageId: string, senderId: string): Promise<void> {
  // Soft delete - set deleted_at timestamp
  const { error } = await supabase
    .from('message')
    .update({
      deleted_at: new Date().toISOString(),
      content: '', // Clear content for privacy
    })
    .eq('id', messageId)
    .eq('sender_id', senderId);

  if (error) {
    console.error('Error deleting message:', error);
    throw error;
  }
}

/**
 * Edit a message (only sender can edit)
 */
export async function editMessage(
  messageId: string,
  senderId: string,
  newContent: string
): Promise<Message | null> {
  const { data, error } = await supabase
    .from('message')
    .update({
      content: newContent,
      is_edited: true,
      edited_at: new Date().toISOString(),
    })
    .eq('id', messageId)
    .eq('sender_id', senderId)
    .select()
    .single();

  if (error) {
    console.error('Error editing message:', error);
    throw error;
  }

  return data
    ? {
        ...data,
        status: (data.status || 'sent') as MessageStatus,
        read_by: data.read_by as string[] | null,
      }
    : null;
}

/**
 * Clear all messages in a conversation for a specific user
 * This soft-deletes messages sent by the user only
 */
export async function clearChatForUser(conversationId: string, playerId: string): Promise<number> {
  // Soft delete all messages sent by this user in this conversation
  const { data, error } = await supabase
    .from('message')
    .update({
      deleted_at: new Date().toISOString(),
      content: '', // Clear content for privacy
    })
    .eq('conversation_id', conversationId)
    .eq('sender_id', playerId)
    .is('deleted_at', null)
    .select('id');

  if (error) {
    console.error('Error clearing chat:', error);
    throw error;
  }

  return data?.length || 0;
}
