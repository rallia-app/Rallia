/**
 * What the public games list hands out: the fields its cards and map show, and
 * nothing else. `profile!player_id_fkey` disambiguates the embed (player has
 * two foreign keys to profile).
 */
export const PUBLIC_MATCH_SELECT = `id, match_date, start_time, end_time, format, join_mode, player_expectation, court_status, is_court_free, estimated_cost, location_name, custom_latitude, custom_longitude, sport:sport_id (name, slug), facility:facility_id (name, city, latitude, longitude), court:court_id (name), participants:match_participant (status, is_host, player_id, player:player_id (profile!player_id_fkey (display_name, profile_picture_url))), min_rating_score:min_rating_score_id (label)`;

interface ParticipantRow {
  status: string | null;
  is_host: boolean | null;
  player_id: string;
  player: unknown;
}

/** Keeps the confirmed players, without their account id, and the viewer's own place. */
export function toPublicMatch<T extends { participants: ParticipantRow[] | null }>(
  match: T,
  viewerId: string | null
) {
  return {
    ...match,
    participants: (match.participants ?? [])
      .filter(p => p.status === 'joined' || p.player_id === viewerId)
      .map(({ player_id, ...shown }) => (player_id === viewerId ? { ...shown, player_id } : shown)),
  };
}
