import { createClient } from '@/lib/supabase/server';

export type MatchViewer = {
  email: string | null;
  /** Read with the visitor's own session, so the database rules of the app decide. */
  canOpen: boolean;
  isInvited: boolean;
};

/** The signed-in visitor and what they may see of a private game, or null for a guest. */
export async function getMatchViewer(matchId: string): Promise<MatchViewer | null> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return null;

  const { data } = await supabase
    .from('match')
    .select('id, own:match_participant (status)')
    .eq('id', matchId)
    .eq('own.player_id', user.id)
    .maybeSingle();

  return {
    email: user.email ?? null,
    canOpen: !!data,
    isInvited: !!data?.own.some(p => p.status === 'pending'),
  };
}
