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

import { previewGameChanges, updateMatch, type CreateMatchInput } from './matchService';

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
  is_court_free: true,
  estimated_cost: null,
  cost_split_type: 'split_equal',
  format: 'singles',
  player_expectation: 'both',
  notes: null,
};
const PAID = { ...FACILITY, is_court_free: false, estimated_cost: 20 };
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
  playerExpectation: 'both',
  isCourtFree: true,
  costSplitType: 'equal',
};
const PAID_FORM: Partial<CreateMatchInput> = { ...FORM, isCourtFree: false, estimatedCost: 20 };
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
  const sent = mockNotify.mock.calls.map(call => ({ to: call[0], changes: call[2] }));
  // The confirmation dialog must announce exactly what is sent
  if (!db.readFails) {
    const preview = previewGameChanges(
      row as unknown as Parameters<typeof previewGameChanges>[0],
      updates
    );
    expect(preview).toEqual(sent[0]?.changes ?? []);
  }
  return sent;
}

beforeEach(() => {
  mockNotify.mockClear();
  db.readFails = false;
  db.superseded = 0;
});

describe('saving a game without changing anything that matters to the players', () => {
  it.each<[string, Row, Partial<CreateMatchInput>]>([
    ['the same values again', FACILITY, FORM],
    ['times with seconds', FACILITY, { ...FORM, startTime: '14:00:00', endTime: '15:30:00' }],
    ['only a note', FACILITY, { ...FORM, notes: 'Je serai au terrain 3' }],
    ['the note alone', FACILITY, { notes: 'x' }],
    [
      'level, gender, visibility, join mode, court status and note',
      FACILITY,
      {
        ...FORM,
        minRatingScoreId: 'r',
        preferredOpponentGender: 'female',
        visibility: 'private',
        visibleInGroups: false,
        visibleInCommunities: false,
        joinMode: 'request',
        courtStatus: 'to_book',
        notes: 'x',
      },
    ],
    ['the same price and split', PAID, PAID_FORM],
    ['the same price as text', { ...PAID, estimated_cost: '20.00' }, PAID_FORM],
    [
      'an empty price, now 0',
      { ...PAID, estimated_cost: null },
      { ...PAID_FORM, estimatedCost: 0 },
    ],
    [
      'a price of 0, now empty',
      { ...PAID, estimated_cost: 0 },
      { ...PAID_FORM, estimatedCost: undefined },
    ],
    ['a price on a free court', FACILITY, { ...FORM, estimatedCost: 20 }],
    [
      'an old price on a free court',
      { ...FACILITY, estimated_cost: 20 },
      { ...FORM, estimatedCost: 0 },
    ],
    ['a split on a free court', FACILITY, { ...FORM, costSplitType: 'creator_pays' }],
    [
      'defaults that were never stored',
      { ...FACILITY, is_court_free: null, cost_split_type: null, format: null },
      FORM,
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

describe('changing something that matters to the players', () => {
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
    ['price', PAID, { ...PAID_FORM, estimatedCost: 24.5 }, ['cost']],
    ['free to paid', FACILITY, PAID_FORM, ['cost']],
    ['paid to free', PAID, { ...FORM, estimatedCost: undefined }, ['cost']],
    ['split', PAID, { ...PAID_FORM, costSplitType: 'creator_pays' }, ['cost']],
    ['singles to doubles', FACILITY, { ...FORM, format: 'doubles' }, ['format']],
    ['doubles to singles', { ...FACILITY, format: 'doubles' }, FORM, ['format']],
    [
      'type of game',
      FACILITY,
      { ...FORM, playerExpectation: 'competitive' },
      ['playerExpectation'],
    ],
    [
      'practice to competitive',
      { ...FACILITY, player_expectation: 'casual' },
      { ...FORM, playerExpectation: 'competitive' },
      ['playerExpectation'],
    ],
    [
      'a paid booking on the same court',
      FACILITY,
      {
        courtStatus: 'booked',
        facilityId: 'f1',
        courtId: 'c1',
        isCourtFree: false,
        estimatedCost: 20,
      },
      ['cost'],
    ],
    [
      'cost, format and type together',
      FACILITY,
      { ...PAID_FORM, format: 'doubles', playerExpectation: 'casual' },
      ['cost', 'format', 'playerExpectation'],
    ],
    [
      'everything at once',
      FACILITY,
      {
        ...PAID_FORM,
        matchDate: '2027-01-12',
        startTime: '18:00',
        endTime: '19:00',
        duration: '60',
        facilityId: 'f2',
        format: 'doubles',
        playerExpectation: 'competitive',
        minRatingScoreId: 'r',
      },
      ['matchDate', 'startTime', 'endTime', 'location', 'cost', 'format', 'playerExpectation'],
    ],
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
    // A proposed time stays open unless the date or time changed
    const newTime = ['matchDate', 'startTime', 'endTime'].some(field => changes.includes(field));
    expect(db.superseded).toBe(newTime ? 1 : 0);
  });

  it('still tells the players when the previous values could not be read', async () => {
    db.readFails = true;
    expect(await save(FACILITY, { ...FORM, startTime: '15:00' })).toHaveLength(1);
    mockNotify.mockClear();
    expect(await save(FACILITY, { notes: 'x' })).toEqual([]);
  });
});
