import {
  defaultRegistrationClose,
  endOfLocalDay,
  formatDeadline,
  lastDayOf,
  movedRegistrationClose,
  refundCutoffFor,
  refundDeadline,
} from './deadlines';

const at = (month: number, day: number, hour = 0, minute = 0) =>
  new Date(2026, month - 1, day, hour, minute);
const day = (d: Date) => `${d.getMonth() + 1}-${d.getDate()}`;

describe('refund day picked in the form', () => {
  const closes = at(10, 11); // start October 12, closes 24 hours before

  it('covers the whole chosen day', () => {
    const cutoff = refundCutoffFor(at(10, 5), closes);
    expect(at(10, 5, 22) < cutoff).toBe(true);
    expect(at(10, 6) > cutoff).toBe(true);
    expect(day(lastDayOf(cutoff))).toBe('10-5');
  });

  it('defaults to the end of sign-up and never goes past it', () => {
    expect(refundCutoffFor(null, closes)).toEqual(closes);
    expect(refundCutoffFor(at(10, 12), closes)).toEqual(closes);
    expect(day(lastDayOf(refundCutoffFor(null, closes)))).toBe('10-10');
  });
});

describe('date shown to players', () => {
  it('is the last day a refund really works', () => {
    // Saved by the older form: midnight at the start of October 5.
    expect(formatDeadline(at(10, 5), 'en-US')).toBe('Oct 4, 2026');
    expect(formatDeadline(endOfLocalDay(at(10, 5)), 'en-US')).toBe('Oct 5, 2026');
  });

  it('gives the time when it stops during the day', () => {
    expect(formatDeadline(at(10, 5, 15, 12), 'en-US')).toMatch(/^Oct 5, 2026, 3:12\sPM$/);
  });

  it('stops with sign-up when that comes first', () => {
    expect(refundDeadline(at(10, 12), at(10, 11))).toEqual(at(10, 11));
    expect(refundDeadline(at(10, 5), at(10, 11))).toEqual(at(10, 5));
    expect(refundDeadline(null, at(10, 11))).toEqual(at(10, 11));
    expect(refundDeadline(null, at(10, 11), at(10, 9))).toEqual(at(10, 9));
    expect(refundDeadline(null, null)).toBeNull();
  });
});

describe('sign-up closing', () => {
  const now = at(10, 1, 9);

  it('defaults to 24 hours before the start, or the start when that is past', () => {
    expect(defaultRegistrationClose(at(10, 12), now)).toEqual(at(10, 11));
    expect(defaultRegistrationClose(at(10, 2), now)).toEqual(at(10, 2));
  });

  it('follows the start, later or sooner', () => {
    expect(movedRegistrationClose(at(10, 11), at(10, 12), at(10, 26), now)).toEqual(at(10, 25));
    expect(movedRegistrationClose(at(10, 9), at(10, 12), at(10, 10), now)).toEqual(at(10, 7));
  });

  it('never closes sign-up on the spot', () => {
    expect(movedRegistrationClose(at(10, 5), at(10, 12), at(10, 3), now)).toEqual(at(10, 3));
    expect(movedRegistrationClose(at(10, 11), at(10, 12), at(10, 1), now)).toEqual(at(10, 11));
    expect(movedRegistrationClose(at(9, 20), at(10, 12), at(10, 12), now)).toEqual(at(9, 20));
  });
});
