const DAY_MS = 24 * 60 * 60 * 1000;

/** Last moment of that local day. A deadline picked as a day covers all of it. */
export function endOfLocalDay(date: Date): Date {
  const d = new Date(date);
  d.setHours(23, 59, 59, 999);
  return d;
}

/** The last day a deadline still covers: midnight belongs to the day before. */
export function lastDayOf(deadline: Date | string): Date {
  return new Date(new Date(deadline).getTime() - 1);
}

/** When refunds really stop: the cutoff, the end of sign-up or the start, whichever is first. */
export function refundDeadline(...limits: (Date | string | null | undefined)[]): Date | null {
  const times = limits.filter(d => d != null).map(d => new Date(d).getTime());
  return times.length > 0 ? new Date(Math.min(...times)) : null;
}

/** "Oct 10, 2026", with the time when the deadline falls during the day. */
export function formatDeadline(deadline: Date | string, locale: string): string {
  const last = lastDayOf(deadline);
  const coversWholeDay = endOfLocalDay(last).getTime() - last.getTime() < 60 * 1000;
  return (coversWholeDay ? last : new Date(deadline)).toLocaleString(locale, {
    year: 'numeric',
    month: 'short',
    day: 'numeric',
    ...(coversWholeDay ? {} : { hour: 'numeric', minute: '2-digit' }),
  });
}

/** 24 hours before the start, or the start itself when that is already past. */
export function defaultRegistrationClose(startDate: Date, now: Date = new Date()): Date {
  const dayBefore = new Date(startDate.getTime() - DAY_MS);
  return dayBefore > now ? dayBefore : startDate;
}

/**
 * Closing time after the start moved: as long before the new start as it was
 * before the old one. Never closes sign-up on the spot; if the new start is
 * already past, nothing moves.
 */
export function movedRegistrationClose(
  closesAt: Date,
  oldStart: Date,
  newStart: Date,
  now: Date = new Date()
): Date {
  if (newStart <= now || newStart.getTime() === oldStart.getTime()) return closesAt;
  const moved = new Date(newStart.getTime() - (oldStart.getTime() - closesAt.getTime()));
  return moved > now ? moved : newStart;
}

/** The refund day saved by the event forms: whole day, and only while players can leave. */
export function refundCutoffFor(day: Date | null, latest: Date): Date {
  if (!day) return latest;
  const cutoff = endOfLocalDay(day);
  return cutoff < latest ? cutoff : latest;
}
