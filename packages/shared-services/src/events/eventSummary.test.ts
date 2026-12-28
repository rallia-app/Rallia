import type { LeagueListItem } from '../leagues';

import { leagueToEventSummary } from './eventSummary';

const league = (status: LeagueListItem['status']) =>
  leagueToEventSummary({ status, member_count: 4 } as LeagueListItem).phase;

describe('league phase', () => {
  it('an active league can be joined', () => expect(league('active')).toBe('joinable'));
  it('a paused league is not about to start', () => expect(league('paused')).toBe('running'));
  it('a closed league is closed', () => expect(league('closed')).toBe('closed'));
});
