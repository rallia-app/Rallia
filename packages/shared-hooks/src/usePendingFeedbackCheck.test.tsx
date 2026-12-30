/** After a game, the player rates who they played with, unless that account is gone. */
import { renderHook, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { createElement, type ReactNode } from 'react';

const mockGetMatch = jest.fn();
jest.mock('@rallia/shared-services', () => ({ getMatchNeedingFeedback: () => mockGetMatch() }));

import { usePendingFeedbackCheck } from './usePendingFeedbackCheck';

const seat = (id: string, account_status: string) => ({
  id: `seat-${id}`,
  player_id: id,
  status: 'joined',
  player: { id, profile: { first_name: id, last_name: null, account_status } },
});

const check = async (...others: ReturnType<typeof seat>[]) => {
  const me = seat('me', 'active');
  mockGetMatch.mockResolvedValue({
    match: { id: 'game', participants: [me, ...others] },
    userParticipant: me,
  });
  const onMatchFound = jest.fn();
  const client = new QueryClient();
  const { result } = renderHook(
    () => usePendingFeedbackCheck({ userId: 'me', enabled: true, onMatchFound }),
    {
      wrapper: ({ children }: { children: ReactNode }) =>
        createElement(QueryClientProvider, { client }, children),
    }
  );
  await waitFor(() => expect(result.current.isComplete).toBe(true));
  return onMatchFound.mock.calls.map(([data]) =>
    data.opponents.map((o: { playerId: string }) => o.playerId)
  );
};

it('asks about the opponent', async () => {
  expect(await check(seat('ana', 'active'))).toEqual([['ana']]);
});

it('does not ask about a deleted account', async () => {
  expect(await check(seat('gone', 'deleted'))).toEqual([]);
});

it('still asks about the others in doubles', async () => {
  expect(await check(seat('gone', 'deleted'), seat('ana', 'active'))).toEqual([['ana']]);
});
