/**
 * Tests for useUnreadConversationsCount: the chat tab badge follows the
 * selected sport, and a refresh of the player's counts reaches it.
 */

import { act, renderHook, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { createElement, type ReactNode } from 'react';
import { chatKeys, useUnreadConversationsCount } from './useChat';

jest.mock('@rallia/shared-services', () => ({
  getUnreadConversationsCount: jest.fn(),
  Logger: { error: jest.fn(), warn: jest.fn(), info: jest.fn() },
}));

import { getUnreadConversationsCount } from '@rallia/shared-services';

const PLAYER = 'player-1';
const server: Record<string, number> = {};

function setup(initial: { sport?: string; enabled?: boolean }) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const wrapper = ({ children }: { children: ReactNode }) =>
    createElement(QueryClientProvider, { client: queryClient }, children);
  const view = renderHook(
    ({ sport, enabled }: { sport?: string; enabled?: boolean }) =>
      useUnreadConversationsCount(PLAYER, sport, enabled),
    { wrapper, initialProps: initial }
  );
  return { queryClient, ...view };
}

beforeEach(() => {
  Object.assign(server, { tennis: 0, pickleball: 3 });
  (getUnreadConversationsCount as jest.Mock)
    .mockReset()
    .mockImplementation((_player: string, sport: string) => Promise.resolve(server[sport]));
});

describe('useUnreadConversationsCount', () => {
  it('changes with the sport and never shows the other sport’s count', async () => {
    const { result, rerender } = setup({ sport: 'tennis' });
    await waitFor(() => expect(result.current.data).toBe(0));

    rerender({ sport: 'pickleball' });
    expect(result.current.data).toBeUndefined();
    await waitFor(() => expect(result.current.data).toBe(3));

    rerender({ sport: 'tennis' });
    expect(result.current.data).toBe(0);
  });

  it('refreshes when the counts of the player are invalidated without a sport', async () => {
    const { queryClient, result } = setup({ sport: 'tennis' });
    await waitFor(() => expect(result.current.data).toBe(0));

    server.tennis = 1;
    await act(() =>
      queryClient.invalidateQueries({ queryKey: chatKeys.unreadConversationsCount(PLAYER) })
    );
    await waitFor(() => expect(result.current.data).toBe(1));
  });

  it('waits until the sport is known', () => {
    setup({ enabled: false });
    expect(getUnreadConversationsCount).not.toHaveBeenCalled();
  });
});
