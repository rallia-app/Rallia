import { execFileSync } from 'child_process';
import { readFileSync } from 'fs';
import { join } from 'path';
import { ModuleKind, transpile } from 'typescript';

const source = transpile(readFileSync(join(__dirname, 'calendarDate.ts'), 'utf8'), {
  module: ModuleKind.CommonJS,
});

// Jest cannot change time zone mid-run, so each zone gets its own process.
function inZone(zone: string, expression: string): unknown {
  const script = `${source}; process.stdout.write(JSON.stringify(${expression}))`;
  return JSON.parse(
    execFileSync(process.execPath, ['-e', script], {
      env: { ...process.env, TZ: zone },
      encoding: 'utf8',
    })
  );
}

// West of UTC shifts reads, east of UTC shifts saves.
describe.each([
  ['America/Montreal', 300],
  ['UTC', 0],
  ['Asia/Tokyo', -540],
])('calendar dates in %s', (zone, offset) => {
  it('runs in that zone', () => {
    expect(inZone(zone, 'new Date(2000, 0, 1).getTimezoneOffset()')).toBe(offset);
  });

  it('reads the stored day', () => {
    expect(
      inZone(
        zone,
        "(d => [d.getFullYear(), d.getMonth(), d.getDate()])(parseCalendarDate('1990-01-01'))"
      )
    ).toEqual([1990, 0, 1]);
  });

  it('gives back the stored day when nothing changed', () => {
    const days = ['1990-01-01', '2000-02-29', '1987-04-05', '1999-12-31'];
    expect(
      inZone(
        zone,
        `${JSON.stringify(days)}.map(day => toCalendarDateString(parseCalendarDate(day)))`
      )
    ).toEqual(days);
  });

  it('saves the picked day whatever its time', () => {
    expect(
      inZone(
        zone,
        '[toCalendarDateString(new Date(1990, 0, 1)), toCalendarDateString(new Date(1990, 0, 1, 23, 59))]'
      )
    ).toEqual(['1990-01-01', '1990-01-01']);
  });

  it('keeps timestamps as they are', () => {
    expect(inZone(zone, "parseCalendarDate('2026-12-24T17:00:00Z').getTime()")).toBe(
      Date.UTC(2026, 11, 24, 17)
    );
  });
});
