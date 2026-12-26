/**
 * Blocking must take effect everywhere at once: block list, favourite, inbox
 * and unread counts, without waiting for the next refetch.
 */

import { act, renderHook, waitFor } from '@testing-library/react';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { createElement, type ReactNode } from 'react';
import { chatKeys } from './useChat';
import { useBlockedStatus, useBlockedUserIds } from './useBlockedStatus';

jest.mock('@rallia/shared-services', () => ({
  supabase: { from: jest.fn() },
  Logger: { error: jest.fn(), warn: jest.fn(), info: jest.fn() },
}));

import { supabase } from '@rallia/shared-services';

const ME = 'me';
const THEM = 'them';
const mockFrom = supabase.from as jest.Mock;

let blocks: string[];
let readFails: boolean;

/** Just enough of player_block: insert, delete, and the two reads. */
function playerBlock() {
  let op = 'list';
  const query = {
    select: () => query,
    eq: () => query,
    insert: (row: { blocked_player_id: string }) => {
      blocks.push(row.blocked_player_id);
      return Promise.resolve({ error: null });
    },
    delete: () => {
      op = 'delete';
      return query;
    },
    maybeSingle: () => Promise.resolve({ data: blocks.length ? { id: 'x' } : null, error: null }),
    then: (resolve: (v: unknown) => void) => {
      if (op === 'delete') blocks = [];
      resolve(
        readFails
          ? { data: null, error: new Error('offline') }
          : { data: blocks.map(id => ({ blocked_player_id: id })), error: null }
      );
    },
  };
  return query;
}

function setup() {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  const wrapper = ({ children }: { children: ReactNode }) =>
    createElement(QueryClientProvider, { client: queryClient }, children);
  return { queryClient, wrapper };
}

beforeEach(() => {
  blocks = [];
  readFails = false;
  mockFrom.mockReset();
  mockFrom.mockImplementation(playerBlock);
  jest.spyOn(console, 'error').mockImplementation(() => {});
});

afterEach(() => jest.restoreAllMocks());

describe('useBlockedStatus', () => {
  it('updates the block list, the favourite and the chats when blocking', async () => {
    const { queryClient, wrapper } = setup();
    queryClient.setQueryData(['favoriteStatus', ME, THEM], true);
    queryClient.setQueryData(['favoriteUserIds', ME], new Set([THEM]));
    queryClient.setQueryData(['blockedUserIds', ME], new Set<string>());
    queryClient.setQueryData(chatKeys.playerConversations(ME), []);
    queryClient.setQueryData(chatKeys.unreadCount(ME), 3);

    const { result } = renderHook(() => useBlockedStatus(ME, THEM), { wrapper });
    await waitFor(() => expect(result.current.isLoading).toBe(false));
    await act(() => result.current.blockUser());

    await waitFor(() => expect(result.current.isBlocked).toBe(true));
    expect(blocks).toEqual([THEM]);
    expect(queryClient.getQueryData(['favoriteStatus', ME, THEM])).toBe(false);
    expect(queryClient.getQueryData(['blockedUserIds', ME])).toEqual(new Set([THEM]));
    for (const key of [
      ['favoriteUserIds', ME],
      chatKeys.playerConversations(ME),
      chatKeys.unreadCount(ME),
    ]) {
      expect(queryClient.getQueryState(key)?.isInvalidated).toBe(true);
    }
  });

  it('restores the chats when unblocking, without bringing the favourite back', async () => {
    blocks = [THEM];
    const { queryClient, wrapper } = setup();
    queryClient.setQueryData(['favoriteStatus', ME, THEM], false);
    queryClient.setQueryData(['blockedUserIds', ME], new Set([THEM]));

    const { result } = renderHook(() => useBlockedStatus(ME, THEM), { wrapper });
    await waitFor(() => expect(result.current.isBlocked).toBe(true));
    await act(() => result.current.unblockUser());

    await waitFor(() => expect(result.current.isBlocked).toBe(false));
    expect(queryClient.getQueryData(['blockedUserIds', ME])).toEqual(new Set());
    expect(queryClient.getQueryData(['favoriteStatus', ME, THEM])).toBe(false);
  });
});

describe('useBlockedUserIds', () => {
  it('reports a failed read instead of pretending nobody is blocked', async () => {
    readFails = true;
    const { wrapper } = setup();
    const { result } = renderHook(() => useBlockedUserIds(ME), { wrapper });
    await waitFor(() => expect(result.current.isError).toBe(true));
    expect(result.current.data).toBeUndefined();
  });
});
