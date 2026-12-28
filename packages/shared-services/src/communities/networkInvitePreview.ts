import type { SupabaseClient } from '@supabase/supabase-js';
import type { Database } from '@rallia/shared-types';

import { Logger } from '../logger';

/**
 * What a public invite page may show for one exact code: the name, nothing else.
 * A private community's description or members never leave the server.
 */
export async function getNetworkInvitePreview(
  client: SupabaseClient<Database>,
  type: 'community' | 'player_group',
  inviteCode: string
): Promise<{ name: string } | null> {
  const { data, error } = await client
    .from('network')
    .select('name, network_type!inner()')
    .eq('invite_code', inviteCode.toUpperCase())
    .eq('network_type.name', type)
    .is('archived_at', null)
    .maybeSingle();
  if (error) Logger.error('Invite page lookup failed', new Error(error.message), { type });
  return data ? { name: data.name } : null;
}
