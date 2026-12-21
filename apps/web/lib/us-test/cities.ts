/**
 * US city test (/us/[city]), January 2027.
 *
 * Two Meta ad cells, San Diego and San Francisco, land on a smoke-test funnel:
 * a sign-up page and tennis profile, with the city's not-open status revealed
 * right after the account step. Everything the page, the wizard and the route handlers agree on
 * lives here.
 */

export const US_TEST_CITIES = ['san-diego', 'san-francisco'] as const;
export type UsTestCity = (typeof US_TEST_CITIES)[number];

/** NTRP options offered in the level step. Keys into onboarding.ratingStep.ntrpDescriptions. */
export const US_TEST_LEVELS = ['2.5', '3.0', '3.5', '4.0', '4.5', '5.0', '5.5'] as const;
export type UsTestLevel = (typeof US_TEST_LEVELS)[number];

export const US_TEST_FORMATS = ['singles', 'doubles', 'both'] as const;
export type UsTestFormat = (typeof US_TEST_FORMATS)[number];

/** Stable keys for the post-signup steps; copy can change, these must not. */
export const US_TEST_FEATURES = [
  'matchmaking',
  'leagues_tournaments',
  'social_events',
  'coaching',
] as const;
export type UsTestFeature = (typeof US_TEST_FEATURES)[number];

export const US_TEST_FREQUENCIES = ['weekly', 'two_three', 'more'] as const;
export type UsTestFrequency = (typeof US_TEST_FREQUENCIES)[number];

export const US_TEST_ORGANIZER = ['no', 'friends', 'league_club', 'events'] as const;
export type UsTestOrganizer = (typeof US_TEST_ORGANIZER)[number];

export const US_TEST_FIND_METHODS = [
  'facebook_groups',
  'club_league',
  'friends',
  'apps',
  'at_courts',
  'struggle',
  'other',
] as const;
export type UsTestFindMethod = (typeof US_TEST_FIND_METHODS)[number];

/** utm_campaign on invite links shared from the reveal step. */
export const US_TEST_INVITE_CAMPAIGN = 'us_test_2027_01';

export interface UsTestCourt {
  name: string;
  courts: number;
  lights: boolean;
}

export interface UsTestCityConfig {
  slug: UsTestCity;
  name: string;
  /** The ZIP the courts list is written against; also the ZIP field placeholder. */
  defaultZip: string;
  /** Neighborhood the default ZIP sits in, for "Courts near {hood}". */
  hood: string;
  courts: UsTestCourt[];
}

// Public courts inside each 10 km test core (city-selection/step2/courts). Lights only where confirmed.
export const US_TEST_CITY_CONFIG: Record<UsTestCity, UsTestCityConfig> = {
  'san-diego': {
    slug: 'san-diego',
    name: 'San Diego',
    defaultZip: '92104',
    hood: 'North Park',
    courts: [
      { name: 'Balboa Tennis Club at Morley Field', courts: 25, lights: true },
      { name: 'Colina del Sol Park', courts: 6, lights: false },
      { name: 'City Heights Recreation Center', courts: 4, lights: false },
    ],
  },
  'san-francisco': {
    slug: 'san-francisco',
    name: 'San Francisco',
    defaultZip: '94114',
    hood: 'Mission Dolores',
    courts: [
      { name: 'Dolores Park', courts: 6, lights: false },
      { name: 'Corona Heights Park', courts: 4, lights: false },
      { name: 'Buena Vista Park', courts: 2, lights: false },
    ],
  },
};

export function isUsTestCity(value: string): value is UsTestCity {
  return (US_TEST_CITIES as readonly string[]).includes(value);
}
