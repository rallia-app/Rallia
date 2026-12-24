/**
 * Player Context - Global player state management
 *
 * This context provides a single source of truth for the current user's player data.
 * All components using usePlayer() will share the same player state, ensuring
 * that when one component refetches the player data (e.g., after updating settings),
 * all consumers are updated.
 */

import React, {
  createContext,
  useContext,
  useCallback,
  useState,
  useEffect,
  useMemo,
  ReactNode,
} from 'react';
import {
  supabase,
  computeBadgeStatus,
  getTierConfig,
  getTierForScore,
} from '@rallia/shared-services';
import type { ReputationDisplay } from '@rallia/shared-services';
import type { Player } from '@rallia/shared-types';

// =============================================================================
// CONSTANTS
// =============================================================================

/** Default max travel distance in km if not set by user */
const DEFAULT_MAX_TRAVEL_DISTANCE_KM = 50;

// =============================================================================
// TYPES
// =============================================================================

export interface PrimaryRating {
  // Core fields
  value: number | null;
  label: string;
  badge_status?: 'self_declared' | 'certified' | 'disputed';
  // From player_rating_score
  playerRatingScoreId?: string;
  ratingScoreId?: string;
  isCertified?: boolean;
  certifiedAt?: string | null;
  referralsCount?: number;
  approvedProofsCount?: number;
  peerEvaluationAverage?: number | null;
  peerEvaluationCount?: number;
  // From rating_score
  skillLevel?: string | null;
  scoreDescription?: string | null;
  // From rating_system
  ratingSystemCode?: string | null;
  ratingSystemName?: string | null;
  ratingSystemDescription?: string | null;
  minValue?: number;
  maxValue?: number;
}

/** A parsed player_rating_score row tagged with its sport, ready for selection. */
export interface ParsedSportRating {
  sportId: string;
  playerRatingScoreId: string;
  primary: PrimaryRating;
}

/**
 * Pick one rating per sport: the player's explicitly-active rating wins; sports
 * without an active choice fall back to the heuristic — the first parsed row for
 * that sport, which (given the certified-then-most-recent query order) is the
 * heuristic winner. Pure + exported for unit testing.
 */
export function buildActiveSportRatings(
  parsed: ParsedSportRating[],
  activeRatingBySport: Record<string, string | null>
): Record<string, PrimaryRating> {
  const map: Record<string, PrimaryRating> = {};
  for (const r of parsed) {
    if (activeRatingBySport[r.sportId] === r.playerRatingScoreId) {
      map[r.sportId] = r.primary;
    }
  }
  for (const r of parsed) {
    if (!map[r.sportId]) {
      map[r.sportId] = r.primary;
    }
  }
  return map;
}

export interface SportPreferences {
  playerSportId: string;
  isActive: boolean;
  isPrimary: boolean;
  /** The player_rating_score marked active for this sport (null = none chosen). */
  activeRatingScoreId: string | null;
  matchDuration: string | null;
  matchType: string | null;
  playStyle: { id: string; name: string; description: string } | null;
  playAttributes: Array<{ id: string; name: string; description: string; category: string }>;
}

export interface PlayerContextType {
  /** Current user's player data */
  player: Player | null;

  /** Loading state */
  loading: boolean;

  /** Error state */
  error: Error | null;

  /** Refetch the player data */
  refetch: () => Promise<void>;

  /** Max travel distance with fallback to default */
  maxTravelDistanceKm: number;

  /** Primary sport rating (loads instantly with player data) */
  primaryRating: PrimaryRating | null;

  /** All sport ratings keyed by sport_id (loads instantly with player data) */
  sportRatings: Record<string, PrimaryRating>;

  /** All sport preferences keyed by sport_id (loads instantly with player data) */
  sportPreferences: Record<string, SportPreferences>;

  /** Reputation display data (loaded with player data, no extra fetch needed) */
  reputationDisplay: ReputationDisplay | null;

  /** Total reputation events count (for coveted badge calculation) */
  reputationTotalEvents: number;
}

// =============================================================================
// CONTEXT
// =============================================================================

const PlayerContext = createContext<PlayerContextType | undefined>(undefined);

// =============================================================================
// PROVIDER
// =============================================================================

interface PlayerProviderProps {
  children: ReactNode;
  /** The authenticated user's ID. Pass from your auth context. */
  userId: string | undefined;
}

export const PlayerProvider: React.FC<PlayerProviderProps> = ({ children, userId }) => {
  const [player, setPlayer] = useState<Player | null>(null);
  const [primaryRating, setPrimaryRating] = useState<PrimaryRating | null>(null);
  const [sportRatings, setSportRatings] = useState<Record<string, PrimaryRating>>({});
  const [sportPreferences, setSportPreferences] = useState<Record<string, SportPreferences>>({});
  const [reputationDisplay, setReputationDisplay] = useState<ReputationDisplay | null>(null);
  const [reputationTotalEvents, setReputationTotalEvents] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<Error | null>(null);

  const fetchPlayer = useCallback(async () => {
    // No userId means not authenticated - clear player
    if (!userId) {
      setPlayer(null);
      setPrimaryRating(null);
      setSportRatings({});
      setSportPreferences({});
      setReputationDisplay(null);
      setReputationTotalEvents(0);
      setLoading(false);
      return;
    }

    try {
      setLoading(true);
      setError(null);

      // Fetch player and primary sport rating in parallel.
      // NOTE: the primary sport_id is derived from `preferencesResult` below
      // (it already selects `is_primary` + `sport_id` for every row), so we do
      // NOT issue a separate primary-sport query — one fewer round-trip in the
      // cold-start burst, result-identical.
      const [playerResult, ratingsResult, preferencesResult, reputationResult] = await Promise.all([
        // Player data
        supabase.rpc('get_my_player').select('*').eq('id', userId).single<Player>(),

        // All player ratings (expanded for SportProfile cache)
        supabase
          .from('player_rating_score')
          .select(
            `
            id,
            rating_score_id,
            badge_status,
            is_certified,
            certified_at,
            referrals_count,
            approved_proofs_count,
            peer_evaluation_average,
            peer_evaluation_count,
            rating_score:rating_score_id (
              id, label, value, skill_level, description,
              rating_system:rating_system_id (
                code, name, description, min_value, max_value, sport_id
              )
            )
          `
          )
          .eq('player_id', userId)
          .order('is_certified', { ascending: false })
          .order('created_at', { ascending: false }),

        // All player sport preferences with play style and attributes
        supabase
          .from('player_sport')
          .select(
            `
            id,
            sport_id,
            active_rating_score_id,
            is_active,
            is_primary,
            preferred_match_duration,
            preferred_match_type,
            player_sport_play_style (
              play_style:play_style_id (id, name, description)
            ),
            player_sport_play_attribute (
              play_attribute:play_attribute_id (id, name, description, category)
            )
          `
          )
          .eq('player_id', userId),

        // Reputation data
        supabase
          .from('player_reputation')
          .select('reputation_score, reputation_tier, total_events, matches_completed, is_public')
          .eq('player_id', userId)
          .maybeSingle(),
      ]);

      // Handle player result
      if (playerResult.error) {
        // PGRST116 means no rows found - player record doesn't exist yet
        if (playerResult.error.code === 'PGRST116') {
          setPlayer(null);
          setPrimaryRating(null);
          setSportRatings({});
          setSportPreferences({});
          setReputationDisplay(null);
          setReputationTotalEvents(0);
          setLoading(false);
          return;
        }
        throw new Error(playerResult.error.message);
      }

      setPlayer(playerResult.data);

      // Process reputation
      if (reputationResult.data) {
        const rep = reputationResult.data as {
          reputation_score: number;
          reputation_tier: string;
          total_events: number;
          matches_completed: number;
          is_public: boolean;
        };
        const tier = getTierForScore(rep.reputation_score, rep.total_events);
        const tierConfig = getTierConfig(tier);
        setReputationDisplay({
          tier,
          score: rep.reputation_score,
          isVisible: rep.is_public,
          tierLabel: tierConfig.label,
          tierColor: tierConfig.color,
          tierIcon: tierConfig.icon,
        });
        setReputationTotalEvents(rep.total_events);
      } else {
        setReputationDisplay(null);
        setReputationTotalEvents(0);
      }

      // Map a single player_rating_score row to a PrimaryRating + its sport.
      type RatingRow = NonNullable<typeof ratingsResult.data>[number];
      const toSportRating = (
        rating: RatingRow
      ): { sportId: string; playerRatingScoreId: string; primary: PrimaryRating } | null => {
        const ratingScore = rating.rating_score as {
          id?: string;
          label?: string;
          value?: number | null;
          skill_level?: string | null;
          description?: string | null;
          rating_system?: {
            code?: string;
            name?: string;
            description?: string;
            min_value?: number;
            max_value?: number;
            sport_id?: string;
          };
        } | null;
        const ratingSystem = ratingScore?.rating_system;
        const sportId = ratingSystem?.sport_id;
        if (!sportId) return null;
        const badge_status = computeBadgeStatus({
          rawBadgeStatus: rating.badge_status,
          isCertified: rating.is_certified ?? false,
          referralsCount: rating.referrals_count ?? 0,
          approvedProofsCount: rating.approved_proofs_count ?? 0,
        });
        return {
          sportId,
          playerRatingScoreId: rating.id,
          primary: {
            value: ratingScore?.value ?? null,
            label: ratingScore?.label ?? '',
            badge_status,
            playerRatingScoreId: rating.id,
            ratingScoreId: ratingScore?.id,
            isCertified: rating.is_certified ?? false,
            certifiedAt: rating.certified_at ?? null,
            referralsCount: rating.referrals_count ?? 0,
            approvedProofsCount: rating.approved_proofs_count ?? 0,
            peerEvaluationAverage: rating.peer_evaluation_average ?? null,
            peerEvaluationCount: rating.peer_evaluation_count ?? 0,
            skillLevel: ratingScore?.skill_level ?? null,
            scoreDescription: ratingScore?.description ?? null,
            ratingSystemCode: ratingSystem?.code ?? null,
            ratingSystemName: ratingSystem?.name ?? null,
            ratingSystemDescription: ratingSystem?.description ?? null,
            minValue: ratingSystem?.min_value ?? 0,
            maxValue: ratingSystem?.max_value ?? 10,
          },
        };
      };

      // Which player_rating_score each sport has marked active (the player's
      // explicit choice, from player_sport.active_rating_score_id).
      const activeRatingBySport: Record<string, string | null> = {};
      for (const ps of preferencesResult.data ?? []) {
        const sid = ps.sport_id as string | undefined;
        if (sid) activeRatingBySport[sid] = (ps.active_rating_score_id ?? null) as string | null;
      }

      // Build the sport→rating map: the player's explicitly-active rating wins
      // per sport; otherwise fall back to the certified-then-most-recent
      // heuristic (the query is ordered is_certified DESC, created_at DESC, so
      // the first parsed row per sport is the heuristic winner).
      const parsedRatings = (ratingsResult.data ?? [])
        .map(toSportRating)
        .filter((r): r is ParsedSportRating => r !== null);
      const ratingsMap = buildActiveSportRatings(parsedRatings, activeRatingBySport);
      setSportRatings(ratingsMap);

      // Build sport preferences map
      const prefsMap: Record<string, SportPreferences> = {};
      if (preferencesResult.data) {
        for (const ps of preferencesResult.data) {
          const sportId = ps.sport_id as string;
          if (!sportId) continue;

          // Extract play style from junction table
          // PostgREST returns this as a single object when there's one row, or an array when multiple
          // eslint-disable-next-line @typescript-eslint/no-explicit-any
          const playStyleData = ps.player_sport_play_style as any;
          let playStyle: SportPreferences['playStyle'] = null;
          if (playStyleData) {
            // Could be a single object { play_style: {...} } or an array [{ play_style: {...} }]
            const junction = Array.isArray(playStyleData) ? playStyleData[0] : playStyleData;
            const raw = junction?.play_style;
            playStyle = raw ? (Array.isArray(raw) ? (raw[0] ?? null) : raw) : null;
          }

          // Extract play attributes from junction table (array)
          // eslint-disable-next-line @typescript-eslint/no-explicit-any
          const playAttrJunctions = ps.player_sport_play_attribute as any[];
          const playAttributes: SportPreferences['playAttributes'] = (playAttrJunctions ?? [])
            .map((pa: { play_attribute: unknown }) => {
              const attr = pa.play_attribute;
              return Array.isArray(attr) ? attr[0] : attr;
            })
            .filter((a: unknown): a is SportPreferences['playAttributes'][number] => !!a);

          prefsMap[sportId] = {
            playerSportId: ps.id,
            isActive: ps.is_active ?? false,
            isPrimary: ps.is_primary ?? false,
            activeRatingScoreId: (ps.active_rating_score_id ?? null) as string | null,
            matchDuration: ps.preferred_match_duration ?? null,
            matchType: ps.preferred_match_type ?? null,
            playStyle,
            playAttributes,
          };
        }
      }
      setSportPreferences(prefsMap);

      // Handle primary rating result — primary sport_id derived from the
      // preferences rows (the row flagged is_primary) instead of a separate query.
      const primarySportId = (preferencesResult.data ?? []).find(ps => ps.is_primary)?.sport_id as
        | string
        | undefined;
      if (primarySportId && ratingsMap[primarySportId]) {
        setPrimaryRating(ratingsMap[primarySportId]);
      } else {
        setPrimaryRating(null);
      }
    } catch (err) {
      console.error('Error fetching player:', err);
      setError(err as Error);
      setPlayer(null);
      setPrimaryRating(null);
      setSportRatings({});
      setSportPreferences({});
    } finally {
      setLoading(false);
    }
  }, [userId]);

  // Refetch player data
  const refetch = useCallback(async () => {
    await fetchPlayer();
  }, [fetchPlayer]);

  // Fetch when userId changes (including initial mount and sign in/out)
  useEffect(() => {
    fetchPlayer();
  }, [fetchPlayer]);

  // Calculate max travel distance with fallback to default
  const maxTravelDistanceKm = useMemo(
    () => player?.max_travel_distance ?? DEFAULT_MAX_TRAVEL_DISTANCE_KM,
    [player?.max_travel_distance]
  );

  // Memoized so provider re-renders (React Compiler bails on this component
  // because of fetchPlayer's try/finally) don't hand every consumer a new
  // identity and cascade re-renders through the tree.
  const contextValue: PlayerContextType = useMemo(
    () => ({
      player,
      loading,
      error,
      refetch,
      maxTravelDistanceKm,
      primaryRating,
      sportRatings,
      sportPreferences,
      reputationDisplay,
      reputationTotalEvents,
    }),
    [
      player,
      loading,
      error,
      refetch,
      maxTravelDistanceKm,
      primaryRating,
      sportRatings,
      sportPreferences,
      reputationDisplay,
      reputationTotalEvents,
    ]
  );

  return <PlayerContext.Provider value={contextValue}>{children}</PlayerContext.Provider>;
};

// =============================================================================
// HOOK
// =============================================================================

/**
 * Hook to access the player context.
 * Returns the current user's player data, loading state, error, and refetch function.
 *
 * @example
 * ```tsx
 * const { player, maxTravelDistanceKm, loading, refetch } = usePlayer();
 *
 * if (loading) return <Spinner />;
 *
 * // After updating player settings, call refetch to update all consumers
 * const handleSaveSettings = async () => {
 *   await updatePlayerSettings(...);
 *   await refetch(); // This updates all components using usePlayer()
 * };
 *
 * return <Text>Max travel: {maxTravelDistanceKm} km</Text>;
 * ```
 */
export const usePlayer = (): PlayerContextType => {
  const context = useContext(PlayerContext);

  if (context === undefined) {
    throw new Error('usePlayer must be used within a PlayerProvider');
  }

  return context;
};

export default PlayerContext;
