import { supabase } from '../supabase';
import { Logger } from '../logger';

/**
 * Drop games whose host is in a block pair with the signed-in player.
 * The server decides: the client can only read the blocks it made itself.
 * Falls back to the unfiltered ids on error (joining is refused by the database anyway).
 */
export async function filterGamesByBlock(matchIds: string[]): Promise<string[]> {
  if (matchIds.length === 0) return matchIds;
  const { data: auth } = await supabase.auth.getSession();
  if (!auth.session) return matchIds;

  const { data, error } = await supabase.rpc('filter_games_by_block', { p_match_ids: matchIds });
  if (error) {
    Logger.error('[filterGamesByBlock] Failed to filter games:', error);
    return matchIds;
  }
  return data ?? [];
}
