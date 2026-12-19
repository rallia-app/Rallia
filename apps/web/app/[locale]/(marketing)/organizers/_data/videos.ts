export interface OrganizerVideo {
  key: 'createTournament' | 'runTournament' | 'createLeague' | 'runLeague';
  src: string;
  poster: string;
}

/** Set once the teaser is produced; the hero falls back to the first tutorial. */
export const TEASER_VIDEO: { src: string; poster: string } | null = null;

export const TUTORIAL_VIDEOS: readonly OrganizerVideo[] = [
  {
    key: 'createTournament',
    src: '/video/organizers/01-create-a-tournament.mp4',
    poster: '/video/organizers/01-create-a-tournament.jpg',
  },
  {
    key: 'runTournament',
    src: '/video/organizers/02-run-a-tournament.mp4',
    poster: '/video/organizers/02-run-a-tournament.jpg',
  },
  {
    key: 'createLeague',
    src: '/video/organizers/03-create-a-league.mp4',
    poster: '/video/organizers/03-create-a-league.jpg',
  },
  {
    key: 'runLeague',
    src: '/video/organizers/04-run-a-league.mp4',
    poster: '/video/organizers/04-run-a-league.jpg',
  },
];
