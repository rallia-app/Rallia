import { describe, it, expect, jest } from '@jest/globals';
import { render, screen } from '@testing-library/react';
import React from 'react';

jest.mock('@expo/vector-icons', () => ({ Ionicons: () => null }));
jest.mock('./PlayerSlotRow', () => ({ PlayerSlotRow: () => null, buildPlayerSlots: () => [] }));
jest.mock('react-native-gesture-handler', () => ({
  ScrollView: ({ children }: { children: React.ReactNode }) => <>{children}</>,
}));

import MatchCard, { type MatchCardProps } from './MatchCard';

const GUEST = 'guest';

function renderCard(joinMode: 'direct' | 'request', status: 'pending' | null, joined = 1) {
  const participants = Array.from({ length: joined }, (_, i) => ({
    id: `p${i}`,
    player_id: `player-${i}`,
    status: 'joined',
    is_host: i === 0,
  }));
  if (status) participants.push({ id: 'g', player_id: GUEST, status, is_host: false });
  const tomorrow = new Date(Date.now() + 86_400_000).toISOString().slice(0, 10);
  const match = {
    id: 'm1',
    created_by: 'player-0',
    match_date: tomorrow,
    start_time: '18:00:00',
    end_time: '19:30:00',
    timezone: 'America/Toronto',
    format: 'singles',
    location_type: 'tbd',
    join_mode: joinMode,
    participants,
  };
  render(
    <MatchCard
      {...({
        match,
        isDark: false,
        t: (key: string) => key,
        locale: 'en-US',
        currentPlayerId: GUEST,
      } as unknown as MatchCardProps)}
    />
  );
}

describe('MatchCard button', () => {
  it.each(['direct', 'request'] as const)('an invited player manages it (%s game)', joinMode => {
    renderCard(joinMode, 'pending');
    expect(screen.queryByText('match.cta.manageInvitation')).not.toBeNull();
    expect(screen.queryByText('match.cta.askToJoin')).toBeNull();
  });

  it('anyone else still asks to join an ask-to-join game', () => {
    renderCard('request', null);
    expect(screen.queryByText('match.cta.askToJoin')).not.toBeNull();
  });

  it('a full game offers the waitlist, invited or not', () => {
    renderCard('request', 'pending', 2);
    expect(screen.queryByText('match.cta.joinWaitlist')).not.toBeNull();
  });
});
