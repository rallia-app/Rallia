/**
 * Moderation Service
 *
 * Provides functionality for admin moderation of player reports and bans.
 */

import { getProfilePictureUrl } from '@rallia/shared-utils';
import { status as dsStatus } from '@rallia/design-system';

import { supabase } from '../supabase';
import { Logger } from '../logger';
import type { SuspensionReason } from '../suspension';

// =============================================================================
// TYPES
// =============================================================================

export type ReportType =
  | 'harassment'
  | 'cheating'
  | 'inappropriate_content'
  | 'spam'
  | 'impersonation'
  | 'no_show'
  | 'unsportsmanlike'
  | 'safety'
  | 'misrepresented_level'
  | 'other';

export type ReportStatus = 'pending' | 'under_review' | 'dismissed' | 'action_taken' | 'escalated';

export type ReportPriority = 'low' | 'normal' | 'high' | 'urgent';

export type BanType = 'temporary' | 'permanent';

export interface PlayerReport {
  id: string;
  reporter_id: string;
  reporter_name: string;
  reporter_avatar: string | null;
  reported_player_id: string;
  reported_player_name: string;
  reported_player_avatar: string | null;
  report_type: ReportType;
  description: string | null;
  /** Links that open for an hour; null for a photo that cannot be opened. */
  evidence_urls: (string | null)[];
  related_match_id: string | null;
  status: ReportStatus;
  priority: ReportPriority;
  reviewed_by: string | null;
  reviewer_name: string | null;
  reviewed_at: string | null;
  action_taken: string | null;
  admin_notes: string | null;
  resulting_ban_id: string | null;
  created_at: string;
  updated_at: string;
}

export interface PlayerBan {
  id: string;
  player_id: string;
  player_name?: string;
  player_avatar?: string | null;
  banned_by: string;
  banned_by_name?: string;
  ban_type: BanType;
  reason: string;
  reason_code: SuspensionReason | null;
  player_message: string | null;
  /** False for bans recorded before suspensions blocked access. */
  enforced: boolean;
  start_date: string;
  end_date: string | null;
  is_active: boolean;
  revoked_at: string | null;
  revoked_by: string | null;
  revoke_reason: string | null;
  created_at: string;
}

export interface ReportCounts {
  total: number;
  pending: number;
  under_review: number;
  high_priority: number;
}

export interface ReportFilters {
  status?: ReportStatus;
  reportType?: ReportType;
  priority?: ReportPriority;
  reportedPlayerId?: string;
}

export interface BanFilters {
  playerId?: string;
  isActive?: boolean;
  banType?: BanType;
}

export interface SuspendPlayersParams {
  playerIds: string[];
  reasonCode: SuspensionReason;
  /** Shown to the player as typed. */
  playerMessage?: string;
  /** Admins only. */
  internalNote?: string;
  /** Omit for no end date. */
  endsAt?: string;
}

export interface SuspendPlayerResult {
  player_id: string;
  ok: boolean;
  error?: 'ALREADY_SUSPENDED' | 'NOT_A_PLAYER' | 'ADMIN_CANNOT_BE_SUSPENDED';
  games_cancelled?: number;
  games_left?: number;
}

export interface SuspensionPreview {
  games_to_cancel: number;
  games_to_leave: number;
  tournaments: string[];
  leagues: string[];
  admins: number;
}

export interface ReviewReportParams {
  reportId: string;
  adminId: string;
  status: ReportStatus;
  actionTaken?: string;
  adminNotes?: string;
  banId?: string;
}

// =============================================================================
// REPORT FUNCTIONS
// =============================================================================

/**
 * Get pending reports count for dashboard
 */
export async function getPendingReportsCount(): Promise<ReportCounts> {
  try {
    const { data, error } = await supabase.rpc('get_pending_reports_count');

    if (error) throw error;

    const result = data?.[0] || { total: 0, pending: 0, under_review: 0, high_priority: 0 };
    return {
      total: Number(result.total) || 0,
      pending: Number(result.pending) || 0,
      under_review: Number(result.under_review) || 0,
      high_priority: Number(result.high_priority) || 0,
    };
  } catch (error) {
    Logger.error('Failed to get pending reports count', error as Error);
    return { total: 0, pending: 0, under_review: 0, high_priority: 0 };
  }
}

const EVIDENCE_BUCKET = 'report-evidence';
const EVIDENCE_LINK_SECONDS = 60 * 60;

/** Reports keep the public address of each photo, from before the storage became private. */
function evidencePath(url: string): string | null {
  const marker = `/${EVIDENCE_BUCKET}/`;
  const start = url.indexOf(marker);
  return start === -1 ? null : url.slice(start + marker.length).split('?')[0] || null;
}

async function withEvidenceLinks(reports: PlayerReport[]): Promise<PlayerReport[]> {
  const paths = [
    ...new Set(
      reports
        .flatMap(report => report.evidence_urls ?? [])
        .map(url => url && evidencePath(url))
        .filter((path): path is string => !!path)
    ),
  ];
  const links = new Map<string, string>();
  if (paths.length > 0) {
    const { data, error } = await supabase.storage
      .from(EVIDENCE_BUCKET)
      .createSignedUrls(paths, EVIDENCE_LINK_SECONDS);
    if (error) Logger.error('Failed to open report photos', error);
    data?.forEach(({ path, signedUrl }) => {
      if (path && signedUrl) links.set(path, signedUrl);
    });
  }
  return reports.map(report => ({
    ...report,
    evidence_urls: (report.evidence_urls ?? []).map(
      url => links.get((url && evidencePath(url)) ?? '') ?? null
    ),
  }));
}

/**
 * Get player reports with pagination and filters
 */
export async function getPlayerReports(
  filters: ReportFilters = {},
  limit = 20,
  offset = 0
): Promise<PlayerReport[]> {
  try {
    const { data, error } = await supabase.rpc('get_player_reports', {
      p_limit: limit,
      p_offset: offset,
      p_status: filters.status || null,
      p_report_type: filters.reportType || null,
      p_priority: filters.priority || null,
      p_reported_player_id: filters.reportedPlayerId || null,
    });

    if (error) throw error;

    return await withEvidenceLinks((data || []) as PlayerReport[]);
  } catch (error) {
    Logger.error('Failed to get player reports', error as Error);
    return [];
  }
}

/**
 * Review a player report
 */
export async function reviewReport(params: ReviewReportParams): Promise<boolean> {
  try {
    const { data, error } = await supabase.rpc('review_player_report', {
      p_report_id: params.reportId,
      p_admin_id: params.adminId,
      p_status: params.status,
      p_action_taken: params.actionTaken || null,
      p_admin_notes: params.adminNotes || null,
      p_ban_id: params.banId || null,
    });

    if (error) throw error;

    return data === true;
  } catch (error) {
    Logger.error('Failed to review report', error as Error);
    return false;
  }
}

/**
 * Dismiss a report
 */
export async function dismissReport(
  reportId: string,
  adminId: string,
  reason?: string
): Promise<boolean> {
  return reviewReport({
    reportId,
    adminId,
    status: 'dismissed',
    actionTaken: 'Report dismissed',
    adminNotes: reason,
  });
}

/**
 * Escalate a report
 */
export async function escalateReport(
  reportId: string,
  adminId: string,
  notes?: string
): Promise<boolean> {
  return reviewReport({
    reportId,
    adminId,
    status: 'escalated',
    adminNotes: notes,
  });
}

/**
 * Create a new player report (for players)
 * Requires player_report table from migration: 20260223000000_add_player_reports.sql
 */
export async function createReport(
  reporterId: string,
  reportedPlayerId: string,
  reportType: ReportType,
  description?: string,
  evidenceUrls?: string[],
  relatedMatchId?: string
): Promise<string | null> {
  try {
    const { data, error } = await supabase
      .from('player_report')
      .insert({
        reporter_id: reporterId,
        reported_player_id: reportedPlayerId,
        report_type: reportType,
        description,
        evidence_urls: evidenceUrls || [],
        related_match_id: relatedMatchId,
      })
      .select('id')
      .single();

    if (error) throw error;

    return data?.id || null;
  } catch (error) {
    Logger.error('Failed to create report', error as Error);
    return null;
  }
}

// =============================================================================
// BAN FUNCTIONS
// =============================================================================

/**
 * Get player bans with filters
 */
export async function getPlayerBans(
  filters: BanFilters = {},
  limit = 20,
  offset = 0
): Promise<PlayerBan[]> {
  try {
    // Query player_ban with joins to get player info via player->profile
    // Note: player_ban.player_id references player(id), which in turn references profile(id)
    let query = supabase
      .from('player_ban')
      .select(
        `
        id,
        player_id,
        banned_by_admin_id,
        ban_type,
        reason,
        reason_code,
        player_message,
        enforced,
        banned_at,
        expires_at,
        is_active,
        lifted_at,
        lifted_by_admin_id,
        lift_reason,
        created_at
      `
      )
      .order('created_at', { ascending: false })
      .range(offset, offset + limit - 1);

    if (filters.playerId) {
      query = query.eq('player_id', filters.playerId);
    }
    if (filters.isActive !== undefined) {
      query = query.eq('is_active', filters.isActive);
    }
    if (filters.banType) {
      query = query.eq('ban_type', filters.banType);
    }

    const { data, error } = await query;

    if (error) throw error;

    // Fetch player profile info separately for better reliability
    const results: PlayerBan[] = [];
    for (const ban of data || []) {
      // Get player profile
      const { data: playerProfile } = await supabase
        .from('profile')
        .select('first_name, last_name, display_name, profile_picture_url')
        .eq('id', ban.player_id)
        .single();

      results.push({
        id: ban.id,
        player_id: ban.player_id,
        player_name: playerProfile
          ? `${playerProfile.first_name || ''} ${playerProfile.last_name || ''}`.trim() ||
            playerProfile.display_name ||
            'Unknown'
          : 'Unknown',
        player_avatar: getProfilePictureUrl(playerProfile?.profile_picture_url) || null,
        banned_by: ban.banned_by_admin_id,
        banned_by_name: 'Admin', // Admin names require additional lookup
        ban_type: ban.ban_type as BanType,
        reason: ban.reason,
        reason_code: ban.reason_code as SuspensionReason | null,
        player_message: ban.player_message,
        enforced: ban.enforced,
        start_date: ban.banned_at, // Use banned_at from migration schema
        end_date: ban.expires_at || null, // Use expires_at from migration schema
        is_active: ban.is_active,
        revoked_at: ban.lifted_at || null, // Use lifted_at from migration schema
        revoked_by: ban.lifted_by_admin_id || null,
        revoke_reason: ban.lift_reason || null, // Use lift_reason from migration schema
        created_at: ban.created_at,
      });
    }

    return results;
  } catch (error) {
    Logger.error('Failed to get player bans', error as Error);
    return [];
  }
}

/**
 * Get active bans count
 */
export async function getActiveBansCount(): Promise<number> {
  try {
    const { count, error } = await supabase
      .from('player_ban')
      .select('*', { count: 'exact', head: true })
      .eq('is_active', true);

    if (error) throw error;

    return count || 0;
  } catch (error) {
    Logger.error('Failed to get active bans count', error as Error);
    return 0;
  }
}

/** What suspending these players would change, to show before confirming. */
export async function previewSuspension(playerIds: string[]): Promise<SuspensionPreview> {
  const { data, error } = await supabase.rpc('admin_preview_suspension', {
    p_player_ids: playerIds,
  });
  if (error) throw error;
  return data as SuspensionPreview;
}

/** Cuts access and cancels or leaves upcoming quick games. One result per player. */
export async function suspendPlayers(params: SuspendPlayersParams): Promise<SuspendPlayerResult[]> {
  const { data, error } = await supabase.rpc('admin_suspend_players', {
    p_player_ids: params.playerIds,
    p_reason_code: params.reasonCode,
    p_player_message: params.playerMessage?.trim() || undefined,
    p_internal_note: params.internalNote?.trim() || undefined,
    p_ends_at: params.endsAt,
  });
  if (error) {
    Logger.error('Failed to suspend players', error);
    throw error;
  }
  return data as SuspendPlayerResult[];
}

export async function liftSuspensions(playerIds: string[], reason?: string): Promise<void> {
  const { error } = await supabase.rpc('admin_lift_suspensions', {
    p_player_ids: playerIds,
    p_reason: reason?.trim() || undefined,
  });
  if (error) {
    Logger.error('Failed to lift suspensions', error);
    throw error;
  }
}

// =============================================================================
// UTILITY FUNCTIONS
// =============================================================================

/**
 * Get report type label
 */
export function getReportTypeLabel(type: ReportType): string {
  const labels: Record<ReportType, string> = {
    harassment: 'Harassment',
    cheating: 'Cheating',
    inappropriate_content: 'Inappropriate Content',
    spam: 'Spam',
    impersonation: 'Impersonation',
    no_show: 'No-Show',
    unsportsmanlike: 'Unsportsmanlike',
    safety: 'Safety concern',
    misrepresented_level: 'Misrepresented level',
    other: 'Other',
  };
  return labels[type] || type;
}

/**
 * Get report type icon
 */
export function getReportTypeIcon(type: ReportType): string {
  const icons: Record<ReportType, string> = {
    harassment: 'warning-outline',
    cheating: 'shield-outline',
    inappropriate_content: 'eye-off-outline',
    spam: 'mail-unread-outline',
    impersonation: 'person-outline',
    no_show: 'time-outline',
    unsportsmanlike: 'sad-outline',
    safety: 'medkit-outline',
    misrepresented_level: 'trending-down-outline',
    other: 'help-circle-outline',
  };
  return icons[type] || 'alert-circle-outline';
}

/**
 * Get status color
 */
export function getReportStatusColor(status: ReportStatus): string {
  const colors: Record<ReportStatus, string> = {
    pending: dsStatus.warning.DEFAULT,
    under_review: '#3b82f6', // blue
    dismissed: '#6b7280', // gray
    action_taken: '#22c55e', // green
    escalated: dsStatus.error.DEFAULT,
  };
  return colors[status] || '#6b7280';
}

/**
 * Get priority color
 */
export function getPriorityColor(priority: ReportPriority): string {
  const colors: Record<ReportPriority, string> = {
    low: '#6b7280',
    normal: '#3b82f6',
    high: dsStatus.warning.DEFAULT,
    urgent: dsStatus.error.DEFAULT,
  };
  return colors[priority] || '#6b7280';
}

// =============================================================================
// EXPORT SERVICE
// =============================================================================

export const moderationService = {
  // Reports
  getPendingReportsCount,
  getPlayerReports,
  reviewReport,
  dismissReport,
  escalateReport,
  createReport,

  // Bans
  getPlayerBans,
  getActiveBansCount,
  previewSuspension,
  suspendPlayers,
  liftSuspensions,

  // Utilities
  getReportTypeLabel,
  getReportTypeIcon,
  getReportStatusColor,
  getPriorityColor,
};

export default moderationService;
