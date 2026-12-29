type Row = Record<string, unknown>;

const db: { row: Row; readFails: boolean; superseded: number } = {
  row: {},
  readFails: false,
  superseded: 0,
};
const mockNotify = jest.fn((..._args: unknown[]) => Promise.resolve([]));

jest.mock('../notifications/notificationFactory', () => ({
  notifyMatchUpdated: (...args: unknown[]) => mockNotify(...args),
}));
jest.mock('../chat/chatService', () => ({
  syncMatchConversationTitle: () => Promise.resolve(),
}));
jest.mock('../supabase', () => {
  const from = (table: string) => {
    let result: { data: unknown; error: unknown } = { data: null, error: null };
    const query: Record<string, unknown> = {
      select: () => {
        if (table === 'match_participant') {
          result.data = [{ player_id: 'host' }, { player_id: 'guest' }];
        } else if (result.data === null && !db.readFails) {
          result.data = { ...db.row, sport: { name: 'tennis' } };
        }
        return query;
      },
      update: (values: Row) => {
        if (table === 'match_time_suggestion') db.superseded += 1;
        else {
          db.row = { ...db.row, ...values };
          // Postgres gives times back with seconds
          for (const key of ['start_time', 'end_time']) {
            db.row[key] = String(db.row[key]).slice(0, 5) + ':00';
          }
          result = { data: { ...db.row }, error: null };
        }
        return query;
      },
      eq: () => query,
      single: () => Promise.resolve(result),
      then: (done: (r: typeof result) => unknown) => Promise.resolve(result).then(done),
    };
    return query;
  };
  return { supabase: { from } };
});

import { updateMatch, type CreateMatchInput } from './matchService';

const FACILITY = {
  id: 'm',
  created_by: 'host',
  match_date: '2027-01-11',
  start_time: '14:00:00',
  end_time: '15:30:00',
  timezone: 'America/Toronto',
  duration: '90',
  custom_duration_minutes: null,
  location_type: 'facility',
  facility_id: 'f1',
  court_id: 'c1',
  location_name: null,
  location_address: null,
  custom_latitude: null,
  custom_longitude: null,
  notes: null,
};
const CUSTOM = {
  ...FACILITY,
  location_type: 'custom',
  facility_id: null,
  court_id: null,
  location_name: 'Parc La Fontaine',
  location_address: '3933 av. du Parc-La Fontaine',
  custom_latitude: '45.5270000',
  custom_longitude: '-73.5690000',
};

// What the edit form sends on every save
const FORM: Partial<CreateMatchInput> = {
  matchDate: '2027-01-11',
  startTime: '14:00',
  endTime: '15:30',
  timezone: 'America/Toronto',
  duration: '90',
  locationType: 'facility',
  facilityId: 'f1',
  courtId: 'c1',
  format: 'singles',
  isCourtFree: true,
};
const CUSTOM_FORM: Partial<CreateMatchInput> = {
  ...FORM,
  locationType: 'custom',
  facilityId: undefined,
  courtId: undefined,
  locationName: 'Parc La Fontaine',
  locationAddress: '3933 av. du Parc-La Fontaine',
  customLatitude: 45.527,
  customLongitude: -73.569,
};

async function save(row: Row, updates: Partial<CreateMatchInput>) {
  db.row = { ...row };
  await updateMatch('m', updates, { skipValidation: true });
  await new Promise(resolve => setTimeout(resolve, 0));
  return mockNotify.mock.calls.map(call => ({ to: call[0], changes: call[2] }));
}

beforeEach(() => {
  mockNotify.mockClear();
  db.readFails = false;
  db.superseded = 0;
});

describe('saving a game without changing its date, time or place', () => {
  it.each<[string, Row, Partial<CreateMatchInput>]>([
    ['the same values again', FACILITY, FORM],
    ['times with seconds', FACILITY, { ...FORM, startTime: '14:00:00', endTime: '15:30:00' }],
    ['only a note', FACILITY, { ...FORM, notes: 'Je serai au terrain 3' }],
    ['the note alone', FACILITY, { notes: 'x' }],
    [
      'cost, format, level and visibility',
      FACILITY,
      {
        ...FORM,
        isCourtFree: false,
        estimatedCost: 20,
        costSplitType: 'creator_pays',
        format: 'doubles',
        playerExpectation: 'competitive',
        minRatingScoreId: 'r',
        visibility: 'private',
      },
    ],
    ['another name for the same time zone', FACILITY, { ...FORM, timezone: 'America/Montreal' }],
    [
      'the same moment in another time zone',
      FACILITY,
      { ...FORM, timezone: 'America/Vancouver', startTime: '11:00', endTime: '12:30' },
    ],
    [
      'the same moment on another date',
      { ...FACILITY, start_time: '01:00:00', end_time: '02:30:00' },
      {
        ...FORM,
        matchDate: '2027-01-10',
        startTime: '22:00',
        endTime: '23:30',
        timezone: 'America/Vancouver',
      },
    ],
    ['a duration that was never stored', { ...FACILITY, duration: null }, FORM],
    [
      'the same duration as a custom one',
      FACILITY,
      { ...FORM, duration: 'custom', customDurationMinutes: 90 },
    ],
    [
      'the same facility picked again',
      FACILITY,
      { ...FORM, locationName: 'Club', locationAddress: '1 rue A' },
    ],
    [
      'a booking on the same court',
      FACILITY,
      { courtStatus: 'booked', facilityId: 'f1', courtId: 'c1' },
    ],
    ['the same custom place', CUSTOM, CUSTOM_FORM],
    [
      'the same custom place, written differently',
      CUSTOM,
      { ...CUSTOM_FORM, locationName: ' parc la  Fontaine ', customLatitude: 45.52701 },
    ],
    [
      'no place, still no place',
      { ...FACILITY, location_type: null, facility_id: null, court_id: null },
      { ...FORM, locationType: 'tbd', facilityId: '', courtId: '' },
    ],
  ])('sends nothing: %s', async (_name, row, updates) => {
    expect(await save(row, updates)).toEqual([]);
    expect(db.superseded).toBe(0);
  });
});

describe('changing the date, time or place of a game', () => {
  it.each<[string, Row, Partial<CreateMatchInput>, string[]]>([
    ['date', FACILITY, { ...FORM, matchDate: '2027-01-12' }, ['matchDate']],
    ['start', FACILITY, { ...FORM, startTime: '15:00', endTime: '16:30' }, ['startTime']],
    ['duration', FACILITY, { ...FORM, duration: '120', endTime: '16:00' }, ['endTime']],
    ['duration alone', FACILITY, { duration: '120' }, ['endTime']],
    ['time zone only', FACILITY, { ...FORM, timezone: 'America/Vancouver' }, ['startTime']],
    ['facility', FACILITY, { ...FORM, facilityId: 'f2' }, ['location']],
    ['court', FACILITY, { ...FORM, courtId: 'c2' }, ['location']],
    ['first court', { ...FACILITY, court_id: null }, FORM, ['location']],
    ['place removed', FACILITY, { ...FORM, locationType: 'tbd' }, ['location']],
    ['facility to custom place', FACILITY, CUSTOM_FORM, ['location']],
    ['custom name', CUSTOM, { ...CUSTOM_FORM, locationName: 'Parc Jarry' }, ['location']],
    ['custom address', CUSTOM, { ...CUSTOM_FORM, locationAddress: '1 rue B' }, ['location']],
    ['custom point on the map', CUSTOM, { ...CUSTOM_FORM, customLatitude: 45.54 }, ['location']],
    [
      'several at once',
      FACILITY,
      {
        ...FORM,
        matchDate: '2027-01-12',
        startTime: '18:00',
        endTime: '19:00',
        duration: '60',
        facilityId: 'f2',
        notes: 'x',
      },
      ['matchDate', 'startTime', 'endTime', 'location'],
    ],
  ])('sends one notice, to the other players: %s', async (_name, row, updates, changes) => {
    expect(await save(row, updates)).toEqual([{ to: ['guest'], changes }]);
    expect(db.superseded).toBe(changes.every(change => change === 'location') ? 0 : 1);
  });

  it('still tells the players when the previous values could not be read', async () => {
    db.readFails = true;
    expect(await save(FACILITY, { ...FORM, startTime: '15:00' })).toHaveLength(1);
    mockNotify.mockClear();
    expect(await save(FACILITY, { notes: 'x' })).toEqual([]);
  });
});
