/**
 * Market hooks: which market a point falls in, and a market's display info.
 */

import { useQuery } from '@tanstack/react-query';
import { getMarket, getMarketIdForPoint, type MarketSummary } from '@rallia/shared-services';

// ~1 km grid: market outlines are coarse, so GPS jitter shouldn't refetch.
const round = (v: number) => Math.round(v * 100) / 100;

/**
 * The market covering a point, for client-side lists that scope to the
 * viewer's city. undefined while resolving, null outside every market or
 * without a point (callers then show the unscoped list).
 */
export function useMarketIdForPoint(
  latitude: number | null | undefined,
  longitude: number | null | undefined
): string | null | undefined {
  const hasPoint = latitude != null && longitude != null;
  const lat = hasPoint ? round(latitude) : null;
  const lng = hasPoint ? round(longitude) : null;

  const { data, isError } = useQuery({
    queryKey: ['market', 'forPoint', lat, lng],
    queryFn: () => getMarketIdForPoint(lat as number, lng as number),
    enabled: hasPoint,
    staleTime: 24 * 60 * 60 * 1000,
  });

  if (!hasPoint || isError) return null;
  return data;
}

/** A market's slug and name; null without an id. */
export function useMarket(marketId: string | null | undefined): MarketSummary | null | undefined {
  const { data } = useQuery({
    queryKey: ['market', 'detail', marketId],
    queryFn: () => getMarket(marketId as string),
    enabled: !!marketId,
    staleTime: 24 * 60 * 60 * 1000,
  });
  return marketId ? data : null;
}
