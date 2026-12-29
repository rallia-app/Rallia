import type { Match } from '@rallia/shared-types';
import { createDateInTimezone } from '@rallia/shared-utils';

export const GAME_CHANGE_COLUMNS =
  'match_date, start_time, end_time, timezone, duration, custom_duration_minutes, location_type, facility_id, court_id, location_name, location_address, custom_latitude, custom_longitude' as const;

export type GameSchedule = Pick<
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
>;

export type GameChange = 'matchDate' | 'startTime' | 'endTime' | 'location';

const DAY_MINUTES = 24 * 60;
// About 50 m: a place looked up again can come back slightly moved.
const SAME_PLACE_DEGREES = 0.0005;

const minutesOf = (time: string) => {
  const [hours, minutes] = time.split(':').map(Number);
  return hours * 60 + minutes;
};

const windowMinutes = (g: GameSchedule) =>
  (minutesOf(g.end_time) - minutesOf(g.start_time) + DAY_MINUTES) % DAY_MINUTES;

const durationMinutes = (g: GameSchedule) => {
  if (!g.duration) return windowMinutes(g);
  return g.duration === 'custom'
    ? (g.custom_duration_minutes ?? windowMinutes(g))
    : Number(g.duration);
};

const startsAt = (g: GameSchedule) =>
  createDateInTimezone(g.match_date, g.start_time, g.timezone || 'UTC').getTime();

const text = (value: string | null) => (value ?? '').trim().replace(/\s+/g, ' ').toLowerCase();

const movedOnMap = (a: number | string | null, b: number | string | null) =>
  a != null && b != null && Math.abs(Number(a) - Number(b)) > SAME_PLACE_DEGREES;

function placeChanged(before: GameSchedule, after: GameSchedule): boolean {
  const type = after.location_type ?? 'tbd';
  if ((before.location_type ?? 'tbd') !== type) return true;
  if (type === 'tbd') return false;
  if (before.facility_id !== after.facility_id || before.court_id !== after.court_id) return true;
  // The name and address of a facility are copies: only its id counts.
  if (after.facility_id) return false;
  return (
    text(before.location_name) !== text(after.location_name) ||
    text(before.location_address) !== text(after.location_address) ||
    movedOnMap(before.custom_latitude, after.custom_latitude) ||
    movedOnMap(before.custom_longitude, after.custom_longitude)
  );
}

/** What really changed for the players: the date, the time or the place. */
export function getGameChanges(before: GameSchedule, after: GameSchedule): GameChange[] {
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
  return changes;
}
