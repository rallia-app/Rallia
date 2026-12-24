import { useQuery } from '@tanstack/react-query';
import { getPlayerDistance } from '@rallia/shared-services';

/** Approximate distance in meters from the viewer's home to another player. */
export function usePlayerDistance(
  playerId: string | undefined,
  from: { latitude: number; longitude: number } | null | undefined
) {
  return useQuery({
    queryKey: ['player-distance', playerId, from?.latitude, from?.longitude],
    queryFn: () => getPlayerDistance(playerId!, from!),
    enabled: !!playerId && !!from,
  });
}
