/**
 * Admin Service
 *
 * Provides admin-level data access for user management, analytics,
 * and moderation capabilities.
 */

import type { Database } from '@rallia/shared-types';

import { supabase } from '../supabase';
import type { SuspensionReason } from '../suspension';

// =============================================================================
// TYPES
// =============================================================================

/** User status for admin filtering */
export type AdminUserStatus = 'all' | 'active' | 'inactive' | 'banned';

/** Admin user filters */
export interface AdminUserFilters {
  status?: AdminUserStatus;
  sportId?: string;
  searchQuery?: string;
  dateRangeStart?: string;
  dateRangeEnd?: string;
  hasBan?: boolean;
}

/** Extended user info for admin view */
export interface AdminUserInfo {
  id: string;
  email: string | null;
  first_name: string | null;
  last_name: string | null;
  display_name: string | null;
  profile_picture_url: string | null;
  city: string | null;
  country: string | null;
  phone_number: string | null;
  gender: string | null;
  date_of_birth: string | null;
  created_at: string;
  updated_at: string | null;
  last_sign_in_at: string | null;
  onboarding_completed: boolean;
  is_active: boolean;
  // Computed fields
  sports_count: number;
  matches_count: number;
  active_ban: AdminBanInfo | null;
}

/** Ban information */
export interface AdminBanInfo {
  id: string;
  reason: string;
  reason_code: SuspensionReason | null;
  ban_type: 'temporary' | 'permanent';
  banned_by_admin_id: string;
  banned_at: string;
  expires_at: string | null;
  notes: string | null;
  is_active: boolean;
  /** False for bans recorded before suspensions blocked access. */
  enforced: boolean;
}

/** Paginated admin users response */
export interface AdminUsersPage {
  users: AdminUserInfo[];
  totalCount: number;
  hasMore: boolean;
  nextOffset: number | null;
}

/** Parameters for fetching admin users */
export interface FetchAdminUsersParams {
  offset?: number;
  limit?: number;
  filters?: AdminUserFilters;
  sortBy?: 'created_at' | 'last_sign_in_at' | 'display_name';
  sortOrder?: 'asc' | 'desc';
}

/** User detail for admin view */
export interface AdminUserDetail extends AdminUserInfo {
  // Player info
  player_id: string | null;
  playing_hand: string | null;
  // Sport profiles
  sport_profiles: AdminSportProfile[];
  // Recent matches
  recent_matches: AdminMatchSummary[];
  // Ban history
  ban_history: AdminBanInfo[];
}

/** Sport profile for admin view */
export interface AdminSportProfile {
  id: string;
  sport_id: string;
  sport_name: string;
  skill_level: number | null;
  rating_label: string | null;
  is_verified: boolean;
  created_at: string;
  // Rating certification fields
  player_rating_score_id: string | null;
  is_certified: boolean;
  badge_status: 'self_declared' | 'certified' | 'disputed';
  certified_at: string | null;
  certified_via: 'admin' | 'external_rating' | 'proof' | 'referrals' | null;
}

/** Match summary for admin view */
export interface AdminMatchSummary {
  id: string;
  sport_id: string;
  sport_name: string;
  match_type: string;
  scheduled_at: string;
  status: string;
  participant_count: number;
}

type AdminPlayer = Database['public']['Functions']['admin_players']['Returns'][number];

/** One line of a player export */
export type ExportedPlayer = Pick<
  AdminUserInfo,
  'id' | 'email' | 'first_name' | 'last_name' | 'created_at'
> & {
  last_active_at: string | null;
  status: 'active' | 'inactive' | 'banned';
};

// =============================================================================
// SERVICE FUNCTIONS
// =============================================================================

/**
 * Fetch users with admin-level access (all user data)
 */
export async function fetchAdminUsers(params: FetchAdminUsersParams): Promise<AdminUsersPage> {
  const {
    offset = 0,
    limit = 20,
    filters = {},
    sortBy = 'created_at',
    sortOrder = 'desc',
  } = params;

  try {
    const { data, error } = await supabase.rpc('admin_players', {
      p_search: filters.searchQuery?.trim() || undefined,
      p_joined_from: filters.dateRangeStart,
      p_joined_to: filters.dateRangeEnd,
      p_sort: sortBy,
      p_ascending: sortOrder === 'asc',
      p_limit: limit,
      p_offset: offset,
    });

    if (error) {
      throw new Error(`Failed to fetch users: ${error.message}`);
    }
    const profiles = data as AdminPlayer[];

    // Get additional data for each user (sport count, match count, active ban)
    const users: AdminUserInfo[] = await Promise.all(
      profiles.map(async profile => {
        // Get sports count
        const { count: sportsCount } = await supabase
          .from('player_sport')
          .select('id', { count: 'exact', head: true })
          .eq('player_id', profile.id);

        // Get matches count
        const { count: matchesCount } = await supabase
          .from('match_participant')
          .select('id', { count: 'exact', head: true })
          .eq('player_id', profile.id);

        // Get active ban (if any) from player_ban table
        const activeBan = await getActivePlayerBan(profile.id);

        // Check last_active_at to determine activity
        const isActive = profile.last_active_at
          ? new Date(profile.last_active_at) > new Date(Date.now() - 30 * 24 * 60 * 60 * 1000) // Active in last 30 days
          : false;

        return {
          id: profile.id,
          email: profile.email,
          first_name: profile.first_name,
          last_name: profile.last_name,
          display_name: profile.display_name,
          profile_picture_url: profile.profile_picture_url,
          city: profile.city,
          country: profile.country,
          phone_number: profile.phone,
          gender: profile.gender,
          date_of_birth: profile.birth_date,
          created_at: profile.created_at,
          updated_at: profile.updated_at,
          last_sign_in_at: profile.last_active_at,
          onboarding_completed: profile.onboarding_completed ?? false,
          is_active: isActive,
          sports_count: sportsCount || 0,
          matches_count: matchesCount || 0,
          active_ban: activeBan,
        };
      })
    );

    // Filter by status if needed
    let filteredUsers = users;
    if (filters.status && filters.status !== 'all') {
      filteredUsers = users.filter(user => {
        if (filters.status === 'active') return user.is_active;
        if (filters.status === 'inactive') return !user.is_active && !user.active_ban;
        if (filters.status === 'banned') return !!user.active_ban;
        return true;
      });
    }

    const totalCount = profiles[0]?.total_count ?? 0;
    const hasMore = offset + limit < totalCount;

    return {
      users: filteredUsers,
      totalCount,
      hasMore,
      nextOffset: hasMore ? offset + limit : null,
    };
  } catch (error) {
    console.error('Error fetching admin users:', error);
    throw error;
  }
}

/**
 * The rows of a player export. The server refuses anyone but a super admin, and
 * records the export in the activity log before giving the rows.
 */
export async function exportPlayers(
  playerIds: string[],
  format: 'csv' | 'pdf'
): Promise<ExportedPlayer[]> {
  const { data, error } = await supabase.rpc('admin_export_players', {
    p_player_ids: playerIds,
    p_format: format,
  });
  if (error) throw error;
  return data as ExportedPlayer[];
}

/**
 * Fetch detailed user info for admin view
 */
export async function fetchAdminUserDetail(userId: string): Promise<AdminUserDetail | null> {
  try {
    const { data: profile, error: profileError } = await supabase
      .rpc('admin_players', { p_player_id: userId })
      .maybeSingle<AdminPlayer>();

    if (profileError || !profile) {
      return null;
    }

    const playerId = profile.id;

    // Get sport profiles (using player.id, not profile.id)
    const { data: sportProfiles } = playerId
      ? await supabase
          .from('player_sport')
          .select(
            `
        id,
        sport_id,
        is_primary,
        is_active,
        created_at,
        sport:sport(name)
      `
          )
          .eq('player_id', playerId)
      : { data: null };

    // Get player ratings (separate query - no direct FK to player_sport)
    const { data: playerRatings } = playerId
      ? await supabase
          .from('player_rating_score')
          .select(
            `
        id,
        is_certified,
        badge_status,
        certified_at,
        certified_via,
        rating_score:rating_score_id (
          value,
          label,
          rating_system:rating_system_id (
            sport_id
          )
        )
      `
          )
          .eq('player_id', playerId)
      : { data: null };

    // Get recent matches (last 10) - using playerId
    const { data: matches } = playerId
      ? await supabase
          .from('match_participant')
          .select(
            `
        match:match(
          id,
          sport_id,
          match_type,
          scheduled_at,
          status,
          sport:sport(name)
        )
      `
          )
          .eq('player_id', playerId)
          .order('created_at', { ascending: false })
          .limit(10)
      : { data: null };

    // Get stats - using playerId
    const { count: sportsCount } = playerId
      ? await supabase
          .from('player_sport')
          .select('id', { count: 'exact', head: true })
          .eq('player_id', playerId)
      : { count: 0 };

    const { count: matchesCount } = playerId
      ? await supabase
          .from('match_participant')
          .select('id', { count: 'exact', head: true })
          .eq('player_id', playerId)
      : { count: 0 };

    // Get active ban (if any) from player_ban table
    const activeBan = await getActivePlayerBan(userId);

    // Get ban history from player_ban table
    const banHistory = await getPlayerBanHistory(userId);

    const isActive = profile.last_active_at
      ? new Date(profile.last_active_at) > new Date(Date.now() - 30 * 24 * 60 * 60 * 1000)
      : false;

    return {
      id: profile.id,
      email: profile.email,
      first_name: profile.first_name,
      last_name: profile.last_name,
      display_name: profile.display_name,
      profile_picture_url: profile.profile_picture_url,
      city: profile.city,
      country: profile.country,
      phone_number: profile.phone,
      gender: profile.gender,
      date_of_birth: profile.birth_date,
      created_at: profile.created_at,
      updated_at: profile.updated_at,
      last_sign_in_at: profile.last_active_at,
      onboarding_completed: profile.onboarding_completed ?? false,
      is_active: isActive,
      sports_count: sportsCount || 0,
      matches_count: matchesCount || 0,
      active_ban: activeBan,
      player_id: playerId,
      playing_hand: profile.playing_hand,
      sport_profiles: (sportProfiles || []).map(sp => {
        const sportData = Array.isArray(sp.sport) ? sp.sport[0] : sp.sport;

        // Find matching rating from playerRatings by sport_id
        const matchingRating = (playerRatings || []).find(pr => {
          const rScore = Array.isArray(pr.rating_score) ? pr.rating_score[0] : pr.rating_score;
          const rSystem = rScore?.rating_system;
          const ratingSystem = Array.isArray(rSystem) ? rSystem[0] : rSystem;
          return ratingSystem?.sport_id === sp.sport_id;
        });

        const ratingScore = matchingRating?.rating_score;
        const ratingInfo = Array.isArray(ratingScore) ? ratingScore[0] : ratingScore;

        return {
          id: sp.id,
          sport_id: sp.sport_id,
          sport_name: sportData?.name || 'Unknown',
          skill_level: ratingInfo?.value || null,
          rating_label: ratingInfo?.label || null,
          is_verified: sp.is_active ?? true,
          created_at: sp.created_at,
          // Rating certification fields
          player_rating_score_id: matchingRating?.id || null,
          is_certified: matchingRating?.is_certified ?? false,
          badge_status:
            (matchingRating?.badge_status as 'self_declared' | 'certified' | 'disputed') ||
            'self_declared',
          certified_at: matchingRating?.certified_at || null,
          certified_via:
            (matchingRating?.certified_via as
              | 'admin'
              | 'external_rating'
              | 'proof'
              | 'referrals'
              | null) || null,
        };
      }),
      recent_matches: (matches || [])
        .map(mp => {
          const match = mp.match;
          if (!match) return null;
          const matchData = Array.isArray(match) ? match[0] : match;
          const sportData = Array.isArray(matchData?.sport) ? matchData.sport[0] : matchData?.sport;
          return {
            id: matchData.id,
            sport_id: matchData.sport_id,
            sport_name: sportData?.name || 'Unknown',
            match_type: matchData.match_type,
            scheduled_at: matchData.scheduled_at,
            status: matchData.status || 'scheduled',
            participant_count: 0,
          };
        })
        .filter((m): m is AdminMatchSummary => m !== null),
      ban_history: banHistory,
    };
  } catch (error) {
    console.error('Error fetching user detail:', error);
    throw error;
  }
}

/**
 * Get active ban for a player
 */
export async function getActivePlayerBan(playerId: string): Promise<AdminBanInfo | null> {
  try {
    const { data, error } = await supabase
      .from('player_ban')
      .select('*')
      .eq('player_id', playerId)
      .eq('is_active', true)
      .order('enforced', { ascending: false })
      .order('banned_at', { ascending: false })
      .limit(1)
      .maybeSingle();

    if (error) {
      console.error('Error fetching active ban:', error);
      return null;
    }

    if (!data) return null;

    return {
      id: data.id,
      reason: data.reason,
      reason_code: data.reason_code,
      ban_type: data.ban_type,
      banned_by_admin_id: data.banned_by_admin_id,
      banned_at: data.banned_at,
      expires_at: data.expires_at,
      notes: data.notes,
      is_active: data.is_active,
      enforced: data.enforced,
    };
  } catch (error) {
    console.error('Error in getActivePlayerBan:', error);
    return null;
  }
}

/**
 * Get ban history for a player
 */
export async function getPlayerBanHistory(playerId: string): Promise<AdminBanInfo[]> {
  try {
    const { data, error } = await supabase
      .from('player_ban')
      .select('*')
      .eq('player_id', playerId)
      .order('banned_at', { ascending: false });

    if (error) {
      console.error('Error fetching ban history:', error);
      return [];
    }

    return (data || []).map(ban => ({
      id: ban.id,
      reason: ban.reason,
      reason_code: ban.reason_code,
      ban_type: ban.ban_type,
      banned_by_admin_id: ban.banned_by_admin_id,
      banned_at: ban.banned_at,
      expires_at: ban.expires_at,
      notes: ban.notes,
      is_active: ban.is_active,
      enforced: ban.enforced,
    }));
  } catch (error) {
    console.error('Error in getPlayerBanHistory:', error);
    return [];
  }
}

/** Parameters for certifying a rating */
export interface CertifyRatingParams {
  playerRatingScoreId: string;
  action: 'certify' | 'invalidate' | 'dispute';
}

/**
 * Certify or invalidate a player's rating
 * Only admins with moderator+ role can perform this action
 */
export async function adminCertifyRating(
  params: CertifyRatingParams
): Promise<{ success: boolean; error?: string }> {
  try {
    const { playerRatingScoreId, action } = params;

    // Prepare update based on action
    let updateData;
    if (action === 'certify') {
      updateData = {
        is_certified: true,
        badge_status: 'certified',
        certified_at: new Date().toISOString(),
        certified_via: 'admin',
      };
    } else if (action === 'dispute') {
      updateData = {
        is_certified: false,
        badge_status: 'disputed',
        certified_at: null,
        certified_via: null,
      };
    } else {
      // invalidate - reset to self_declared
      updateData = {
        is_certified: false,
        badge_status: 'self_declared',
        certified_at: null,
        certified_via: null,
      };
    }

    // Update the rating
    const { error: updateError } = await supabase
      .from('player_rating_score')
      .update(updateData)
      .eq('id', playerRatingScoreId);

    if (updateError) {
      console.error('Error updating rating certification:', updateError);
      return { success: false, error: updateError.message };
    }

    return { success: true };
  } catch (error) {
    console.error('Error in adminCertifyRating:', error);
    return { success: false, error: (error as Error).message };
  }
}

export default {
  fetchAdminUsers,
  fetchAdminUserDetail,
  getActivePlayerBan,
  getPlayerBanHistory,
  exportPlayers,
  adminCertifyRating,
};
