import type { SupabaseClient } from '@supabase/supabase-js';
import { createServiceRoleClient } from '@/lib/supabase/server';

const EVENT_TABLES = {
  tournament: { events: 'tournaments', links: 'tournament_invite_links', key: 'tournament_id' },
  league: { events: 'leagues', links: 'league_invite_links', key: 'league_id' },
} as const;

export type EventKind = keyof typeof EVENT_TABLES;

export interface EventPreview<T> {
  event: T;
  isPublic: boolean;
}

// The web Database type deliberately omits the mobile-only event tables.
function eventClient(): SupabaseClient {
  return createServiceRoleClient() as unknown as SupabaseClient;
}

/** The event when it is public, or when `share` is a live invite link to it. */
export async function getEventPreview<T>(
  kind: EventKind,
  id: string,
  share: string | null | undefined,
  columns: string,
  supabase: SupabaseClient = eventClient()
): Promise<EventPreview<T> | null> {
  const { events, links, key } = EVENT_TABLES[kind];
  const { data } = await supabase
    .from(events)
    .select(`access_visibility:visibility, access_status:status, ${columns}`)
    .eq('id', id)
    .maybeSingle();
  if (!data) return null;

  const { access_visibility, access_status, ...event } = data as unknown as {
    access_visibility: string;
    access_status: string;
  };
  if (access_visibility === 'public' && access_status !== 'draft') {
    return { event: event as T, isPublic: true };
  }
  if (!share) return null;

  const { data: link } = await supabase
    .from(links)
    .select('expires_at, revoked_at')
    .eq('token', share)
    .eq(key, id)
    .maybeSingle();
  if (!link || link.revoked_at) return null;
  if (link.expires_at && new Date(link.expires_at) <= new Date()) return null;
  return { event: event as T, isPublic: false };
}

export interface LeagueSessionPreview {
  scheduled_at: string;
  timezone: string;
}

/** A published session, only when it belongs to the league being shown. */
export async function getLeagueSessionPreview(
  sessionId: string,
  leagueId: string,
  supabase: SupabaseClient = eventClient()
): Promise<LeagueSessionPreview | null> {
  const { data } = await supabase
    .from('sessions')
    .select('scheduled_at, timezone, season:season_id!inner (league_id)')
    .eq('id', sessionId)
    .eq('season.league_id', leagueId)
    .neq('status', 'draft')
    .maybeSingle();
  if (!data) return null;
  return { scheduled_at: data.scheduled_at, timezone: data.timezone };
}
