/**
 * Why a player must not be written to, or null when they can be.
 *
 *   - the account is not active (suspended, closed, not verified);
 *   - a block exists, in either direction, with a founder;
 *   - they turned off message notifications or messages from Rallia, or marked
 *     one of our e-mails as spam;
 *   - they muted this thread.
 *
 * A failed lookup throws, so the caller never sends on a doubt.
 */
export async function refusalReason(supabase, { profile, founderIds, conversationId = null }) {
  if (profile.account_status !== 'active') {
    return `account is not active (${profile.account_status ?? 'no status'})`;
  }
  if (profile.email_status === 'complained') return 'marked our e-mail as spam';

  const [prefs, blockedThem, blockedByThem, thread] = await Promise.all([
    supabase
      .from('notification_preference')
      .select('notification_type, channel')
      .eq('user_id', profile.id)
      .eq('enabled', false)
      .in('notification_type', ['new_message', 'admin_broadcast']),
    supabase
      .from('player_block')
      .select('id')
      .eq('player_id', profile.id)
      .in('blocked_player_id', founderIds)
      .limit(1),
    supabase
      .from('player_block')
      .select('id')
      .eq('blocked_player_id', profile.id)
      .in('player_id', founderIds)
      .limit(1),
    conversationId
      ? supabase
          .from('conversation_participant')
          .select('is_muted')
          .eq('conversation_id', conversationId)
          .eq('player_id', profile.id)
          .eq('is_muted', true)
          .limit(1)
      : { data: [], error: null },
  ]);
  for (const { error } of [prefs, blockedThem, blockedByThem, thread]) if (error) throw error;

  if (blockedThem.data.length) return 'blocked a founder';
  if (blockedByThem.data.length) return 'blocked by a founder';
  // The default channels: messages come by push, announcements by e-mail.
  if (prefs.data.some(p => p.notification_type === 'new_message' && p.channel === 'push')) {
    return 'turned off message notifications';
  }
  if (prefs.data.some(p => p.notification_type === 'admin_broadcast' && p.channel === 'email')) {
    return 'opted out of messages from Rallia';
  }
  if (thread.data.length) return 'muted this thread';
  return null;
}
