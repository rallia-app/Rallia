/**
 * Analytics Service
 *
 * Provides admin-level analytics data access for dashboards,
 * KPIs, and reporting capabilities.
 */

import { supabase } from '../supabase';
import type { InvitationType } from '../invitation/invitationLinkService';

// =============================================================================
// TYPES
// =============================================================================

/** Real-time user statistics */
export interface RealtimeUserStats {
  totalUsers: number;
  activeToday: number;
  activeWeek: number;
  activeMonth: number;
  newToday: number;
  newWeek: number;
}

/** A single labelled count row used across demographic breakdowns. */
export interface DemographicCount {
  label: string;
  count: number;
}

/** Aggregate persona/demographics snapshot powering the Users analytics tab. */
export interface UserDemographics {
  totals: {
    profiles: number;
    players: number;
    onboarded: number;
    activeToday: number;
    activeWeek: number;
    activeMonth: number;
    newWeek: number;
    newMonth: number;
  };
  signupsByWeek: { week: string; count: number }[];
  ageBands: DemographicCount[];
  gender: DemographicCount[];
  locale: DemographicCount[];
  geography: DemographicCount[];
  topCities: DemographicCount[];
  sports: DemographicCount[];
  skillLevels: { sport: string; skill: string; count: number }[];
  ratingHistogram: { sport: string; label: string; value: number; count: number }[];
  matchType: DemographicCount[];
  matchDuration: DemographicCount[];
  playingHand: DemographicCount[];
  gamesPlayed: DemographicCount[];
  engagement: {
    everCheckedIn: number;
    activeStreaks: number;
    avgActiveStreak: number;
    maxStreak: number;
    haveFavFacility: number;
    haveAvailability: number;
    autoInviteOn: number;
  };
  acquisition: DemographicCount[];
  referred: { referred: number; notReferred: number };
}

/** Match statistics */
export interface MatchStatistics {
  totalMatches: number;
  scheduledMatches: number;
  completedMatches: number;
  cancelledMatches: number;
  avgParticipants: number;
}

/** Onboarding funnel step */
export interface OnboardingFunnelStep {
  screenName: string;
  totalViews: number;
  completions: number;
  completionRate: number;
  avgTimeSeconds: number;
}

/** Analytics snapshot record */
export interface AnalyticsSnapshot {
  id: string;
  snapshotDate: string;
  sportId: string | null;
  metricType: string;
  metricName: string;
  metricValue: number;
  metricMetadata: Record<string, unknown>;
  createdAt: string;
}

/** Metric trend data point */
export interface MetricTrendPoint {
  date: string;
  value: number;
}

/** Sport-specific statistics */
export interface SportStatistics {
  sportId: string;
  sportName: string;
  totalPlayers: number;
  matchesCreated: number;
  matchesCompleted: number;
  activePlayersWeek: number;
}

/** KPI summary for dashboard */
export interface KPISummary {
  users: RealtimeUserStats;
  matches: MatchStatistics;
  sportStats: SportStatistics[];
  onboardingFunnel: OnboardingFunnelStep[];
}

/** Dashboard widget data */
export interface DashboardWidget {
  id: string;
  title: string;
  type: 'number' | 'percentage' | 'chart' | 'trend';
  value: number | string;
  change?: number;
  changeType?: 'increase' | 'decrease' | 'neutral';
  trend?: MetricTrendPoint[];
}

/** Per-invitation_type click + conversion stats */
export interface InvitationStat {
  invitationType: InvitationType;
  clicks: number;
  uniqueDevices: number;
  attributedSignups: number;
  conversionRate: number;
}

/** Top target_id values for a given invitation_type */
export interface InvitationTopTarget {
  targetId: string;
  clicks: number;
  uniqueDevices: number;
}

/** A single daily click bucket for one invitation_type */
export interface InvitationTimeseriesPoint {
  date: string;
  clicks: number;
}

/** Daily click counts per invitation_type, zero-filled across the window */
export type InvitationTimeseries = Partial<Record<InvitationType, InvitationTimeseriesPoint[]>>;

// =============================================================================
// SERVICE FUNCTIONS
// =============================================================================

/**
 * Get real-time user statistics
 */
export async function getRealtimeUserStats(): Promise<RealtimeUserStats> {
  try {
    const { data, error } = await supabase.rpc('get_realtime_user_count');

    if (error) {
      console.error('Error fetching realtime user stats:', error);
      // Return fallback with direct queries
      return await getFallbackUserStats();
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        totalUsers: Number(row.total_users) || 0,
        activeToday: Number(row.active_today) || 0,
        activeWeek: Number(row.active_week) || 0,
        activeMonth: Number(row.active_month) || 0,
        newToday: Number(row.new_today) || 0,
        newWeek: Number(row.new_week) || 0,
      };
    }

    return await getFallbackUserStats();
  } catch (error) {
    console.error('Error in getRealtimeUserStats:', error);
    return await getFallbackUserStats();
  }
}

/**
 * Fallback user stats using direct queries
 */
async function getFallbackUserStats(): Promise<RealtimeUserStats> {
  try {
    const today = new Date();
    const todayStart = new Date(
      today.getFullYear(),
      today.getMonth(),
      today.getDate()
    ).toISOString();
    const weekAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
    const monthAgo = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString();

    // Total users
    const { count: totalUsers } = await supabase
      .from('profile')
      .select('id', { count: 'exact', head: true })
      .eq('is_demo', false);

    // New users today
    const { count: newToday } = await supabase
      .from('profile')
      .select('id', { count: 'exact', head: true })
      .eq('is_demo', false)
      .gte('created_at', todayStart);

    // New users this week
    const { count: newWeek } = await supabase
      .from('profile')
      .select('id', { count: 'exact', head: true })
      .eq('is_demo', false)
      .gte('created_at', weekAgo);

    // Active users today (using player.last_seen_at)
    const { count: activeToday } = await supabase
      .from('player')
      .select('id, profile!player_id_fkey!inner(is_demo)', { count: 'exact', head: true })
      .eq('profile.is_demo', false)
      .gte('last_seen_at', todayStart);

    // Active users this week
    const { count: activeWeek } = await supabase
      .from('player')
      .select('id, profile!player_id_fkey!inner(is_demo)', { count: 'exact', head: true })
      .eq('profile.is_demo', false)
      .gte('last_seen_at', weekAgo);

    // Active users this month
    const { count: activeMonth } = await supabase
      .from('player')
      .select('id, profile!player_id_fkey!inner(is_demo)', { count: 'exact', head: true })
      .eq('profile.is_demo', false)
      .gte('last_seen_at', monthAgo);

    return {
      totalUsers: totalUsers || 0,
      activeToday: activeToday || 0,
      activeWeek: activeWeek || 0,
      activeMonth: activeMonth || 0,
      newToday: newToday || 0,
      newWeek: newWeek || 0,
    };
  } catch (error) {
    console.error('Error in getFallbackUserStats:', error);
    return {
      totalUsers: 0,
      activeToday: 0,
      activeWeek: 0,
      activeMonth: 0,
      newToday: 0,
      newWeek: 0,
    };
  }
}

/**
 * Get match statistics
 */
export async function getMatchStatistics(
  sportId?: string,
  days: number = 30
): Promise<MatchStatistics> {
  try {
    const { data, error } = await supabase.rpc('get_match_statistics', {
      p_sport_id: sportId || null,
      p_days: days,
    });

    if (error) {
      console.error('Error fetching match statistics:', error);
      return await getFallbackMatchStats(sportId, days);
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        totalMatches: Number(row.total_matches) || 0,
        scheduledMatches: Number(row.scheduled_matches) || 0,
        completedMatches: Number(row.completed_matches) || 0,
        cancelledMatches: Number(row.cancelled_matches) || 0,
        avgParticipants: Number(row.avg_participants) || 0,
      };
    }

    return await getFallbackMatchStats(sportId, days);
  } catch (error) {
    console.error('Error in getMatchStatistics:', error);
    return await getFallbackMatchStats(sportId, days);
  }
}

/**
 * Fallback match stats using direct queries
 */
async function getFallbackMatchStats(
  sportId?: string,
  days: number = 30
): Promise<MatchStatistics> {
  try {
    const startDate = new Date(Date.now() - days * 24 * 60 * 60 * 1000).toISOString();

    let query = supabase
      .from('match')
      .select('id, closed_at, cancelled_at', { count: 'exact' })
      .gte('created_at', startDate);

    if (sportId) {
      query = query.eq('sport_id', sportId);
    }

    const { data: matches, count } = await query;

    const stats = {
      totalMatches: count || 0,
      scheduledMatches: 0,
      completedMatches: 0,
      cancelledMatches: 0,
      avgParticipants: 2,
    };

    if (matches) {
      // Scheduled: not closed and not cancelled
      stats.scheduledMatches = matches.filter(m => !m.closed_at && !m.cancelled_at).length;
      // Completed: has closed_at and not cancelled
      stats.completedMatches = matches.filter(m => m.closed_at && !m.cancelled_at).length;
      // Cancelled: has cancelled_at
      stats.cancelledMatches = matches.filter(m => m.cancelled_at).length;
    }

    return stats;
  } catch (error) {
    console.error('Error in getFallbackMatchStats:', error);
    return {
      totalMatches: 0,
      scheduledMatches: 0,
      completedMatches: 0,
      cancelledMatches: 0,
      avgParticipants: 0,
    };
  }
}

/**
 * Get count of matches scheduled for today
 */
export async function getMatchesTodayCount(): Promise<number> {
  try {
    // Get today's date boundaries in UTC
    const today = new Date();
    const startOfDay = new Date(
      today.getFullYear(),
      today.getMonth(),
      today.getDate()
    ).toISOString();
    const endOfDay = new Date(
      today.getFullYear(),
      today.getMonth(),
      today.getDate() + 1
    ).toISOString();

    const { count, error } = await supabase
      .from('match')
      .select('id', { count: 'exact', head: true })
      .gte('match_date', startOfDay)
      .lt('match_date', endOfDay)
      .is('cancelled_at', null);

    if (error) {
      console.error('Error fetching matches today:', error);
      return 0;
    }

    return count || 0;
  } catch (error) {
    console.error('Error in getMatchesTodayCount:', error);
    return 0;
  }
}

/**
 * Get onboarding funnel statistics
 */
export async function getOnboardingFunnel(days: number = 30): Promise<OnboardingFunnelStep[]> {
  try {
    const { data, error } = await supabase.rpc('get_onboarding_funnel', {
      p_days: days,
    });

    if (error) {
      console.error('Error fetching onboarding funnel:', error);
      return getDefaultOnboardingFunnel();
    }

    if (data && data.length > 0) {
      return data.map((row: Record<string, unknown>) => ({
        screenName: String(row.screen_name || ''),
        totalViews: Number(row.total_views) || 0,
        completions: Number(row.completions) || 0,
        completionRate: Number(row.completion_rate) || 0,
        avgTimeSeconds: Number(row.avg_time_seconds) || 0,
      }));
    }

    return getDefaultOnboardingFunnel();
  } catch (error) {
    console.error('Error in getOnboardingFunnel:', error);
    return getDefaultOnboardingFunnel();
  }
}

/**
 * Default onboarding funnel structure
 */
function getDefaultOnboardingFunnel(): OnboardingFunnelStep[] {
  return [
    { screenName: 'welcome', totalViews: 0, completions: 0, completionRate: 0, avgTimeSeconds: 0 },
    {
      screenName: 'personal_info',
      totalViews: 0,
      completions: 0,
      completionRate: 0,
      avgTimeSeconds: 0,
    },
    {
      screenName: 'sport_selection',
      totalViews: 0,
      completions: 0,
      completionRate: 0,
      avgTimeSeconds: 0,
    },
    {
      screenName: 'skill_level',
      totalViews: 0,
      completions: 0,
      completionRate: 0,
      avgTimeSeconds: 0,
    },
    {
      screenName: 'availability',
      totalViews: 0,
      completions: 0,
      completionRate: 0,
      avgTimeSeconds: 0,
    },
    { screenName: 'location', totalViews: 0, completions: 0, completionRate: 0, avgTimeSeconds: 0 },
    { screenName: 'complete', totalViews: 0, completions: 0, completionRate: 0, avgTimeSeconds: 0 },
  ];
}

/**
 * Get sport-specific statistics
 */
export async function getSportStatistics(): Promise<SportStatistics[]> {
  try {
    // Get all sports
    const { data: sports, error: sportsError } = await supabase
      .from('sport')
      .select('id, name, slug')
      .order('name');

    if (sportsError || !sports) {
      console.error('Error fetching sports:', sportsError);
      return [];
    }

    const weekAgo = new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString();
    const stats: SportStatistics[] = [];

    for (const sport of sports) {
      // Get player count for sport
      const { count: playerCount } = await supabase
        .from('player_sport')
        .select('id, player!inner(profile!player_id_fkey!inner(is_demo))', {
          count: 'exact',
          head: true,
        })
        .eq('player.profile.is_demo', false)
        .eq('sport_id', sport.id);

      // Get matches created
      const { count: matchesCreated } = await supabase
        .from('match')
        .select('id', { count: 'exact', head: true })
        .eq('sport_id', sport.id);

      // Get matches completed
      const { count: matchesCompleted } = await supabase
        .from('match')
        .select('id', { count: 'exact', head: true })
        .eq('sport_id', sport.id)
        .not('closed_at', 'is', null);

      // Get active players this week (approximate)
      const { count: activePlayers } = await supabase
        .from('match_participant')
        .select('player_id', { count: 'exact', head: true })
        .gte('created_at', weekAgo);

      stats.push({
        sportId: sport.id,
        sportName: sport.name,
        totalPlayers: playerCount || 0,
        matchesCreated: matchesCreated || 0,
        matchesCompleted: matchesCompleted || 0,
        activePlayersWeek: activePlayers || 0,
      });
    }

    return stats;
  } catch (error) {
    console.error('Error in getSportStatistics:', error);
    return [];
  }
}

/**
 * Get metric trend data
 */
export async function getMetricTrend(
  metricType: string,
  metricName: string,
  days: number = 7,
  sportId?: string
): Promise<MetricTrendPoint[]> {
  try {
    const { data, error } = await supabase.rpc('get_metric_trend', {
      p_metric_type: metricType,
      p_metric_name: metricName,
      p_days: days,
      p_sport_id: sportId || null,
    });

    if (error) {
      console.error('Error fetching metric trend:', error);
      return [];
    }

    if (data) {
      return data.map((row: Record<string, unknown>) => ({
        date: String(row.snapshot_date || ''),
        value: Number(row.metric_value) || 0,
      }));
    }

    return [];
  } catch (error) {
    console.error('Error in getMetricTrend:', error);
    return [];
  }
}

/**
 * Get full KPI summary for dashboard
 */
export async function getKPISummary(): Promise<KPISummary> {
  try {
    const [users, matches, sportStats, onboardingFunnel] = await Promise.all([
      getRealtimeUserStats(),
      getMatchStatistics(),
      getSportStatistics(),
      getOnboardingFunnel(),
    ]);

    return {
      users,
      matches,
      sportStats,
      onboardingFunnel,
    };
  } catch (error) {
    console.error('Error in getKPISummary:', error);
    return {
      users: {
        totalUsers: 0,
        activeToday: 0,
        activeWeek: 0,
        activeMonth: 0,
        newToday: 0,
        newWeek: 0,
      },
      matches: {
        totalMatches: 0,
        scheduledMatches: 0,
        completedMatches: 0,
        cancelledMatches: 0,
        avgParticipants: 0,
      },
      sportStats: [],
      onboardingFunnel: getDefaultOnboardingFunnel(),
    };
  }
}

/**
 * Get analytics snapshots for a date range
 */
export async function getAnalyticsSnapshots(params: {
  startDate: string;
  endDate: string;
  metricType?: string;
  sportId?: string;
}): Promise<AnalyticsSnapshot[]> {
  try {
    let query = supabase
      .from('analytics_snapshot')
      .select('*')
      .gte('snapshot_date', params.startDate)
      .lte('snapshot_date', params.endDate)
      .order('snapshot_date', { ascending: false });

    if (params.metricType) {
      query = query.eq('metric_type', params.metricType);
    }

    if (params.sportId) {
      query = query.eq('sport_id', params.sportId);
    }

    const { data, error } = await query;

    if (error) {
      console.error('Error fetching analytics snapshots:', error);
      return [];
    }

    return (data || []).map(row => ({
      id: row.id,
      snapshotDate: row.snapshot_date,
      sportId: row.sport_id,
      metricType: row.metric_type,
      metricName: row.metric_name,
      metricValue: row.metric_value,
      metricMetadata: row.metric_metadata || {},
      createdAt: row.created_at,
    }));
  } catch (error) {
    console.error('Error in getAnalyticsSnapshots:', error);
    return [];
  }
}

/**
 * Build dashboard widgets from KPI data
 */
export function buildDashboardWidgets(
  kpi: KPISummary,
  trends?: Record<string, MetricTrendPoint[]>
): DashboardWidget[] {
  const widgets: DashboardWidget[] = [];

  // Total Users widget
  widgets.push({
    id: 'total-users',
    title: 'Total Users',
    type: 'number',
    value: kpi.users.totalUsers,
    change: kpi.users.newWeek,
    changeType: kpi.users.newWeek > 0 ? 'increase' : 'neutral',
    trend: trends?.['total-users'],
  });

  // Active Users widget
  widgets.push({
    id: 'active-users',
    title: 'Monthly Active Users',
    type: 'number',
    value: kpi.users.activeMonth,
    change: Math.round((kpi.users.activeMonth / Math.max(kpi.users.totalUsers, 1)) * 100),
    changeType: 'neutral',
    trend: trends?.['active-users'],
  });

  // New Users widget
  widgets.push({
    id: 'new-users',
    title: 'New Users (Week)',
    type: 'number',
    value: kpi.users.newWeek,
    change: kpi.users.newToday,
    changeType: kpi.users.newToday > 0 ? 'increase' : 'neutral',
    trend: trends?.['new-users'],
  });

  // Total Matches widget
  widgets.push({
    id: 'total-matches',
    title: 'Matches (30d)',
    type: 'number',
    value: kpi.matches.totalMatches,
    trend: trends?.['total-matches'],
  });

  // Completion Rate widget
  const completionRate =
    kpi.matches.totalMatches > 0
      ? Math.round((kpi.matches.completedMatches / kpi.matches.totalMatches) * 100)
      : 0;
  widgets.push({
    id: 'completion-rate',
    title: 'Match Completion Rate',
    type: 'percentage',
    value: `${completionRate}%`,
    changeType: completionRate >= 70 ? 'increase' : completionRate >= 50 ? 'neutral' : 'decrease',
    trend: trends?.['completion-rate'],
  });

  // Sport-specific widgets
  for (const sport of kpi.sportStats) {
    widgets.push({
      id: `sport-${sport.sportId}`,
      title: `${sport.sportName} Players`,
      type: 'number',
      value: sport.totalPlayers,
    });
  }

  return widgets;
}

/**
 * Get trend data for all dashboard widgets
 * This fetches historical data to show trends in sparklines
 */
export async function getWidgetTrends(
  days: number = 7
): Promise<Record<string, MetricTrendPoint[]>> {
  const trends: Record<string, MetricTrendPoint[]> = {};

  try {
    // Get total users trend
    const usersTrend = await getUserGrowthTrendInternal(days);
    trends['total-users'] = usersTrend;

    // Get active users trend (estimate from profile activity)
    const activeTrend = await getActiveUsersTrend(days);
    trends['active-users'] = activeTrend;

    // Get new users trend
    const newUsersTrend = await getNewUsersTrend(days);
    trends['new-users'] = newUsersTrend;

    // Get total matches trend
    const matchesTrend = await getMatchesTrend(days);
    trends['total-matches'] = matchesTrend;

    // Get completion rate trend
    const completionTrend = await getCompletionRateTrend(days);
    trends['completion-rate'] = completionTrend;
  } catch (error) {
    console.error('Error fetching widget trends:', error);
  }

  return trends;
}

/**
 * Get user growth trend for the specified number of days (internal use for widget trends)
 */
async function getUserGrowthTrendInternal(days: number): Promise<MetricTrendPoint[]> {
  try {
    const points: MetricTrendPoint[] = [];
    const now = new Date();

    // Get cumulative user count for each day
    for (let i = days - 1; i >= 0; i--) {
      const date = new Date(now);
      date.setDate(date.getDate() - i);
      const dateStr = date.toISOString().split('T')[0];

      const { count } = await supabase
        .from('profile')
        .select('id', { count: 'exact', head: true })
        .eq('is_demo', false)
        .lte('created_at', `${dateStr}T23:59:59.999Z`);

      points.push({
        date: dateStr,
        value: count || 0,
      });
    }

    return points;
  } catch (error) {
    console.error('Error in getUserGrowthTrend:', error);
    return generateMockTrend(days, 100, 150);
  }
}

/**
 * Get active users trend
 */
async function getActiveUsersTrend(days: number): Promise<MetricTrendPoint[]> {
  try {
    const points: MetricTrendPoint[] = [];
    const now = new Date();

    for (let i = days - 1; i >= 0; i--) {
      const date = new Date(now);
      date.setDate(date.getDate() - i);
      const dateStr = date.toISOString().split('T')[0];
      const nextDate = new Date(date);
      nextDate.setDate(nextDate.getDate() + 1);

      // Count unique users active on that day (via match participation, messages, etc.)
      const { count } = await supabase
        .from('player')
        .select('id, profile!player_id_fkey!inner(is_demo)', { count: 'exact', head: true })
        .eq('profile.is_demo', false)
        .gte('last_seen_at', `${dateStr}T00:00:00.000Z`)
        .lt('last_seen_at', `${nextDate.toISOString().split('T')[0]}T00:00:00.000Z`);

      points.push({
        date: dateStr,
        value: count || 0,
      });
    }

    return points;
  } catch (error) {
    console.error('Error in getActiveUsersTrend:', error);
    return generateMockTrend(days, 50, 100);
  }
}

/**
 * Get new users per day trend
 */
async function getNewUsersTrend(days: number): Promise<MetricTrendPoint[]> {
  try {
    const points: MetricTrendPoint[] = [];
    const now = new Date();

    for (let i = days - 1; i >= 0; i--) {
      const date = new Date(now);
      date.setDate(date.getDate() - i);
      const dateStr = date.toISOString().split('T')[0];
      const nextDate = new Date(date);
      nextDate.setDate(nextDate.getDate() + 1);

      const { count } = await supabase
        .from('profile')
        .select('id', { count: 'exact', head: true })
        .eq('is_demo', false)
        .gte('created_at', `${dateStr}T00:00:00.000Z`)
        .lt('created_at', `${nextDate.toISOString().split('T')[0]}T00:00:00.000Z`);

      points.push({
        date: dateStr,
        value: count || 0,
      });
    }

    return points;
  } catch (error) {
    console.error('Error in getNewUsersTrend:', error);
    return generateMockTrend(days, 5, 20);
  }
}

/**
 * Get matches created per day trend
 */
async function getMatchesTrend(days: number): Promise<MetricTrendPoint[]> {
  try {
    const points: MetricTrendPoint[] = [];
    const now = new Date();

    for (let i = days - 1; i >= 0; i--) {
      const date = new Date(now);
      date.setDate(date.getDate() - i);
      const dateStr = date.toISOString().split('T')[0];
      const nextDate = new Date(date);
      nextDate.setDate(nextDate.getDate() + 1);

      const { count } = await supabase
        .from('match')
        .select('id', { count: 'exact', head: true })
        .gte('created_at', `${dateStr}T00:00:00.000Z`)
        .lt('created_at', `${nextDate.toISOString().split('T')[0]}T00:00:00.000Z`);

      points.push({
        date: dateStr,
        value: count || 0,
      });
    }

    return points;
  } catch (error) {
    console.error('Error in getMatchesTrend:', error);
    return generateMockTrend(days, 10, 30);
  }
}

/**
 * Get completion rate trend
 */
async function getCompletionRateTrend(days: number): Promise<MetricTrendPoint[]> {
  try {
    const points: MetricTrendPoint[] = [];
    const now = new Date();

    for (let i = days - 1; i >= 0; i--) {
      const date = new Date(now);
      date.setDate(date.getDate() - i);
      const dateStr = date.toISOString().split('T')[0];
      const nextDate = new Date(date);
      nextDate.setDate(nextDate.getDate() + 1);

      // Count total matches for the day
      const { count: totalMatches } = await supabase
        .from('match')
        .select('id', { count: 'exact', head: true })
        .gte('match_date', dateStr)
        .lt('match_date', nextDate.toISOString().split('T')[0]);

      // Count completed matches for the day
      const { count: completedMatches } = await supabase
        .from('match')
        .select('id', { count: 'exact', head: true })
        .gte('match_date', dateStr)
        .lt('match_date', nextDate.toISOString().split('T')[0])
        .not('closed_at', 'is', null);

      const rate =
        totalMatches && totalMatches > 0
          ? Math.round(((completedMatches || 0) / totalMatches) * 100)
          : 0;

      points.push({
        date: dateStr,
        value: rate,
      });
    }

    return points;
  } catch (error) {
    console.error('Error in getCompletionRateTrend:', error);
    return generateMockTrend(days, 60, 90);
  }
}

/**
 * Generate mock trend data (fallback when database queries fail)
 */
function generateMockTrend(days: number, minVal: number, maxVal: number): MetricTrendPoint[] {
  const points: MetricTrendPoint[] = [];
  const now = new Date();
  let value = Math.floor((minVal + maxVal) / 2);

  for (let i = days - 1; i >= 0; i--) {
    const date = new Date(now);
    date.setDate(date.getDate() - i);
    const dateStr = date.toISOString().split('T')[0];

    // Random walk with bounds
    const change = Math.floor(Math.random() * 10) - 5;
    value = Math.max(minVal, Math.min(maxVal, value + change));

    points.push({
      date: dateStr,
      value,
    });
  }

  return points;
}

// =============================================================================
// PHASE 1 - RPC FUNCTION WRAPPERS
// =============================================================================

/** Onboarding funnel data from RPC */
export interface OnboardingFunnelRPC {
  stepName: string;
  usersCount: number;
  completionRate: number;
  avgTimeSeconds: number | null;
}

/** Retention cohort data from RPC */
export interface RetentionCohort {
  cohortWeek: string;
  weekNumber: number;
  retainedUsers: number;
  retentionRate: number;
}

/** Match analytics data from RPC */
export interface MatchAnalyticsRPC {
  date: string;
  matchesCreated: number;
  matchesCompleted: number;
  completionRate: number;
  avgParticipants: number;
  cancellationRate: number;
}

/** Sport distribution data from RPC */
export interface SportDistribution {
  sportId: string;
  sportName: string;
  userCount: number;
  percentage: number;
}

/** User growth trend data from RPC */
export interface UserGrowthTrend {
  periodStart: string;
  newUsers: number;
  cumulativeUsers: number;
  growthRate: number;
}

/**
 * Get onboarding funnel data via RPC
 * Uses new database function for accurate aggregations
 */
export async function getOnboardingFunnelRPC(
  startDate: Date,
  endDate: Date
): Promise<OnboardingFunnelRPC[]> {
  try {
    const { data, error } = await supabase.rpc('get_onboarding_funnel', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
    });

    if (error) {
      console.error('Error in getOnboardingFunnelRPC:', error);
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      stepName: row.step_name as string,
      usersCount: Number(row.users_count) || 0,
      completionRate: Number(row.completion_rate) || 0,
      avgTimeSeconds: row.avg_time_seconds ? Number(row.avg_time_seconds) : null,
    }));
  } catch (error) {
    console.error('Error in getOnboardingFunnelRPC:', error);
    return [];
  }
}

/**
 * Get user retention cohort data via RPC
 */
export async function getRetentionCohort(cohortWeeks: number = 12): Promise<RetentionCohort[]> {
  try {
    const { data, error } = await supabase.rpc('get_retention_cohort', {
      p_cohort_weeks: cohortWeeks,
    });

    if (error) {
      console.error('Error in getRetentionCohort:', error);
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      cohortWeek: row.cohort_week as string,
      weekNumber: Number(row.week_number) || 0,
      retainedUsers: Number(row.retained_users) || 0,
      retentionRate: Number(row.retention_rate) || 0,
    }));
  } catch (error) {
    console.error('Error in getRetentionCohort:', error);
    return [];
  }
}

/**
 * Get match analytics data via RPC
 */
export async function getMatchAnalyticsRPC(
  startDate: Date,
  endDate: Date,
  sportId?: string
): Promise<MatchAnalyticsRPC[]> {
  try {
    const { data, error } = await supabase.rpc('get_match_analytics', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
      p_sport_id: sportId || null,
    });

    if (error) {
      console.error('Error in getMatchAnalyticsRPC:', error);
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      date: row.date as string,
      matchesCreated: Number(row.matches_created) || 0,
      matchesCompleted: Number(row.matches_completed) || 0,
      completionRate: Number(row.completion_rate) || 0,
      avgParticipants: Number(row.avg_participants) || 0,
      cancellationRate: Number(row.cancellation_rate) || 0,
    }));
  } catch (error) {
    console.error('Error in getMatchAnalyticsRPC:', error);
    return [];
  }
}

/**
 * Get sport distribution data via RPC
 */
export async function getSportDistribution(
  startDate?: Date,
  endDate?: Date
): Promise<SportDistribution[]> {
  try {
    const { data, error } = await supabase.rpc('get_sport_distribution', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getSportDistribution:', error);
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      sportId: row.sport_id as string,
      sportName: row.sport_name as string,
      userCount: Number(row.user_count) || 0,
      percentage: Number(row.percentage) || 0,
    }));
  } catch (error) {
    console.error('Error in getSportDistribution:', error);
    return [];
  }
}

/**
 * Get user growth trend data via RPC
 */
export async function getUserGrowthTrend(
  startDate: Date,
  endDate: Date,
  interval: 'day' | 'week' | 'month' = 'day'
): Promise<UserGrowthTrend[]> {
  try {
    const { data, error } = await supabase.rpc('get_user_growth_trend', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
      p_interval: interval,
    });

    if (error) {
      console.error('Error in getUserGrowthTrend:', error);
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      periodStart: row.period_start ? String(row.period_start).split('T')[0] : '',
      newUsers: Number(row.new_users) || 0,
      cumulativeUsers: Number(row.cumulative_users) || 0,
      growthRate: Number(row.growth_rate) || 0,
    }));
  } catch (error) {
    console.error('Error in getUserGrowthTrend:', error);
    return [];
  }
}

// =============================================================================
// PHASE 3 - ENGAGEMENT & MESSAGING ANALYTICS
// =============================================================================

/** Session metrics data */
export interface SessionMetrics {
  date: string;
  sessionsCount: number;
  avgSessionDuration: number;
  screensPerSession: number;
  bounceRate: number;
}

/** Feature adoption data */
export interface FeatureAdoption {
  featureName: string;
  usersAdopted: number;
  adoptionRate: number;
  avgUsageCount: number;
}

/** Screen analytics data */
export interface ScreenAnalytics {
  screenName: string;
  totalViews: number;
  uniqueViews: number;
  avgTimeOnScreen: number;
  bounceRate: number;
}

/** Message volume data */
export interface MessageVolume {
  date: string;
  totalMessages: number;
  directMessages: number;
  groupMessages: number;
  matchMessages: number;
}

/** Conversation health data */
export interface ConversationHealth {
  activeConversations: number;
  totalConversations: number;
  responseRate: number;
  avgResponseTimeMinutes: number;
  conversationsWithActivity: number;
}

/** User engagement distribution */
export interface EngagementDistribution {
  bucket: string;
  userCount: number;
  percentage: number;
}

/** Match chat adoption data */
export interface MatchChatAdoption {
  matchesWithChat: number;
  totalEligibleMatches: number;
  adoptionRate: number;
  avgMessagesPerMatch: number;
}

/**
 * Get session metrics via RPC
 */
export async function getSessionMetrics(startDate: Date, endDate: Date): Promise<SessionMetrics[]> {
  try {
    const { data, error } = await supabase.rpc('get_session_metrics', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
    });

    if (error) {
      console.error('Error in getSessionMetrics:', error);
      // Return mock data for development
      return generateMockSessionMetrics(startDate, endDate);
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      date: row.date as string,
      sessionsCount: Number(row.sessions_count) || 0,
      avgSessionDuration: Number(row.avg_session_duration) || 0,
      screensPerSession: Number(row.screens_per_session) || 0,
      bounceRate: Number(row.bounce_rate) || 0,
    }));
  } catch (error) {
    console.error('Error in getSessionMetrics:', error);
    return generateMockSessionMetrics(startDate, endDate);
  }
}

/**
 * Generate mock session metrics for development
 */
function generateMockSessionMetrics(startDate: Date, endDate: Date): SessionMetrics[] {
  const metrics: SessionMetrics[] = [];
  const current = new Date(startDate);

  while (current <= endDate) {
    metrics.push({
      date: current.toISOString().split('T')[0],
      sessionsCount: Math.floor(Math.random() * 500) + 200,
      avgSessionDuration: Math.floor(Math.random() * 300) + 120,
      screensPerSession: Math.round((Math.random() * 8 + 3) * 10) / 10,
      bounceRate: Math.round((Math.random() * 30 + 10) * 10) / 10,
    });
    current.setDate(current.getDate() + 1);
  }

  return metrics;
}

/**
 * Get feature adoption rates via RPC
 */
export async function getFeatureAdoption(
  startDate?: Date,
  endDate?: Date
): Promise<FeatureAdoption[]> {
  try {
    const { data, error } = await supabase.rpc('get_feature_adoption', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getFeatureAdoption:', error);
      return getDefaultFeatureAdoption();
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      featureName: row.feature_name as string,
      usersAdopted: Number(row.users_adopted) || 0,
      adoptionRate: Number(row.adoption_rate) || 0,
      avgUsageCount: Number(row.avg_usage_count) || 0,
    }));
  } catch (error) {
    console.error('Error in getFeatureAdoption:', error);
    return getDefaultFeatureAdoption();
  }
}

/**
 * Default feature adoption data
 */
function getDefaultFeatureAdoption(): FeatureAdoption[] {
  return [
    { featureName: 'match_creation', usersAdopted: 780, adoptionRate: 78, avgUsageCount: 4.2 },
    { featureName: 'messaging', usersAdopted: 650, adoptionRate: 65, avgUsageCount: 12.5 },
    { featureName: 'player_directory', usersAdopted: 520, adoptionRate: 52, avgUsageCount: 8.1 },
    { featureName: 'groups_networks', usersAdopted: 450, adoptionRate: 45, avgUsageCount: 2.3 },
    { featureName: 'rating_verification', usersAdopted: 320, adoptionRate: 32, avgUsageCount: 1.8 },
    { featureName: 'match_sharing', usersAdopted: 280, adoptionRate: 28, avgUsageCount: 1.2 },
  ];
}

/**
 * Get most viewed screens via RPC
 */
export async function getScreenAnalytics(
  startDate?: Date,
  endDate?: Date,
  limit: number = 20
): Promise<ScreenAnalytics[]> {
  try {
    const { data, error } = await supabase.rpc('get_screen_analytics', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
      p_limit: limit,
    });

    if (error) {
      console.error('Error in getScreenAnalytics:', error);
      return getDefaultScreenAnalytics();
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      screenName: row.screen_name as string,
      totalViews: Number(row.total_views) || 0,
      uniqueViews: Number(row.unique_views) || 0,
      avgTimeOnScreen: Number(row.avg_time_on_screen) || 0,
      bounceRate: Number(row.bounce_rate) || 0,
    }));
  } catch (error) {
    console.error('Error in getScreenAnalytics:', error);
    return getDefaultScreenAnalytics();
  }
}

/**
 * Default screen analytics data
 */
function getDefaultScreenAnalytics(): ScreenAnalytics[] {
  return [
    {
      screenName: 'Home',
      totalViews: 15420,
      uniqueViews: 4521,
      avgTimeOnScreen: 45,
      bounceRate: 12,
    },
    {
      screenName: 'MatchList',
      totalViews: 12350,
      uniqueViews: 3842,
      avgTimeOnScreen: 62,
      bounceRate: 8,
    },
    {
      screenName: 'MatchDetail',
      totalViews: 9870,
      uniqueViews: 3215,
      avgTimeOnScreen: 95,
      bounceRate: 15,
    },
    {
      screenName: 'Messages',
      totalViews: 8540,
      uniqueViews: 2890,
      avgTimeOnScreen: 120,
      bounceRate: 5,
    },
    {
      screenName: 'PlayerDirectory',
      totalViews: 7230,
      uniqueViews: 2456,
      avgTimeOnScreen: 78,
      bounceRate: 18,
    },
    {
      screenName: 'Profile',
      totalViews: 6890,
      uniqueViews: 3210,
      avgTimeOnScreen: 55,
      bounceRate: 22,
    },
    {
      screenName: 'PlayerProfile',
      totalViews: 5670,
      uniqueViews: 2134,
      avgTimeOnScreen: 68,
      bounceRate: 25,
    },
    {
      screenName: 'CreateMatch',
      totalViews: 4520,
      uniqueViews: 1890,
      avgTimeOnScreen: 180,
      bounceRate: 35,
    },
    {
      screenName: 'Groups',
      totalViews: 3890,
      uniqueViews: 1567,
      avgTimeOnScreen: 42,
      bounceRate: 28,
    },
    {
      screenName: 'Settings',
      totalViews: 2340,
      uniqueViews: 1890,
      avgTimeOnScreen: 35,
      bounceRate: 45,
    },
  ];
}

/**
 * Get message volume trend via RPC
 */
export async function getMessageVolume(startDate: Date, endDate: Date): Promise<MessageVolume[]> {
  try {
    const { data, error } = await supabase.rpc('get_message_volume', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
    });

    if (error) {
      console.error('Error in getMessageVolume:', error);
      return generateMockMessageVolume(startDate, endDate);
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      date: row.date as string,
      totalMessages: Number(row.total_messages) || 0,
      directMessages: Number(row.direct_messages) || 0,
      groupMessages: Number(row.group_messages) || 0,
      matchMessages: Number(row.match_messages) || 0,
    }));
  } catch (error) {
    console.error('Error in getMessageVolume:', error);
    return generateMockMessageVolume(startDate, endDate);
  }
}

/**
 * Generate mock message volume data
 */
function generateMockMessageVolume(startDate: Date, endDate: Date): MessageVolume[] {
  const volumes: MessageVolume[] = [];
  const current = new Date(startDate);

  while (current <= endDate) {
    const total = Math.floor(Math.random() * 800) + 200;
    const direct = Math.floor(total * (0.5 + Math.random() * 0.2));
    const group = Math.floor((total - direct) * (0.4 + Math.random() * 0.2));
    const match = total - direct - group;

    volumes.push({
      date: current.toISOString().split('T')[0],
      totalMessages: total,
      directMessages: direct,
      groupMessages: group,
      matchMessages: match,
    });
    current.setDate(current.getDate() + 1);
  }

  return volumes;
}

/**
 * Get conversation health metrics via RPC
 */
export async function getConversationHealth(): Promise<ConversationHealth> {
  try {
    const { data, error } = await supabase.rpc('get_conversation_health');

    if (error) {
      console.error('Error in getConversationHealth:', error);
      return getDefaultConversationHealth();
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        activeConversations: Number(row.active_conversations) || 0,
        totalConversations: Number(row.total_conversations) || 0,
        responseRate: Number(row.response_rate) || 0,
        avgResponseTimeMinutes: Number(row.avg_response_time_minutes) || 0,
        conversationsWithActivity: Number(row.conversations_with_activity) || 0,
      };
    }

    return getDefaultConversationHealth();
  } catch (error) {
    console.error('Error in getConversationHealth:', error);
    return getDefaultConversationHealth();
  }
}

/**
 * Default conversation health data
 */
function getDefaultConversationHealth(): ConversationHealth {
  return {
    activeConversations: 1245,
    totalConversations: 3567,
    responseRate: 78.5,
    avgResponseTimeMinutes: 42,
    conversationsWithActivity: 892,
  };
}

/**
 * Get user engagement distribution via RPC
 */
export async function getEngagementDistribution(): Promise<EngagementDistribution[]> {
  try {
    const { data, error } = await supabase.rpc('get_engagement_distribution');

    if (error) {
      console.error('Error in getEngagementDistribution:', error);
      return getDefaultEngagementDistribution();
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      bucket: row.bucket as string,
      userCount: Number(row.user_count) || 0,
      percentage: Number(row.percentage) || 0,
    }));
  } catch (error) {
    console.error('Error in getEngagementDistribution:', error);
    return getDefaultEngagementDistribution();
  }
}

/**
 * Default engagement distribution data
 */
function getDefaultEngagementDistribution(): EngagementDistribution[] {
  return [
    { bucket: '0 messages', userCount: 450, percentage: 25 },
    { bucket: '1-5 messages', userCount: 540, percentage: 30 },
    { bucket: '6-20 messages', userCount: 360, percentage: 20 },
    { bucket: '21-50 messages', userCount: 270, percentage: 15 },
    { bucket: '51-100 messages', userCount: 126, percentage: 7 },
    { bucket: '100+ messages', userCount: 54, percentage: 3 },
  ];
}

/**
 * Get match chat adoption metrics via RPC
 */
export async function getMatchChatAdoption(
  startDate?: Date,
  endDate?: Date
): Promise<MatchChatAdoption> {
  try {
    const { data, error } = await supabase.rpc('get_match_chat_adoption', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getMatchChatAdoption:', error);
      return getDefaultMatchChatAdoption();
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        matchesWithChat: Number(row.matches_with_chat) || 0,
        totalEligibleMatches: Number(row.total_eligible_matches) || 0,
        adoptionRate: Number(row.adoption_rate) || 0,
        avgMessagesPerMatch: Number(row.avg_messages_per_match) || 0,
      };
    }

    return getDefaultMatchChatAdoption();
  } catch (error) {
    console.error('Error in getMatchChatAdoption:', error);
    return getDefaultMatchChatAdoption();
  }
}

/**
 * Default match chat adoption data
 */
function getDefaultMatchChatAdoption(): MatchChatAdoption {
  return {
    matchesWithChat: 2456,
    totalEligibleMatches: 3890,
    adoptionRate: 63.1,
    avgMessagesPerMatch: 8.4,
  };
}

// =============================================================================
// PHASE 4 - TRUST & SAFETY ANALYTICS TYPES
// =============================================================================

/** Rating distribution per sport */
export interface RatingDistribution {
  sportId: string;
  sportName: string;
  buckets: {
    range: string;
    count: number;
    percentage: number;
  }[];
}

/** Certification funnel step */
export interface CertificationFunnelStep {
  stage: string;
  count: number;
  percentage: number;
}

/** Reputation score distribution bucket */
export interface ReputationDistribution {
  tier: 'excellent' | 'good' | 'fair' | 'poor';
  scoreRange: string;
  count: number;
  percentage: number;
}

/** Reputation event data point */
export interface ReputationEventData {
  date: string;
  positiveEvents: number;
  negativeEvents: number;
  eventTypes: {
    type: string;
    count: number;
  }[];
}

/** Peer rating activity metrics */
export interface PeerRatingActivity {
  requestsSent: number;
  requestsCompleted: number;
  completionRate: number;
  avgRatingDifference: number;
  referenceSupportRate: number;
}

/** Report volume data point */
export interface ReportVolume {
  date: string;
  reportCount: number;
  resolvedCount: number;
  resolutionRate: number;
}

/** Report type distribution */
export interface ReportTypeDistribution {
  type: string;
  count: number;
  percentage: number;
  priority: 'high' | 'medium' | 'low';
}

/** Resolution metrics */
export interface ResolutionMetrics {
  avgResolutionTimeHours: number;
  withinSlaPercent: number;
  escalationRate: number;
  openReports: number;
  slaTargetHours: number;
}

/** Ban statistics */
export interface BanStatistics {
  activeBans: number;
  temporaryBans: number;
  permanentBans: number;
  recidivismRate: number;
  bansThisMonth: number;
  unbansThisMonth: number;
}

/** Feedback sentiment item */
export interface FeedbackSentiment {
  category: string;
  bugReports: number;
  featureRequests: number;
  status: {
    open: number;
    inProgress: number;
    resolved: number;
  };
}

// =============================================================================
// PHASE 4 - RATING & REPUTATION ANALYTICS
// =============================================================================

/**
 * Get rating distribution per sport
 */
/**
 * Aggregate persona/demographics snapshot for the admin Users tab.
 * One `get_user_demographics` RPC returns a jsonb payload of aggregate-only
 * counts; we normalise the snake_case keys to the camelCase shape above.
 */
export async function getUserDemographics(): Promise<UserDemographics | null> {
  try {
    const { data, error } = await supabase.rpc('get_user_demographics');
    if (error) {
      console.error('Error in getUserDemographics:', error);
      return null;
    }
    if (!data) return null;

    const raw = data as Record<string, unknown>;
    const num = (v: unknown): number => Number(v) || 0;
    const counts = (arr: unknown, labelKey: string): DemographicCount[] =>
      Array.isArray(arr)
        ? arr.map(r => {
            const row = r as Record<string, unknown>;
            return { label: String(row[labelKey] ?? ''), count: num(row.count) };
          })
        : [];

    const t = (raw.totals ?? {}) as Record<string, unknown>;
    const eng = (raw.engagement ?? {}) as Record<string, unknown>;
    const ref = (raw.referred ?? {}) as Record<string, unknown>;

    return {
      totals: {
        profiles: num(t.profiles),
        players: num(t.players),
        onboarded: num(t.onboarded),
        activeToday: num(t.active_today),
        activeWeek: num(t.active_week),
        activeMonth: num(t.active_month),
        newWeek: num(t.new_week),
        newMonth: num(t.new_month),
      },
      signupsByWeek: Array.isArray(raw.signups_by_week)
        ? (raw.signups_by_week as Record<string, unknown>[]).map(r => ({
            week: String(r.week ?? ''),
            count: num(r.count),
          }))
        : [],
      ageBands: counts(raw.age_bands, 'bucket'),
      gender: counts(raw.gender, 'bucket'),
      locale: counts(raw.locale, 'bucket'),
      geography: counts(raw.geography, 'zone'),
      topCities: counts(raw.top_cities, 'city'),
      sports: counts(raw.sports, 'sport'),
      skillLevels: Array.isArray(raw.skill_levels)
        ? (raw.skill_levels as Record<string, unknown>[]).map(r => ({
            sport: String(r.sport ?? ''),
            skill: String(r.skill ?? ''),
            count: num(r.count),
          }))
        : [],
      ratingHistogram: Array.isArray(raw.rating_histogram)
        ? (raw.rating_histogram as Record<string, unknown>[]).map(r => ({
            sport: String(r.sport ?? ''),
            label: String(r.label ?? ''),
            value: num(r.value),
            count: num(r.count),
          }))
        : [],
      matchType: counts(raw.match_type, 'bucket'),
      matchDuration: counts(raw.match_duration, 'bucket'),
      playingHand: counts(raw.playing_hand, 'bucket'),
      gamesPlayed: counts(raw.games_played, 'bucket'),
      engagement: {
        everCheckedIn: num(eng.ever_checked_in),
        activeStreaks: num(eng.active_streaks),
        avgActiveStreak: num(eng.avg_active_streak),
        maxStreak: num(eng.max_streak),
        haveFavFacility: num(eng.have_fav_facility),
        haveAvailability: num(eng.have_availability),
        autoInviteOn: num(eng.auto_invite_on),
      },
      acquisition: counts(raw.acquisition, 'channel'),
      referred: {
        referred: num(ref.referred),
        notReferred: num(ref.not_referred),
      },
    };
  } catch (error) {
    console.error('Error in getUserDemographics:', error);
    return null;
  }
}

export async function getRatingDistribution(sportId?: string): Promise<RatingDistribution[]> {
  try {
    const { data, error } = await supabase.rpc('get_rating_distribution', {
      p_sport_id: sportId || null,
    });

    if (error) {
      console.error('Error in getRatingDistribution:', error);
      return getDefaultRatingDistribution();
    }

    if (data && data.length > 0) {
      // Transform grouped data
      const sportMap = new Map<string, RatingDistribution>();

      data.forEach(
        (row: {
          sport_id: string;
          sport_name: string;
          rating_range: string;
          player_count: number;
          percentage: number;
        }) => {
          if (!sportMap.has(row.sport_id)) {
            sportMap.set(row.sport_id, {
              sportId: row.sport_id,
              sportName: row.sport_name,
              buckets: [],
            });
          }
          sportMap.get(row.sport_id)!.buckets.push({
            range: row.rating_range,
            count: Number(row.player_count) || 0,
            percentage: Number(row.percentage) || 0,
          });
        }
      );

      return Array.from(sportMap.values());
    }

    return getDefaultRatingDistribution();
  } catch (error) {
    console.error('Error in getRatingDistribution:', error);
    return getDefaultRatingDistribution();
  }
}

/**
 * Default rating distribution data
 */
function getDefaultRatingDistribution(): RatingDistribution[] {
  return [
    {
      sportId: 'tennis',
      sportName: 'Tennis',
      buckets: [
        { range: '1.0-2.0', count: 120, percentage: 12 },
        { range: '2.5-3.0', count: 280, percentage: 28 },
        { range: '3.5-4.0', count: 420, percentage: 42 },
        { range: '4.5-5.0', count: 150, percentage: 15 },
        { range: '5.5+', count: 30, percentage: 3 },
      ],
    },
    {
      sportId: 'pickleball',
      sportName: 'Pickleball',
      buckets: [
        { range: '1.0-2.0', count: 180, percentage: 18 },
        { range: '2.5-3.0', count: 350, percentage: 35 },
        { range: '3.5-4.0', count: 320, percentage: 32 },
        { range: '4.5-5.0', count: 120, percentage: 12 },
        { range: '5.5+', count: 30, percentage: 3 },
      ],
    },
  ];
}

/**
 * Get certification funnel data
 */
export async function getCertificationFunnel(): Promise<CertificationFunnelStep[]> {
  try {
    const { data, error } = await supabase.rpc('get_certification_funnel');

    if (error) {
      console.error('Error in getCertificationFunnel:', error);
      return getDefaultCertificationFunnel();
    }

    if (data && data.length > 0) {
      return data.map((row: { stage: string; user_count: number; percentage: number }) => ({
        stage: row.stage,
        count: Number(row.user_count) || 0,
        percentage: Number(row.percentage) || 0,
      }));
    }

    return getDefaultCertificationFunnel();
  } catch (error) {
    console.error('Error in getCertificationFunnel:', error);
    return getDefaultCertificationFunnel();
  }
}

/**
 * Default certification funnel data
 */
function getDefaultCertificationFunnel(): CertificationFunnelStep[] {
  return [
    { stage: 'Self-Declared', count: 1000, percentage: 100 },
    { stage: 'Proof Submitted', count: 580, percentage: 58 },
    { stage: 'Proof Approved', count: 420, percentage: 42 },
    { stage: 'Peer Verified', count: 350, percentage: 35 },
    { stage: 'Fully Certified', count: 280, percentage: 28 },
  ];
}

/**
 * Get reputation score distribution
 */
export async function getReputationDistribution(): Promise<ReputationDistribution[]> {
  try {
    const { data, error } = await supabase.rpc('get_reputation_distribution');

    if (error) {
      console.error('Error in getReputationDistribution:', error);
      return getDefaultReputationDistribution();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: { tier: string; score_range: string; player_count: number; percentage: number }) => ({
          tier: row.tier as ReputationDistribution['tier'],
          scoreRange: row.score_range,
          count: Number(row.player_count) || 0,
          percentage: Number(row.percentage) || 0,
        })
      );
    }

    return getDefaultReputationDistribution();
  } catch (error) {
    console.error('Error in getReputationDistribution:', error);
    return getDefaultReputationDistribution();
  }
}

/**
 * Default reputation distribution data
 */
function getDefaultReputationDistribution(): ReputationDistribution[] {
  return [
    { tier: 'excellent', scoreRange: '4.5-5.0', count: 890, percentage: 44.5 },
    { tier: 'good', scoreRange: '3.5-4.4', count: 720, percentage: 36.0 },
    { tier: 'fair', scoreRange: '2.5-3.4', count: 310, percentage: 15.5 },
    { tier: 'poor', scoreRange: '0-2.4', count: 80, percentage: 4.0 },
  ];
}

/**
 * Get reputation events over time
 */
export async function getReputationEvents(
  startDate?: Date,
  endDate?: Date
): Promise<ReputationEventData[]> {
  try {
    const { data, error } = await supabase.rpc('get_reputation_events', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getReputationEvents:', error);
      return getDefaultReputationEvents();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          event_date: string;
          positive_count: number;
          negative_count: number;
          event_types: { type: string; count: number }[];
        }) => ({
          date: row.event_date,
          positiveEvents: Number(row.positive_count) || 0,
          negativeEvents: Number(row.negative_count) || 0,
          eventTypes: row.event_types || [],
        })
      );
    }

    return getDefaultReputationEvents();
  } catch (error) {
    console.error('Error in getReputationEvents:', error);
    return getDefaultReputationEvents();
  }
}

/**
 * Default reputation events data
 */
function getDefaultReputationEvents(): ReputationEventData[] {
  const events: ReputationEventData[] = [];
  const now = new Date();

  for (let i = 29; i >= 0; i--) {
    const date = new Date(now);
    date.setDate(date.getDate() - i);
    events.push({
      date: date.toISOString().split('T')[0],
      positiveEvents: Math.floor(Math.random() * 50) + 30,
      negativeEvents: Math.floor(Math.random() * 15) + 5,
      eventTypes: [
        { type: 'match_completion', count: Math.floor(Math.random() * 30) + 15 },
        { type: 'positive_feedback', count: Math.floor(Math.random() * 20) + 10 },
        { type: 'no_show', count: Math.floor(Math.random() * 8) + 2 },
        { type: 'dispute', count: Math.floor(Math.random() * 5) + 1 },
      ],
    });
  }

  return events;
}

/**
 * Get peer rating activity metrics
 */
export async function getPeerRatingActivity(): Promise<PeerRatingActivity> {
  try {
    const { data, error } = await supabase.rpc('get_peer_rating_activity');

    if (error) {
      console.error('Error in getPeerRatingActivity:', error);
      return getDefaultPeerRatingActivity();
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        requestsSent: Number(row.requests_sent) || 0,
        requestsCompleted: Number(row.requests_completed) || 0,
        completionRate: Number(row.completion_rate) || 0,
        avgRatingDifference: Number(row.avg_rating_difference) || 0,
        referenceSupportRate: Number(row.reference_support_rate) || 0,
      };
    }

    return getDefaultPeerRatingActivity();
  } catch (error) {
    console.error('Error in getPeerRatingActivity:', error);
    return getDefaultPeerRatingActivity();
  }
}

/**
 * Default peer rating activity data
 */
function getDefaultPeerRatingActivity(): PeerRatingActivity {
  return {
    requestsSent: 1247,
    requestsCompleted: 892,
    completionRate: 71.5,
    avgRatingDifference: 0.3,
    referenceSupportRate: 84.2,
  };
}

// =============================================================================
// PHASE 4 - MODERATION ANALYTICS
// =============================================================================

/**
 * Get report volume over time
 */
export async function getReportVolume(startDate?: Date, endDate?: Date): Promise<ReportVolume[]> {
  try {
    const { data, error } = await supabase.rpc('get_report_volume', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getReportVolume:', error);
      return []; // Return empty array, not fake data
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          date: string;
          reports_created: number; // RPC column name
          reports_resolved: number; // RPC column name
          resolution_rate: number;
        }) => ({
          date: row.date,
          reportCount: Number(row.reports_created) || 0,
          resolvedCount: Number(row.reports_resolved) || 0,
          resolutionRate: Number(row.resolution_rate) || 0,
        })
      );
    }

    return []; // Return empty array when no data
  } catch (error) {
    console.error('Error in getReportVolume:', error);
    return [];
  }
}

/**
 * Default report volume data
 */
function getDefaultReportVolume(): ReportVolume[] {
  const volumes: ReportVolume[] = [];
  const now = new Date();

  for (let i = 29; i >= 0; i--) {
    const date = new Date(now);
    date.setDate(date.getDate() - i);
    const reportCount = Math.floor(Math.random() * 20) + 5;
    const resolvedCount = Math.floor(reportCount * (0.7 + Math.random() * 0.25));
    volumes.push({
      date: date.toISOString().split('T')[0],
      reportCount,
      resolvedCount,
      resolutionRate: Math.round((resolvedCount / reportCount) * 100),
    });
  }

  return volumes;
}

/**
 * Get report types distribution
 */
export async function getReportTypes(): Promise<ReportTypeDistribution[]> {
  try {
    const { data, error } = await supabase.rpc('get_report_types');

    if (error) {
      console.error('Error in getReportTypes:', error);
      return []; // Return empty array on error, not fake data
    }

    if (data && data.length > 0) {
      // Import priority derivation from report type
      const { getReportTypePriority } = await import('../reports/reportService');

      return data.map(
        (row: {
          report_type: string;
          count: number; // RPC returns 'count', not 'report_count'
          percentage: number;
        }) => ({
          type: row.report_type || 'Unknown',
          count: Number(row.count) || 0,
          percentage: Number(row.percentage) || 0,
          // Derive priority from report type instead of relying on DB value
          priority: getReportTypePriority(row.report_type),
        })
      );
    }

    return []; // Return empty array when no data, not fake defaults
  } catch (error) {
    console.error('Error in getReportTypes:', error);
    return [];
  }
}

/**
 * Default report types data (matches getReportTypePriority mapping)
 */
function getDefaultReportTypes(): ReportTypeDistribution[] {
  return [
    { type: 'no_show', count: 145, percentage: 35, priority: 'low' },
    { type: 'harassment', count: 82, percentage: 20, priority: 'high' },
    { type: 'cheating', count: 62, percentage: 15, priority: 'medium' },
    { type: 'inappropriate_content', count: 54, percentage: 13, priority: 'medium' },
    { type: 'spam', count: 41, percentage: 10, priority: 'low' },
    { type: 'other', count: 29, percentage: 7, priority: 'low' },
  ];
}

/**
 * Get resolution metrics
 */
export async function getResolutionMetrics(): Promise<ResolutionMetrics> {
  const emptyMetrics: ResolutionMetrics = {
    avgResolutionTimeHours: 0,
    withinSlaPercent: 0,
    escalationRate: 0,
    openReports: 0,
    slaTargetHours: 24,
  };

  try {
    const { data, error } = await supabase.rpc('get_resolution_metrics');

    if (error) {
      console.error('Error in getResolutionMetrics:', error);
      return emptyMetrics;
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        // Map RPC column names to service interface
        avgResolutionTimeHours: Number(row.avg_resolution_hours) || 0,
        withinSlaPercent: Number(row.resolved_within_sla_rate) || 0,
        escalationRate: Number(row.escalation_rate) || 0,
        openReports: Number(row.pending_reports) || 0,
        slaTargetHours: 24, // Hardcoded SLA target
      };
    }

    return emptyMetrics;
  } catch (error) {
    console.error('Error in getResolutionMetrics:', error);
    return emptyMetrics;
  }
}

/**
 * Default resolution metrics data
 */
function getDefaultResolutionMetrics(): ResolutionMetrics {
  return {
    avgResolutionTimeHours: 18.5,
    withinSlaPercent: 76.3,
    escalationRate: 12.5,
    openReports: 23,
    slaTargetHours: 24,
  };
}

/**
 * Get ban statistics
 */
export async function getBanStatistics(): Promise<BanStatistics> {
  const emptyStats: BanStatistics = {
    activeBans: 0,
    temporaryBans: 0,
    permanentBans: 0,
    recidivismRate: 0,
    bansThisMonth: 0,
    unbansThisMonth: 0,
  };

  try {
    const { data, error } = await supabase.rpc('get_ban_statistics');

    if (error) {
      console.error('Error in getBanStatistics:', error);
      return emptyStats;
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        // Map RPC column names to service interface
        activeBans: Number(row.total_active_bans) || 0,
        temporaryBans: Number(row.temporary_bans) || 0,
        permanentBans: Number(row.permanent_bans) || 0,
        recidivismRate: Number(row.recidivism_rate) || 0,
        bansThisMonth: Number(row.bans_this_month) || 0,
        unbansThisMonth: 0, // Not tracked in RPC
      };
    }

    return emptyStats;
  } catch (error) {
    console.error('Error in getBanStatistics:', error);
    return emptyStats;
  }
}

/**
 * Default ban statistics data
 */
function getDefaultBanStatistics(): BanStatistics {
  return {
    activeBans: 47,
    temporaryBans: 32,
    permanentBans: 15,
    recidivismRate: 8.5,
    bansThisMonth: 12,
    unbansThisMonth: 8,
  };
}

/**
 * Get feedback sentiment analysis (grouped by app module)
 */
export async function getFeedbackSentiment(): Promise<FeedbackSentiment[]> {
  // Module key to display name mapping
  const moduleDisplayNames: Record<string, string> = {
    match_features: 'Match Features',
    profile_settings: 'Profile & Settings',
    messaging: 'Messaging',
    rating_system: 'Rating System',
    player_directory: 'Player Directory',
    notifications: 'Notifications',
    performance: 'Performance',
    other: 'Other',
  };

  try {
    const { data, error } = await supabase.rpc('get_feedback_sentiment');

    if (error) {
      console.error('Error in getFeedbackSentiment:', error);
      return []; // Return empty array, not fake data
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          category: string;
          bug_reports: number;
          feature_requests: number;
          open_count: number;
          in_progress_count: number;
          resolved_count: number;
        }) => ({
          // Convert module key to human-readable display name
          category: moduleDisplayNames[row.category] || row.category,
          bugReports: Number(row.bug_reports) || 0,
          featureRequests: Number(row.feature_requests) || 0,
          status: {
            open: Number(row.open_count) || 0,
            inProgress: Number(row.in_progress_count) || 0,
            resolved: Number(row.resolved_count) || 0,
          },
        })
      );
    }

    return []; // Return empty array when no data
  } catch (error) {
    console.error('Error in getFeedbackSentiment:', error);
    return [];
  }
}

/**
 * Default feedback sentiment data
 */
function getDefaultFeedbackSentiment(): FeedbackSentiment[] {
  return [
    {
      category: 'Match Features',
      bugReports: 34,
      featureRequests: 67,
      status: { open: 28, inProgress: 15, resolved: 58 },
    },
    {
      category: 'Profile & Settings',
      bugReports: 22,
      featureRequests: 45,
      status: { open: 18, inProgress: 12, resolved: 37 },
    },
    {
      category: 'Messaging',
      bugReports: 18,
      featureRequests: 31,
      status: { open: 14, inProgress: 8, resolved: 27 },
    },
    {
      category: 'Rating System',
      bugReports: 15,
      featureRequests: 28,
      status: { open: 12, inProgress: 6, resolved: 25 },
    },
    {
      category: 'Performance',
      bugReports: 41,
      featureRequests: 12,
      status: { open: 22, inProgress: 18, resolved: 13 },
    },
  ];
}

// =============================================================================
// PHASE 5 - COMMUNITY & SPORT ANALYTICS TYPES
// =============================================================================

/** Network growth data point */
export interface NetworkGrowth {
  date: string;
  totalNetworks: number;
  activeNetworks: number;
  newNetworks: number;
}

/** Network size distribution bucket */
export interface NetworkSizeDistribution {
  bucket: string;
  count: number;
  percentage: number;
  memberRange: { min: number; max: number };
}

/** Network activity metrics */
export interface NetworkActivity {
  networkId: string;
  networkName: string;
  networkType: string;
  memberCount: number;
  activityScore: number;
  matchesPosted: number;
  messagesThisMonth: number;
}

/** Network match integration metrics */
export interface NetworkMatchIntegration {
  matchesPostedToNetworks: number;
  totalMatches: number;
  networkPostRate: number;
  networkOriginatedMatches: number;
  avgParticipantsFromNetwork: number;
}

/** Sport popularity data */
export interface SportPopularity {
  sportId: string;
  sportName: string;
  playerCount: number;
  totalMatches: number;
  activeLast30Days: number;
  percentage: number;
  growthPercent: number;
}

/** Sport activity comparison */
export interface SportActivityComparison {
  sportId: string;
  sportName: string;
  totalMatches: number;
  matchesCompleted: number;
  uniquePlayers: number;
}

/** Sport growth trend data point */
export interface SportGrowthTrend {
  date: string;
  sports: {
    sportId: string;
    sportName: string;
    userCount: number;
    matchCount: number;
  }[];
}

/** Sport facility data */
export interface SportFacilityData {
  sportId: string;
  sportName: string;
  facilityCount: number;
  courtCount: number;
  citiesCount: number;
  avgUtilization: number;
  peakHours: string;
}

// =============================================================================
// PHASE 5 - COMMUNITY ANALYTICS
// =============================================================================

/**
 * Get network growth over time
 */
export async function getNetworkGrowth(startDate?: Date, endDate?: Date): Promise<NetworkGrowth[]> {
  try {
    const { data, error } = await supabase.rpc('get_network_growth', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getNetworkGrowth:', error);
      return getDefaultNetworkGrowth();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          date: string;
          total_networks: number;
          active_networks: number;
          new_networks: number;
        }) => ({
          date: row.date,
          totalNetworks: Number(row.total_networks) || 0,
          activeNetworks: Number(row.active_networks) || 0,
          newNetworks: Number(row.new_networks) || 0,
        })
      );
    }

    return getDefaultNetworkGrowth();
  } catch (error) {
    console.error('Error in getNetworkGrowth:', error);
    return getDefaultNetworkGrowth();
  }
}

/**
 * Default network growth data
 */
function getDefaultNetworkGrowth(): NetworkGrowth[] {
  const growth: NetworkGrowth[] = [];
  const now = new Date();
  let totalNetworks = 85;

  for (let i = 29; i >= 0; i--) {
    const date = new Date(now);
    date.setDate(date.getDate() - i);
    const newNetworks = Math.floor(Math.random() * 3) + 1;
    totalNetworks += newNetworks;
    growth.push({
      date: date.toISOString().split('T')[0],
      totalNetworks,
      activeNetworks: Math.floor(totalNetworks * (0.6 + Math.random() * 0.15)),
      newNetworks,
    });
  }

  return growth;
}

/**
 * Get network size distribution
 */
export async function getNetworkSizeDistribution(): Promise<NetworkSizeDistribution[]> {
  try {
    const { data, error } = await supabase.rpc('get_network_size_distribution');

    if (error) {
      console.error('Error in getNetworkSizeDistribution:', error);
      return getDefaultNetworkSizeDistribution();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          bucket: string;
          network_count: number;
          percentage: number;
          min_members: number;
          max_members: number;
        }) => ({
          bucket: row.bucket,
          count: Number(row.network_count) || 0,
          percentage: Number(row.percentage) || 0,
          memberRange: {
            min: Number(row.min_members) || 0,
            max: Number(row.max_members) || 0,
          },
        })
      );
    }

    return getDefaultNetworkSizeDistribution();
  } catch (error) {
    console.error('Error in getNetworkSizeDistribution:', error);
    return getDefaultNetworkSizeDistribution();
  }
}

/**
 * Default network size distribution data
 */
function getDefaultNetworkSizeDistribution(): NetworkSizeDistribution[] {
  return [
    { bucket: '2-5 members', count: 42, percentage: 35, memberRange: { min: 2, max: 5 } },
    { bucket: '6-15 members', count: 36, percentage: 30, memberRange: { min: 6, max: 15 } },
    { bucket: '16-30 members', count: 24, percentage: 20, memberRange: { min: 16, max: 30 } },
    { bucket: '31-50 members', count: 12, percentage: 10, memberRange: { min: 31, max: 50 } },
    { bucket: '51+ members', count: 6, percentage: 5, memberRange: { min: 51, max: 999 } },
  ];
}

/**
 * Get most active networks
 */
export async function getTopNetworkActivity(limit: number = 10): Promise<NetworkActivity[]> {
  try {
    const { data, error } = await supabase.rpc('get_top_network_activity', {
      p_limit: limit,
    });

    if (error) {
      console.error('Error in getTopNetworkActivity:', error);
      return getDefaultTopNetworkActivity();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          network_id: string;
          network_name: string;
          network_type: string;
          member_count: number;
          activity_score: number;
          matches_posted: number;
          messages_this_month: number;
        }) => ({
          networkId: row.network_id,
          networkName: row.network_name,
          networkType: row.network_type,
          memberCount: Number(row.member_count) || 0,
          activityScore: Number(row.activity_score) || 0,
          matchesPosted: Number(row.matches_posted) || 0,
          messagesThisMonth: Number(row.messages_this_month) || 0,
        })
      );
    }

    return getDefaultTopNetworkActivity();
  } catch (error) {
    console.error('Error in getTopNetworkActivity:', error);
    return getDefaultTopNetworkActivity();
  }
}

/**
 * Default top network activity data
 */
function getDefaultTopNetworkActivity(): NetworkActivity[] {
  return [
    {
      networkId: '1',
      networkName: 'Downtown Tennis Club',
      networkType: 'club',
      memberCount: 87,
      activityScore: 94,
      matchesPosted: 156,
      messagesThisMonth: 892,
    },
    {
      networkId: '2',
      networkName: 'Montreal Pickleball League',
      networkType: 'league',
      memberCount: 124,
      activityScore: 89,
      matchesPosted: 234,
      messagesThisMonth: 1245,
    },
    {
      networkId: '3',
      networkName: 'Westmount Racquet Sports',
      networkType: 'club',
      memberCount: 56,
      activityScore: 85,
      matchesPosted: 89,
      messagesThisMonth: 456,
    },
    {
      networkId: '4',
      networkName: 'Quebec City Tennis',
      networkType: 'community',
      memberCount: 203,
      activityScore: 78,
      matchesPosted: 178,
      messagesThisMonth: 987,
    },
    {
      networkId: '5',
      networkName: 'Corporate Sports Network',
      networkType: 'corporate',
      memberCount: 45,
      activityScore: 72,
      matchesPosted: 45,
      messagesThisMonth: 234,
    },
    {
      networkId: '6',
      networkName: 'Laval Badminton Club',
      networkType: 'club',
      memberCount: 38,
      activityScore: 68,
      matchesPosted: 67,
      messagesThisMonth: 345,
    },
    {
      networkId: '7',
      networkName: 'University Tennis Team',
      networkType: 'academic',
      memberCount: 34,
      activityScore: 65,
      matchesPosted: 34,
      messagesThisMonth: 178,
    },
    {
      networkId: '8',
      networkName: 'Senior Players Network',
      networkType: 'community',
      memberCount: 89,
      activityScore: 61,
      matchesPosted: 56,
      messagesThisMonth: 234,
    },
  ];
}

/**
 * Get network match integration metrics
 */
export async function getNetworkMatchIntegration(): Promise<NetworkMatchIntegration> {
  try {
    const { data, error } = await supabase.rpc('get_network_match_integration');

    if (error) {
      console.error('Error in getNetworkMatchIntegration:', error);
      return getDefaultNetworkMatchIntegration();
    }

    if (data && data.length > 0) {
      const row = data[0];
      return {
        matchesPostedToNetworks: Number(row.matches_posted_to_networks) || 0,
        totalMatches: Number(row.total_matches) || 0,
        networkPostRate: Number(row.network_post_rate) || 0,
        networkOriginatedMatches: Number(row.network_originated_matches) || 0,
        avgParticipantsFromNetwork: Number(row.avg_participants_from_network) || 0,
      };
    }

    return getDefaultNetworkMatchIntegration();
  } catch (error) {
    console.error('Error in getNetworkMatchIntegration:', error);
    return getDefaultNetworkMatchIntegration();
  }
}

/**
 * Default network match integration data
 */
function getDefaultNetworkMatchIntegration(): NetworkMatchIntegration {
  return {
    matchesPostedToNetworks: 1847,
    totalMatches: 3421,
    networkPostRate: 54.0,
    networkOriginatedMatches: 892,
    avgParticipantsFromNetwork: 2.8,
  };
}

// =============================================================================
// PHASE 5 - SPORT ANALYTICS
// =============================================================================

/**
 * Get sport popularity distribution
 */
export async function getSportPopularity(): Promise<SportPopularity[]> {
  try {
    const { data, error } = await supabase.rpc('get_sport_popularity');

    if (error) {
      console.error('Error in getSportPopularity:', error);
      return getDefaultSportPopularity();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          sport_id: string;
          sport_name: string;
          player_count: number;
          match_count: number;
          active_last_30_days: number;
          percentage: number;
          growth_percent: number;
        }) => ({
          sportId: row.sport_id,
          sportName: row.sport_name,
          playerCount: Number(row.player_count) || 0,
          totalMatches: Number(row.match_count) || 0,
          activeLast30Days: Number(row.active_last_30_days) || 0,
          percentage: Number(row.percentage) || 0,
          growthPercent: Number(row.growth_percent) || 0,
        })
      );
    }

    return getDefaultSportPopularity();
  } catch (error) {
    console.error('Error in getSportPopularity:', error);
    return getDefaultSportPopularity();
  }
}

/**
 * Default sport popularity data
 */
function getDefaultSportPopularity(): SportPopularity[] {
  return [
    {
      sportId: 'tennis',
      sportName: 'Tennis',
      playerCount: 4523,
      totalMatches: 1456,
      activeLast30Days: 892,
      percentage: 42,
      growthPercent: 12.5,
    },
    {
      sportId: 'pickleball',
      sportName: 'Pickleball',
      playerCount: 3187,
      totalMatches: 987,
      activeLast30Days: 654,
      percentage: 30,
      growthPercent: 28.3,
    },
    {
      sportId: 'badminton',
      sportName: 'Badminton',
      playerCount: 1567,
      totalMatches: 456,
      activeLast30Days: 234,
      percentage: 15,
      growthPercent: 8.7,
    },
    {
      sportId: 'padel',
      sportName: 'Padel',
      playerCount: 892,
      totalMatches: 234,
      activeLast30Days: 156,
      percentage: 8,
      growthPercent: 45.2,
    },
    {
      sportId: 'squash',
      sportName: 'Squash',
      playerCount: 534,
      totalMatches: 123,
      activeLast30Days: 78,
      percentage: 5,
      growthPercent: 3.2,
    },
  ];
}

/**
 * Get sport activity comparison
 */
export async function getSportActivityComparison(
  startDate?: Date,
  endDate?: Date
): Promise<SportActivityComparison[]> {
  try {
    const { data, error } = await supabase.rpc('get_sport_activity_comparison', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getSportActivityComparison:', error);
      return getDefaultSportActivityComparison();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          sport_id: string;
          sport_name: string;
          total_matches: number;
          matches_completed: number;
          unique_players: number;
        }) => ({
          sportId: row.sport_id,
          sportName: row.sport_name,
          totalMatches: Number(row.total_matches) || 0,
          matchesCompleted: Number(row.matches_completed) || 0,
          uniquePlayers: Number(row.unique_players) || 0,
        })
      );
    }

    return getDefaultSportActivityComparison();
  } catch (error) {
    console.error('Error in getSportActivityComparison:', error);
    return getDefaultSportActivityComparison();
  }
}

/**
 * Default sport activity comparison data
 */
function getDefaultSportActivityComparison(): SportActivityComparison[] {
  return [
    {
      sportId: 'tennis',
      sportName: 'Tennis',
      totalMatches: 1456,
      matchesCompleted: 1234,
      uniquePlayers: 2134,
    },
    {
      sportId: 'pickleball',
      sportName: 'Pickleball',
      totalMatches: 987,
      matchesCompleted: 876,
      uniquePlayers: 1567,
    },
    {
      sportId: 'badminton',
      sportName: 'Badminton',
      totalMatches: 456,
      matchesCompleted: 398,
      uniquePlayers: 678,
    },
    {
      sportId: 'padel',
      sportName: 'Padel',
      totalMatches: 234,
      matchesCompleted: 212,
      uniquePlayers: 345,
    },
    {
      sportId: 'squash',
      sportName: 'Squash',
      totalMatches: 123,
      matchesCompleted: 108,
      uniquePlayers: 234,
    },
  ];
}

/**
 * Get sport growth trends over time
 */
export async function getSportGrowthTrends(
  startDate?: Date,
  endDate?: Date
): Promise<SportGrowthTrend[]> {
  try {
    const { data, error } = await supabase.rpc('get_sport_growth_trends', {
      p_start_date: startDate?.toISOString().split('T')[0] || null,
      p_end_date: endDate?.toISOString().split('T')[0] || null,
    });

    if (error) {
      console.error('Error in getSportGrowthTrends:', error);
      return getDefaultSportGrowthTrends();
    }

    if (data && data.length > 0) {
      // Group by date
      const dateMap = new Map<string, SportGrowthTrend>();

      data.forEach(
        (row: {
          trend_date: string;
          sport_id: string;
          sport_name: string;
          new_players: number;
          new_matches: number;
        }) => {
          if (!dateMap.has(row.trend_date)) {
            dateMap.set(row.trend_date, {
              date: row.trend_date,
              sports: [],
            });
          }
          dateMap.get(row.trend_date)!.sports.push({
            sportId: row.sport_id,
            sportName: row.sport_name,
            userCount: Number(row.new_players) || 0,
            matchCount: Number(row.new_matches) || 0,
          });
        }
      );

      return Array.from(dateMap.values()).sort((a, b) => a.date.localeCompare(b.date));
    }

    return getDefaultSportGrowthTrends();
  } catch (error) {
    console.error('Error in getSportGrowthTrends:', error);
    return getDefaultSportGrowthTrends();
  }
}

/**
 * Default sport growth trends data
 */
function getDefaultSportGrowthTrends(): SportGrowthTrend[] {
  const trends: SportGrowthTrend[] = [];
  const now = new Date();
  const sports = ['Tennis', 'Pickleball', 'Badminton', 'Padel', 'Squash'];
  const sportIds = ['tennis', 'pickleball', 'badminton', 'padel', 'squash'];
  const baseCounts = [4000, 2800, 1400, 600, 500];

  for (let i = 29; i >= 0; i--) {
    const date = new Date(now);
    date.setDate(date.getDate() - i);

    trends.push({
      date: date.toISOString().split('T')[0],
      sports: sports.map((name, idx) => ({
        sportId: sportIds[idx],
        sportName: name,
        userCount:
          baseCounts[idx] + Math.floor((29 - i) * (baseCounts[idx] * 0.005) + Math.random() * 20),
        matchCount: Math.floor(baseCounts[idx] * 0.02 * (1 + Math.random() * 0.3)),
      })),
    });
  }

  return trends;
}

/**
 * Get sport facility distribution
 */
export async function getSportFacilityData(): Promise<SportFacilityData[]> {
  try {
    const { data, error } = await supabase.rpc('get_sport_facility_data');

    if (error) {
      console.error('Error in getSportFacilityData:', error);
      return getDefaultSportFacilityData();
    }

    if (data && data.length > 0) {
      return data.map(
        (row: {
          sport_id: string;
          sport_name: string;
          facility_count: number;
          court_count: number;
          cities_count: number;
          avg_utilization: number;
          peak_hours: string;
        }) => ({
          sportId: row.sport_id,
          sportName: row.sport_name,
          facilityCount: Number(row.facility_count) || 0,
          courtCount: Number(row.court_count) || 0,
          citiesCount: Number(row.cities_count) || 0,
          avgUtilization: Number(row.avg_utilization) || 0,
          peakHours: row.peak_hours || '17:00-18:00',
        })
      );
    }

    return getDefaultSportFacilityData();
  } catch (error) {
    console.error('Error in getSportFacilityData:', error);
    return getDefaultSportFacilityData();
  }
}

/**
 * Default sport facility data
 */
function getDefaultSportFacilityData(): SportFacilityData[] {
  return [
    {
      sportId: 'tennis',
      sportName: 'Tennis',
      facilityCount: 234,
      courtCount: 567,
      citiesCount: 45,
      avgUtilization: 72,
      peakHours: '17:00-18:00',
    },
    {
      sportId: 'pickleball',
      sportName: 'Pickleball',
      facilityCount: 156,
      courtCount: 312,
      citiesCount: 32,
      avgUtilization: 68,
      peakHours: '18:00-19:00',
    },
    {
      sportId: 'badminton',
      sportName: 'Badminton',
      facilityCount: 89,
      courtCount: 178,
      citiesCount: 21,
      avgUtilization: 58,
      peakHours: '19:00-20:00',
    },
    {
      sportId: 'padel',
      sportName: 'Padel',
      facilityCount: 45,
      courtCount: 90,
      citiesCount: 12,
      avgUtilization: 75,
      peakHours: '18:00-19:00',
    },
    {
      sportId: 'squash',
      sportName: 'Squash',
      facilityCount: 67,
      courtCount: 134,
      citiesCount: 18,
      avgUtilization: 52,
      peakHours: '17:00-18:00',
    },
  ];
}

/**
 * Invitation / referral click stats grouped by invitation_type.
 * Backed by `get_invitation_stats` RPC (admin-gated, SECURITY DEFINER).
 */
export async function getInvitationStats(days: number = 30): Promise<InvitationStat[]> {
  try {
    const { data, error } = await supabase.rpc('get_invitation_stats', { p_days: days });
    if (error) {
      console.error('Error fetching invitation stats:', error);
      return [];
    }
    if (!data) return [];
    return data.map((row: Record<string, unknown>) => {
      const clicks = Number(row.clicks) || 0;
      const uniqueDevices = Number(row.unique_devices) || 0;
      const attributedSignups = Number(row.attributed_signups) || 0;
      const conversionRate = uniqueDevices > 0 ? Math.min(1, attributedSignups / uniqueDevices) : 0;
      return {
        invitationType: String(row.invitation_type) as InvitationType,
        clicks,
        uniqueDevices,
        attributedSignups,
        conversionRate,
      };
    });
  } catch (error) {
    console.error('Error in getInvitationStats:', error);
    return [];
  }
}

/**
 * Top target_id values for a given invitation_type, ordered by click volume.
 * Used as a drill-down on the per-type row.
 */
export async function getInvitationTopTargets(
  invitationType: InvitationType,
  days: number = 30,
  limit: number = 5
): Promise<InvitationTopTarget[]> {
  try {
    const { data, error } = await supabase.rpc('get_invitation_top_targets', {
      p_invitation_type: invitationType,
      p_days: days,
      p_limit: limit,
    });
    if (error) {
      console.error('Error fetching invitation top targets:', error);
      return [];
    }
    if (!data) return [];
    return data.map((row: Record<string, unknown>) => ({
      targetId: String(row.target_id),
      clicks: Number(row.clicks) || 0,
      uniqueDevices: Number(row.unique_devices) || 0,
    }));
  } catch (error) {
    console.error('Error in getInvitationTopTargets:', error);
    return [];
  }
}

/**
 * Daily click counts per invitation_type, zero-filled. Backed by
 * `get_invitation_clicks_timeseries` RPC (admin-gated).
 */
export async function getInvitationTimeseries(days: number = 30): Promise<InvitationTimeseries> {
  try {
    const { data, error } = await supabase.rpc('get_invitation_clicks_timeseries', {
      p_days: days,
    });
    if (error) {
      console.error('Error fetching invitation timeseries:', error);
      return {};
    }
    if (!data) return {};
    const grouped: InvitationTimeseries = {};
    for (const row of data as Array<Record<string, unknown>>) {
      const type = String(row.invitation_type) as InvitationType;
      const date = String(row.bucket_date);
      const clicks = Number(row.clicks) || 0;
      const list = grouped[type] ?? [];
      list.push({ date, clicks });
      grouped[type] = list;
    }
    return grouped;
  } catch (error) {
    console.error('Error in getInvitationTimeseries:', error);
    return {};
  }
}

/**
 * UTM signup attribution row — one per (source, medium, campaign) tuple.
 * `(none)` is used when a tuple component is NULL on profile.
 */
export interface UtmSignupStat {
  source: string;
  medium: string;
  campaign: string;
  signups: number;
  /** Total matches created by the cohort (event sum). */
  matchesCreated: number;
  /** Total matches played by the cohort (event sum). */
  matchesPlayed: number;
  /** Distinct cohort users who created >=1 match (for the activation funnel). */
  matchCreators: number;
  /** Distinct cohort users who played >=1 match (for the activation funnel). */
  matchPlayers: number;
}

/**
 * Aggregate signups + downstream matches per UTM tuple. Backed by
 * `get_utm_signup_stats` RPC (admin-gated, SECURITY DEFINER).
 *
 * Pre-signup landings are tracked in PostHog via `deep_link_opened` and
 * exposed by /api/admin/analytics/utm.
 */
export async function getUtmSignupStats(days: number = 30): Promise<UtmSignupStat[]> {
  try {
    const { data, error } = await supabase.rpc('get_utm_signup_stats', { p_days: days });
    if (error) {
      console.error('Error fetching UTM signup stats:', error);
      return [];
    }
    if (!data) return [];
    return (data as Array<Record<string, unknown>>).map(row => {
      const source = row.utm_source != null ? String(row.utm_source) : null;
      const medium = row.utm_medium != null ? String(row.utm_medium) : null;
      // Mirror the campaign label in /api/admin/analytics/utm: when utm_campaign
      // is absent, bucket by real source/medium instead of '(none)'. Keep this
      // string byte-for-byte identical so landings and signups join on the same
      // campaign key in the dashboard's campaign table.
      const campaign =
        row.utm_campaign != null
          ? String(row.utm_campaign)
          : `(no campaign) ${source ?? '?'} / ${medium ?? '?'}`;
      return {
        source: source ?? '(none)',
        medium: medium ?? '(none)',
        campaign,
        signups: Number(row.signups) || 0,
        matchesCreated: Number(row.matches_created) || 0,
        matchesPlayed: Number(row.matches_played) || 0,
        matchCreators: Number(row.match_creators) || 0,
        matchPlayers: Number(row.match_players) || 0,
      };
    });
  } catch (error) {
    console.error('Error in getUtmSignupStats:', error);
    return [];
  }
}

/**
 * Period-over-period totals for the UTM KPI strip. `current` is the requested
 * window; `previous` is the equal-length prior window, so deltas are
 * apples-to-apples. `totalSignups` is all profile rows in the window
 * (attributed + unattributed) — pair with `signups` for an attribution-rate
 * KPI (`signups / totalSignups`).
 */
export interface UtmTotalsComparison {
  current: {
    signups: number;
    totalSignups: number;
    matchesCreated: number;
    matchesPlayed: number;
  };
  previous: {
    signups: number;
    totalSignups: number;
    matchesCreated: number;
    matchesPlayed: number;
  };
}

export async function getUtmTotalsComparison(days: number = 7): Promise<UtmTotalsComparison> {
  const empty: UtmTotalsComparison = {
    current: { signups: 0, totalSignups: 0, matchesCreated: 0, matchesPlayed: 0 },
    previous: { signups: 0, totalSignups: 0, matchesCreated: 0, matchesPlayed: 0 },
  };
  try {
    const { data, error } = await supabase.rpc('get_utm_totals_with_comparison', {
      p_days: days,
    });
    if (error || !data || (data as unknown[]).length === 0) {
      if (error) console.error('Error fetching UTM totals comparison:', error);
      return empty;
    }
    const row = (data as Array<Record<string, unknown>>)[0];
    return {
      current: {
        signups: Number(row.current_signups) || 0,
        totalSignups: Number(row.current_total_signups) || 0,
        matchesCreated: Number(row.current_matches_created) || 0,
        matchesPlayed: Number(row.current_matches_played) || 0,
      },
      previous: {
        signups: Number(row.previous_signups) || 0,
        totalSignups: Number(row.previous_total_signups) || 0,
        matchesCreated: Number(row.previous_matches_created) || 0,
        matchesPlayed: Number(row.previous_matches_played) || 0,
      },
    };
  } catch (err) {
    console.error('Error in getUtmTotalsComparison:', err);
    return empty;
  }
}

/**
 * UTM campaign catalog — admin-managed list used by the link-builder UI.
 */
export interface UtmCampaign {
  id: string;
  slug: string;
  displayName: string;
  description: string | null;
  isActive: boolean;
  createdAt: string;
  archivedAt: string | null;
}

export async function getUtmCampaigns(includeArchived: boolean = false): Promise<UtmCampaign[]> {
  try {
    const { data, error } = await supabase.rpc('list_utm_campaigns', {
      p_include_archived: includeArchived,
    });
    if (error) {
      console.error('Error fetching UTM campaigns:', error);
      return [];
    }
    if (!data) return [];
    return (data as Array<Record<string, unknown>>).map(row => ({
      id: String(row.id),
      slug: String(row.slug),
      displayName: String(row.display_name),
      description: row.description ? String(row.description) : null,
      isActive: Boolean(row.is_active),
      createdAt: String(row.created_at),
      archivedAt: row.archived_at ? String(row.archived_at) : null,
    }));
  } catch (error) {
    console.error('Error in getUtmCampaigns:', error);
    return [];
  }
}

export async function createUtmCampaign(params: {
  slug: string;
  displayName: string;
  description?: string;
}): Promise<{ id: string | null; error: string | null }> {
  try {
    const { data, error } = await supabase.rpc('create_utm_campaign', {
      p_slug: params.slug,
      p_display_name: params.displayName,
      p_description: params.description ?? '',
    });
    if (error) {
      // Surface DB-side validation messages (slug format, uniqueness, admin gate).
      return { id: null, error: error.message };
    }
    return { id: data ? String(data) : null, error: null };
  } catch (err) {
    return { id: null, error: err instanceof Error ? err.message : 'Unknown error' };
  }
}

export async function archiveUtmCampaign(id: string): Promise<{ error: string | null }> {
  try {
    const { error } = await supabase.rpc('archive_utm_campaign', { p_id: id });
    if (error) return { error: error.message };
    return { error: null };
  } catch (err) {
    return { error: err instanceof Error ? err.message : 'Unknown error' };
  }
}

/**
 * Resolve raw target_id values to friendly entity names for the drill-down.
 * Backed by `resolve_invitation_targets` RPC.
 */
export async function resolveInvitationTargets(
  invitationType: InvitationType,
  targetIds: string[]
): Promise<Map<string, string>> {
  if (targetIds.length === 0) return new Map();
  try {
    const { data, error } = await supabase.rpc('resolve_invitation_targets', {
      p_invitation_type: invitationType,
      p_target_ids: targetIds,
    });
    if (error) {
      console.error('Error resolving invitation targets:', error);
      return new Map();
    }
    const map = new Map<string, string>();
    if (!data) return map;
    for (const row of data as Array<Record<string, unknown>>) {
      map.set(String(row.target_id), String(row.display_name));
    }
    return map;
  } catch (error) {
    console.error('Error in resolveInvitationTargets:', error);
    return new Map();
  }
}

// =============================================================================
// MATCH FILL ANALYTICS
// =============================================================================

export interface MatchFillPoint {
  date: string;
  sportId: string;
  sportName: string;
  matchesCreated: number;
  matchesFilled: number;
}

export async function getMatchFillAnalytics(
  startDate: Date,
  endDate: Date
): Promise<MatchFillPoint[]> {
  try {
    const { data, error } = await supabase.rpc('get_match_fill_analytics', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
    });

    if (error) {
      // Supabase errors stringify to {} by default — pull the fields out
      // explicitly so the dev console actually shows what happened.
      console.error('Error in getMatchFillAnalytics:', {
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      date: row.date ? String(row.date).split('T')[0] : '',
      sportId: row.sport_id as string,
      sportName: row.sport_name as string,
      matchesCreated: Number(row.matches_created) || 0,
      matchesFilled: Number(row.matches_filled) || 0,
    }));
  } catch (error) {
    console.error('Error in getMatchFillAnalytics (thrown):', error);
    return [];
  }
}

// =============================================================================
// MATCH QUALITY ANALYTICS
// =============================================================================

/**
 * One day, one sport, one creation-mode (auto vs organic) bucket of the match
 * lifecycle funnel, judged at closure (~48h after match end). Bucketed by play
 * date (match_date). See get_match_quality_analytics migration for the strict
 * "completed quality game" definition and the feedback-coverage caveat.
 */
export interface MatchQualityPoint {
  date: string;
  sportId: string;
  sportName: string;
  isAutoGenerated: boolean;
  // Funnel
  matchesCreated: number;
  matchesFilled: number;
  // Confirmation milestones over filled matches (all joined checked in / gave feedback)
  matchesAllCheckedIn: number;
  matchesAllFeedback: number;
  matchesPlayed: number;
  matchesQuality: number;
  // Drop-off branches (partition created together with played)
  matchesCancelled: number;
  matchesMutualCancel: number;
  matchesFellThrough: number;
  matchesPending: number;
  // Why played matches missed the strict bar (overlapping diagnostics)
  playedNoShow: number;
  playedLate: number;
  playedLowRating: number;
  playedReported: number;
  // Attendance unconfirmed (showed_up NULL) or no rating submitted — the
  // "missing data" misses the four bars above don't capture.
  playedIncomplete: number;
  // Avg rating across played matches = ratingSum / ratingCount
  ratingSum: number;
  ratingCount: number;
  // Feedback coverage / per-step completion among matches that reached closure
  feedbackExpected: number;
  feedbackPresent: number;
  feedbackCheckedIn: number;
  feedbackRated: number;
  feedbackDone: number;
}

export async function getMatchQualityAnalytics(
  startDate: Date,
  endDate: Date
): Promise<MatchQualityPoint[]> {
  try {
    const { data, error } = await supabase.rpc('get_match_quality_analytics', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
    });

    if (error) {
      console.error('Error in getMatchQualityAnalytics:', {
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      date: row.date ? String(row.date).split('T')[0] : '',
      sportId: row.sport_id as string,
      sportName: row.sport_name as string,
      isAutoGenerated: Boolean(row.is_auto_generated),
      matchesCreated: Number(row.matches_created) || 0,
      matchesFilled: Number(row.matches_filled) || 0,
      matchesAllCheckedIn: Number(row.matches_all_checked_in) || 0,
      matchesAllFeedback: Number(row.matches_all_feedback) || 0,
      matchesPlayed: Number(row.matches_played) || 0,
      matchesQuality: Number(row.matches_quality) || 0,
      matchesCancelled: Number(row.matches_cancelled) || 0,
      matchesMutualCancel: Number(row.matches_mutual_cancel) || 0,
      matchesFellThrough: Number(row.matches_fell_through) || 0,
      matchesPending: Number(row.matches_pending) || 0,
      playedNoShow: Number(row.played_no_show) || 0,
      playedLate: Number(row.played_late) || 0,
      playedLowRating: Number(row.played_low_rating) || 0,
      playedReported: Number(row.played_reported) || 0,
      playedIncomplete: Number(row.played_incomplete) || 0,
      ratingSum: Number(row.rating_sum) || 0,
      ratingCount: Number(row.rating_count) || 0,
      feedbackExpected: Number(row.feedback_expected) || 0,
      feedbackPresent: Number(row.feedback_present) || 0,
      feedbackCheckedIn: Number(row.feedback_checked_in) || 0,
      feedbackRated: Number(row.feedback_rated) || 0,
      feedbackDone: Number(row.feedback_done) || 0,
    }));
  } catch (error) {
    console.error('Error in getMatchQualityAnalytics (thrown):', error);
    return [];
  }
}

/**
 * Auto-generation invitation funnel point (one row per sport).
 *
 * Anchored on invite-sent time. Response rates are over the SETTLED cohort
 * (invites old enough to have had a fair chance to convert); `invitesInFlight`
 * are too recent and excluded from rate denominators. `accepted`/`declined`/
 * `timeSuggested` partition `responded` under precedence oui > non > nouvel horaire.
 * `requests*` is the separate self-request → host-approval population.
 */
export interface AutoInviteFunnelPoint {
  /** Bucket key: Monday of the ISO week (bucket='week'), the day (bucket='day'); null in 'total' mode. */
  bucketStart: string | null;
  sportId: string;
  sportName: string;
  matchesCreated: number;
  invitesSent: number;
  invitesSettled: number;
  invitesInFlight: number;
  responded: number;
  accepted: number;
  declined: number;
  timeSuggested: number;
  noResponse: number;
  requestsTotal: number;
  requestsApproved: number;
  requestsRefused: number;
  requestsPending: number;
  /** Decline-reason mix over declined invites; 'unspecified' = no reason given. */
  declineReasons: Record<string, number>;
  /** Median (responded_at - created_at) in hours over invites that responded. */
  medianResponseHours: number | null;
  /** Pending invites that lapsed unanswered (expired_at stamped by the hourly sweep). */
  noResponseExpired: number;
}

export async function getAutoInviteFunnel(
  startDate: Date,
  endDate: Date,
  settleHours = 48,
  isAuto: boolean | null = true,
  bucket: 'total' | 'week' | 'day' = 'total'
): Promise<AutoInviteFunnelPoint[]> {
  try {
    const { data, error } = await supabase.rpc('get_auto_invite_funnel', {
      p_start_date: startDate.toISOString().split('T')[0],
      p_end_date: endDate.toISOString().split('T')[0],
      p_settle_hours: settleHours,
      p_is_auto: isAuto,
      p_bucket: bucket,
    });

    if (error) {
      console.error('Error in getAutoInviteFunnel:', {
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return [];
    }

    return (data || []).map((row: Record<string, unknown>) => ({
      bucketStart: row.bucket_start ? String(row.bucket_start).split('T')[0] : null,
      sportId: row.sport_id as string,
      sportName: row.sport_name as string,
      matchesCreated: Number(row.matches_created) || 0,
      invitesSent: Number(row.invites_sent) || 0,
      invitesSettled: Number(row.invites_settled) || 0,
      invitesInFlight: Number(row.invites_in_flight) || 0,
      responded: Number(row.responded) || 0,
      accepted: Number(row.accepted) || 0,
      declined: Number(row.declined) || 0,
      timeSuggested: Number(row.time_suggested) || 0,
      noResponse: Number(row.no_response) || 0,
      requestsTotal: Number(row.requests_total) || 0,
      requestsApproved: Number(row.requests_approved) || 0,
      requestsRefused: Number(row.requests_refused) || 0,
      requestsPending: Number(row.requests_pending) || 0,
      declineReasons: (row.decline_reasons ?? {}) as Record<string, number>,
      medianResponseHours:
        row.median_response_hours != null ? Number(row.median_response_hours) : null,
      noResponseExpired: Number(row.no_response_expired) || 0,
    }));
  } catch (error) {
    console.error('Error in getAutoInviteFunnel (thrown):', error);
    return [];
  }
}

/**
 * Compatibility "supply vs realized" snapshot — one row per weekly-goal bucket
 * ('1'..'5', 'none') plus an 'all' row. Hypothetical supply (compatible pool +
 * availability density at the player's best N windows) vs actual realization
 * (distinct compatible partners actually played in a past, filled, both-joined match).
 */
export interface CompatSupplyPoint {
  goalBucket: string;
  players: number;
  densityMean: number | null;
  densityMedian: number | null;
  densityP25: number | null;
  densityP75: number | null;
  pctZeroDensity: number | null;
  compatibleMean: number | null;
  compatibleMedian: number | null;
  playedMean: number | null;
  pctPlayedAny: number | null;
  playedCompatibleMean: number | null;
  pctPlayedCompatible: number | null;
  realizationPct: number | null;
}

export async function getCompatSupplySnapshot(): Promise<CompatSupplyPoint[]> {
  try {
    const { data, error } = await supabase.rpc('get_compat_supply_snapshot');
    if (error) {
      console.error('Error in getCompatSupplySnapshot:', {
        message: error.message,
        code: error.code,
        details: error.details,
        hint: error.hint,
      });
      return [];
    }
    const num = (v: unknown) => (v != null ? Number(v) : null);
    return (data || []).map((row: Record<string, unknown>) => ({
      goalBucket: row.goal_bucket as string,
      players: Number(row.players) || 0,
      densityMean: num(row.density_mean),
      densityMedian: num(row.density_median),
      densityP25: num(row.density_p25),
      densityP75: num(row.density_p75),
      pctZeroDensity: num(row.pct_zero_density),
      compatibleMean: num(row.compatible_mean),
      compatibleMedian: num(row.compatible_median),
      playedMean: num(row.played_mean),
      pctPlayedAny: num(row.pct_played_any),
      playedCompatibleMean: num(row.played_compatible_mean),
      pctPlayedCompatible: num(row.pct_played_compatible),
      realizationPct: num(row.realization_pct),
    }));
  } catch (error) {
    console.error('Error in getCompatSupplySnapshot (thrown):', error);
    return [];
  }
}

export default {
  getRealtimeUserStats,
  getMatchStatistics,
  getOnboardingFunnel,
  getSportStatistics,
  getMetricTrend,
  getKPISummary,
  getAnalyticsSnapshots,
  buildDashboardWidgets,
  getWidgetTrends,
  // Phase 1 RPC functions
  getOnboardingFunnelRPC,
  getRetentionCohort,
  getMatchAnalyticsRPC,
  getSportDistribution,
  getUserGrowthTrend,
  // Phase 3 - Engagement & Messaging
  getSessionMetrics,
  getFeatureAdoption,
  getScreenAnalytics,
  getMessageVolume,
  getConversationHealth,
  getEngagementDistribution,
  getMatchChatAdoption,
  // Phase 4 - Trust & Safety
  getRatingDistribution,
  getCertificationFunnel,
  getReputationDistribution,
  getReputationEvents,
  getPeerRatingActivity,
  getReportVolume,
  getReportTypes,
  getResolutionMetrics,
  getBanStatistics,
  getFeedbackSentiment,
  // Phase 5 - Community & Sport
  getNetworkGrowth,
  getNetworkSizeDistribution,
  getTopNetworkActivity,
  getNetworkMatchIntegration,
  getSportPopularity,
  getSportActivityComparison,
  getSportGrowthTrends,
  getSportFacilityData,
  // Invitations & Referrals
  getInvitationStats,
  getInvitationTopTargets,
  getInvitationTimeseries,
  resolveInvitationTargets,
  // UTM attribution
  getUtmSignupStats,
  getUtmTotalsComparison,
  // UTM campaigns
  getUtmCampaigns,
  createUtmCampaign,
  archiveUtmCampaign,
  // Match fill analytics
  getMatchFillAnalytics,
  // Match quality analytics
  getMatchQualityAnalytics,
  // Auto-generation invitation funnel
  getAutoInviteFunnel,
};
