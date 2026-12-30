import type { Match } from '@rallia/shared-types';
import { createDateInTimezone } from '@rallia/shared-utils';

export const GAME_CHANGE_COLUMNS =
  'match_date, start_time, end_time, timezone, duration, custom_duration_minutes, location_type, facility_id, court_id, location_name, location_address, custom_latitude, custom_longitude, is_court_free, estimated_cost, cost_split_type, format, player_expectation' as const;

export type GameDetails = Pick<
  Match,
  | 'match_date'
  | 'start_time'
  | 'end_time'
  | 'timezone'
  | 'duration'
  | 'custom_duration_minutes'
  | 'location_type'
  | 'facility_id'
  | 'court_id'
  | 'location_name'
  | 'location_address'
  | 'custom_latitude'
  | 'custom_longitude'
  | 'is_court_free'
  | 'estimated_cost'
  | 'cost_split_type'
  | 'format'
  | 'player_expectation'
>;

export type GameChange =
  | 'matchDate'
  | 'startTime'
  | 'endTime'
  | 'location'
  | 'cost'
  | 'format'
  | 'playerExpectation';

const DAY_MINUTES = 24 * 60;
// About 50 m: a place looked up again can come back slightly moved.
const SAME_PLACE_DEGREES = 0.0005;

const minutesOf = (time: string) => {
  const [hours, minutes] = time.split(':').map(Number);
  return hours * 60 + minutes;
};

const windowMinutes = (g: GameDetails) =>
  (minutesOf(g.end_time) - minutesOf(g.start_time) + DAY_MINUTES) % DAY_MINUTES;

const durationMinutes = (g: GameDetails) => {
  if (!g.duration) return windowMinutes(g);
  return g.duration === 'custom'
    ? (g.custom_duration_minutes ?? windowMinutes(g))
    : Number(g.duration);
};

const startsAt = (g: GameDetails) =>
  createDateInTimezone(g.match_date, g.start_time, g.timezone || 'UTC').getTime();

const text = (value: string | null) => (value ?? '').trim().replace(/\s+/g, ' ').toLowerCase();

const movedOnMap = (a: number | string | null, b: number | string | null) =>
  a != null && b != null && Math.abs(Number(a) - Number(b)) > SAME_PLACE_DEGREES;

function placeChanged(before: GameDetails, after: GameDetails): boolean {
  const type = after.location_type ?? 'tbd';
  if ((before.location_type ?? 'tbd') !== type) return true;
  if (type === 'tbd') return false;
  if ((before.facility_id ?? null) !== (after.facility_id ?? null)) return true;
  if ((before.court_id ?? null) !== (after.court_id ?? null)) return true;
  // The name and address of a facility are copies: only its id counts.
  if (after.facility_id) return false;
  return (
    text(before.location_name) !== text(after.location_name) ||
    text(before.location_address) !== text(after.location_address) ||
    movedOnMap(before.custom_latitude, after.custom_latitude) ||
    movedOnMap(before.custom_longitude, after.custom_longitude)
  );
}

const priceCents = (g: GameDetails) => Math.round(Number(g.estimated_cost ?? 0) * 100);

function costChanged(before: GameDetails, after: GameDetails): boolean {
  const isFree = after.is_court_free ?? true;
  if ((before.is_court_free ?? true) !== isFree) return true;
  // A free court can keep an old price and split: they mean nothing.
  if (isFree) return false;
  return (
    priceCents(before) !== priceCents(after) ||
    (before.cost_split_type ?? 'split_equal') !== (after.cost_split_type ?? 'split_equal')
  );
}

/** What really changed for the players. Anything not listed here is not announced. */
export function getGameChanges(before: GameDetails, after: GameDetails): GameChange[] {
  const changes: GameChange[] = [];
  const zoneChanged = before.timezone !== after.timezone;
  // Same moment written in another time zone: nothing moved.
  if (!zoneChanged || startsAt(before) !== startsAt(after)) {
    if (before.match_date !== after.match_date) changes.push('matchDate');
    if (zoneChanged || minutesOf(before.start_time) !== minutesOf(after.start_time)) {
      changes.push('startTime');
    }
  }
  if (
    windowMinutes(before) !== windowMinutes(after) ||
    durationMinutes(before) !== durationMinutes(after)
  ) {
    changes.push('endTime');
  }
  if (placeChanged(before, after)) changes.push('location');
  if (costChanged(before, after)) changes.push('cost');
  if ((before.format ?? 'singles') !== (after.format ?? 'singles')) changes.push('format');
  if ((before.player_expectation ?? 'both') !== (after.player_expectation ?? 'both')) {
    changes.push('playerExpectation');
  }
  return changes;
}
