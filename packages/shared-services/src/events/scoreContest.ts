import { supabase } from '../supabase';

export type ScoredEventKind = 'tournament' | 'session';

/** A score entered without a planned game that the viewer can still contest. */
export interface ContestableScore {
  /** Tournament or session pairing id. */
  id: string;
  /** Read from the viewer's side. */
  score: string;
}

export async function listContestableScores(
  kind: ScoredEventKind,
  eventId: string
): Promise<ContestableScore[]> {
  const { data, error } =
    kind === 'tournament'
      ? await supabase.rpc('tournament_contestable_scores', { p_tournament_id: eventId })
      : await supabase.rpc('session_contestable_scores', { p_session_id: eventId });
  if (error) throw new Error(error.message);
  return data ?? [];
}

/** Marks the result as contested and tells every organizer, who then decides. */
export async function contestEventScore(kind: ScoredEventKind, pairingId: string): Promise<void> {
  const { error } =
    kind === 'tournament'
      ? await supabase.rpc('tournament_contest_score', { p_tournament_match_id: pairingId })
      : await supabase.rpc('session_contest_score', { p_session_match_id: pairingId });
  if (error) throw new Error(error.message);
}
