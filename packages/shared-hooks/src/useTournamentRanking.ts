/**
 * useTournamentRanking + useMyTournamentRanking + useMyPointsToDefend
 * Infinite-scroll pagination for the Points-Rallia board, the caller's own
 * standing for the selected sport (kept correct regardless of how far the list
 * is paged), and the results about to age out of the rolling window.
 */

import { useCallback, useMemo } from 'react';
import { useInfiniteQuery, useQuery, keepPreviousData } from '@tanstack/react-query';
import {
  getTournamentRankingPage,
  getMyTournamentRanking,
  getMyPointsToDefend,
  type TournamentRankingEntry,
  type TournamentRankingPage,
  type MyTournamentRanking,
  type PointsToDefendRow,
  type RankingLevelFilter,
  type RankingBoard,
} from '@rallia/shared-services';

export type { RankingBoard };

const PAGE_SIZE = 25;

export const tournamentRankingKeys = {
  all: ['tournament_ranking'] as const,
  list: (
    sportId?: string,
    seasonCode?: string,
    levelFilter?: RankingLevelFilter,
    ratingScoreFilter?: string,
    board?: RankingBoard,
    marketId?: string | null
  ) =>
    [
      ...tournamentRankingKeys.all,
      'list',
      sportId ?? 'none',
      seasonCode ?? 'current',
      levelFilter ?? 'all',
      ratingScoreFilter ?? 'all',
      board ?? 'singles',
      marketId ?? 'all',
    ] as const,
  myRank: (seasonCode?: string, board?: RankingBoard) =>
    [...tournamentRankingKeys.all, 'my-rank', seasonCode ?? 'current', board ?? 'singles'] as const,
  toDefend: (withinDays?: number) =>
    [...tournamentRankingKeys.all, 'to-defend', withinDays ?? 'default'] as const,
};

/**
 * Paginated Circuit-Rallia board for `sportId` + season (default current).
 * `levelFilter` narrows to the "my level" (bucket) view; `ratingScoreFilter`
 * to the exact "my rating" view. Disabled until a sport is set.
 */
export function useTournamentRanking(
  sportId?: string,
  seasonCode?: string,
  levelFilter?: RankingLevelFilter,
  ratingScoreFilter?: string,
  board?: RankingBoard,
  options: { marketId?: string | null; enabled?: boolean } = {}
) {
  const { marketId, enabled = true } = options;
  const query = useInfiniteQuery<TournamentRankingPage, Error>({
    queryKey: tournamentRankingKeys.list(
      sportId,
      seasonCode,
      levelFilter,
      ratingScoreFilter,
      board,
      marketId
    ),
    queryFn: ({ pageParam = 0 }) =>
      getTournamentRankingPage({
        sportId: sportId!,
        seasonCode,
        levelFilter,
        ratingScoreFilter,
        board,
        marketId,
        limit: PAGE_SIZE,
        offset: pageParam as number,
      }),
    getNextPageParam: lastPage => lastPage.nextOffset,
    initialPageParam: 0,
    enabled: !!sportId && enabled,
    staleTime: 2 * 60 * 1000,
    // Keep the previous board on screen while a level-filter/sport switch loads.
    placeholderData: keepPreviousData,
  });

  const items = useMemo(() => {
    const seen = new Set<string>();
    const out: TournamentRankingEntry[] = [];
    for (const page of query.data?.pages ?? []) {
      for (const entry of page.items) {
        if (seen.has(entry.userId)) continue;
        seen.add(entry.userId);
        out.push(entry);
      }
    }
    return out;
  }, [query.data]);

  const fetchNextPage = useCallback(() => {
    if (query.hasNextPage && !query.isFetchingNextPage) {
      void query.fetchNextPage();
    }
  }, [query]);

  return {
    items,
    isLoading: query.isLoading || (!!sportId && !enabled),
    isError: query.isError,
    isRefetching: query.isRefetching,
    isFetchingNextPage: query.isFetchingNextPage,
    hasNextPage: query.hasNextPage ?? false,
    fetchNextPage,
    refetch: query.refetch,
  };
}

/**
 * The caller's own standing on the common board for `sportId` in the season
 * (null when they have no points there yet).
 */
export function useMyTournamentRanking(
  sportId?: string,
  seasonCode?: string,
  board?: RankingBoard
) {
  const query = useQuery({
    queryKey: tournamentRankingKeys.myRank(seasonCode, board),
    queryFn: () => getMyTournamentRanking({ seasonCode, board }),
    enabled: !!sportId,
    staleTime: 2 * 60 * 1000,
  });

  const mine = useMemo<MyTournamentRanking | null>(
    () => query.data?.find(r => r.sportId === sportId) ?? null,
    [query.data, sportId]
  );

  return { data: mine, isLoading: query.isLoading };
}

/**
 * The caller's soon-to-expire results for `sportId`, soonest first.
 *
 * Filtered to rows whose expiry actually moves the player's total (`countsNow`)
 * — a result outside their best 8 is not being defended, and surfacing it would
 * be false urgency. `pointsAtStake` sums exactly what is shown.
 */
export function useMyPointsToDefend(sportId?: string, withinDays?: number) {
  const query = useQuery({
    queryKey: tournamentRankingKeys.toDefend(withinDays),
    queryFn: () => getMyPointsToDefend({ withinDays }),
    enabled: !!sportId,
    staleTime: 5 * 60 * 1000,
  });

  const items = useMemo<PointsToDefendRow[]>(
    () => (query.data ?? []).filter(r => r.sportId === sportId && r.countsNow),
    [query.data, sportId]
  );

  const pointsAtStake = useMemo(() => items.reduce((sum, r) => sum + r.points, 0), [items]);

  return { items, pointsAtStake, isLoading: query.isLoading };
}

export type { TournamentRankingEntry, MyTournamentRanking, PointsToDefendRow, RankingLevelFilter };
