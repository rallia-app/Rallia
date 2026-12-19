import { useMarketIdForPoint, usePlayer } from '@rallia/shared-hooks';

import { useEffectiveLocation } from './useEffectiveLocation';

/**
 * The market the viewer belongs to: the player's own, else (guests, players
 * without one) the market of their location. undefined while resolving, null
 * outside every market.
 */
export function useViewerMarketId(): string | null | undefined {
  const { player, loading: playerLoading } = usePlayer();
  const { location, isLoading: locationLoading } = useEffectiveLocation();
  const pointMarketId = useMarketIdForPoint(location?.latitude, location?.longitude);

  if (player?.market_id) return player.market_id;
  if (playerLoading) return undefined;
  if (location) return pointMarketId;
  return locationLoading ? undefined : null;
}
