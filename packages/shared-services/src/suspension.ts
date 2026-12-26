/**
 * What a suspended player's own app needs: noticing it, and the reason.
 */

import { ACCOUNT_SUSPENDED_ERROR_CODE } from './supabaseFetch';
import { Logger } from './logger';
import { supabase } from './supabase';

export const SUSPENSION_REASONS = [
  'harassment',
  'cheating',
  'inappropriate_content',
  'spam',
  'impersonation',
  'no_show',
  'unsportsmanlike',
  'other',
] as const;
export type SuspensionReason = (typeof SUSPENSION_REASONS)[number];

export interface MySuspension {
  reasonCode: SuspensionReason;
  message: string | null;
  endsAt: string | null;
}

/** True for a refused API call and for a refused sign-in (GoTrue `user_banned`). */
export function isAccountSuspendedError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const { code, message } = error as { code?: unknown; message?: unknown };
  return (
    code === ACCOUNT_SUSPENDED_ERROR_CODE || code === 'user_banned' || message === 'User is banned'
  );
}

/** Null when not suspended, or when the session is already too old to ask. */
export async function getMySuspension(): Promise<MySuspension | null> {
  const { data, error } = await supabase.rpc('get_my_suspension');
  if (error) {
    Logger.warn('Could not read the suspension details', { message: error.message });
    return null;
  }
  if (!data) return null;
  const row = data as { reason_code: string; message: string | null; ends_at: string | null };
  return {
    reasonCode: SUSPENSION_REASONS.includes(row.reason_code as SuspensionReason)
      ? (row.reason_code as SuspensionReason)
      : 'other',
    message: row.message,
    endsAt: row.ends_at,
  };
}

export const SUSPENSION_DURATIONS = ['day1', 'day7', 'day30', 'permanent'] as const;
export type SuspensionDuration = (typeof SUSPENSION_DURATIONS)[number];

/** Same limit as the player_ban.player_message check. */
export const SUSPENSION_MESSAGE_MAX = 500;

const DURATION_DAYS = { day1: 1, day7: 7, day30: 30 } as const;

export function suspensionEndsAt(
  duration: SuspensionDuration,
  now: Date = new Date()
): string | undefined {
  if (duration === 'permanent') return undefined;
  return new Date(now.getTime() + DURATION_DAYS[duration] * 24 * 60 * 60 * 1000).toISOString();
}
