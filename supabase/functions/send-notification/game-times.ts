/** A game as stored: day and hours on the clock of its own time zone. */
export interface GameSchedule {
  match_date: string;
  start_time: string;
  end_time: string | null;
  duration: string | null;
  custom_duration_minutes: number | null;
  timezone: string;
}

export interface GameTimes {
  start: Date;
  end: Date;
}

/** Types whose e-mail offers to add the game to a calendar. */
export const CALENDAR_TYPES = new Set<string>([
  'match_invitation',
  'match_join_accepted',
  'match_starting_soon',
  'match_check_in_available',
  'reminder',
]);

/** Minutes the zone is ahead of UTC at that instant. */
function zoneOffset(instant: number, timezone: string): number {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-US', {
      timeZone: timezone,
      hourCycle: 'h23',
      year: 'numeric',
      month: 'numeric',
      day: 'numeric',
      hour: 'numeric',
      minute: 'numeric',
    })
      .formatToParts(instant)
      .map(p => [p.type, Number(p.value)])
  );
  const local = Date.UTC(parts.year, parts.month - 1, parts.day, parts.hour, parts.minute);
  return Math.round((local - instant) / 60_000);
}

function minutesOfDay(time: string | null): number | null {
  const m = /^(\d{1,2}):(\d{2})/.exec(time ?? '');
  return m ? Number(m[1]) * 60 + Number(m[2]) : null;
}

function lengthInMinutes(game: GameSchedule, startMinutes: number): number {
  const chosen =
    game.duration === 'custom' ? game.custom_duration_minutes : Number(game.duration ?? 0);
  if (chosen && chosen > 0) return chosen;
  const end = minutesOfDay(game.end_time);
  // An end before the start is on the next day.
  return end === null || end === startMinutes ? 60 : (end - startMinutes + 1440) % 1440;
}

/** When a game really starts and ends, or null when its schedule can't be read. */
export function gameTimes(game: GameSchedule): GameTimes | null {
  const day = /^(\d{4})-(\d{2})-(\d{2})/.exec(game.match_date);
  const minutes = minutesOfDay(game.start_time);
  if (!day || minutes === null) return null;
  try {
    const local = Date.UTC(Number(day[1]), Number(day[2]) - 1, Number(day[3]), 0, minutes);
    // Asked twice: the first answer can be from the other side of a clock change.
    const guess = local - zoneOffset(local, game.timezone) * 60_000;
    const start = local - zoneOffset(guess, game.timezone) * 60_000;
    return {
      start: new Date(start),
      end: new Date(start + lengthInMinutes(game, minutes) * 60_000),
    };
  } catch {
    return null;
  }
}
