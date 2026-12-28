import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import {
  contestEventScore,
  listContestableScores,
  type ContestableScore,
  type ScoredEventKind,
} from '@rallia/shared-services';

import { leagueKeys } from './useLeagues';
import { tournamentKeys } from './useTournaments';

const matchesKey = (kind: ScoredEventKind, eventId: string) =>
  kind === 'tournament' ? tournamentKeys.matches(eventId) : leagueKeys.sessionMatches(eventId);

/** Scores the viewer can contest. Nested under the pairings, so it refreshes with them. */
export function useContestableScores(kind: ScoredEventKind, eventId: string, enabled: boolean) {
  return useQuery<ContestableScore[]>({
    queryKey: [...matchesKey(kind, eventId), 'contestable'],
    queryFn: () => listContestableScores(kind, eventId),
    enabled,
  });
}

export function useContestEventScore(kind: ScoredEventKind, eventId: string) {
  const qc = useQueryClient();
  return useMutation<void, Error, string>({
    mutationFn: pairingId => contestEventScore(kind, pairingId),
    // A refusal also means the list is out of date.
    onSettled: () => qc.invalidateQueries({ queryKey: matchesKey(kind, eventId) }),
  });
}
