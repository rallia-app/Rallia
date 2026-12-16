/** Answer keys for the organizer demo form; the DB CHECK constraints mirror them. */
export const ORGANIZER_TYPES = ['volunteer', 'club', 'business', 'coach', 'other'] as const;
export const FORMATS = ['league', 'tournament'] as const;
export const SPORTS = ['tennis', 'pickleball', 'other'] as const;
export const PLAYER_COUNTS = ['under_16', '16_32', '33_64', 'over_64'] as const;
export const PAID_EVENTS = ['free', 'paid', 'both', 'unsure'] as const;

export type OrganizerType = (typeof ORGANIZER_TYPES)[number];
export type Format = (typeof FORMATS)[number];
export type Sport = (typeof SPORTS)[number];
export type PlayerCount = (typeof PLAYER_COUNTS)[number];
export type PaidEvents = (typeof PAID_EVENTS)[number];

export interface DemoAttribution {
  source?: string;
  utm?: { source?: string; medium?: string; campaign?: string; term?: string; content?: string };
}
