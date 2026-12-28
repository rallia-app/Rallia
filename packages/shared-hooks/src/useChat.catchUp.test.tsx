/**
 * Messages written while the phone was not listening (app in the background,
 * network lost) must be there on return: all of them, in order, once each.
 *
 * The server is a list in memory; live updates only reach the phone while
 * `isListening` is true, like the real broadcast channel.
 */

import { act, renderHook, waitFor } from '@testing-library/react';
import {
  focusManager,
  QueryClient,
  QueryClientProvider,
  type InfiniteData,
} from '@tanstack/react-query';
import { createElement, type ReactNode } from 'react';
import { useChatRealtime, useMessages, useSendMessage } from './useChat';

jest.mock('@rallia/shared-services', () => ({
  getMessages: jest.fn(),
  sendMessage: jest.fn(),
  subscribeToMessages: jest.fn(),
  unsubscribeFromChannel: jest.fn(),
  Logger: { error: jest.fn(), warn: jest.fn(), info: jest.fn() },
}));

import {
  getMessages,
  sendMessage,
  subscribeToMessages,
  type MessageEventCallback,
  type MessageWithSender,
} from '@rallia/shared-services';

const CONVERSATION = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const ME = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const START = Date.parse('2026-12-27T12:00:00Z');

type GetMessagesOptions = {
  limit?: number;
  offset?: number;
  before?: { created_at: string; id: string } | null;
};

let server: MessageWithSender[] = [];
let live: MessageEventCallback | null = null;
let isListening = true;
let isOnline = true;

function message(n: number, overrides: Partial<MessageWithSender> = {}): MessageWithSender {
  return {
    id: `m${String(n).padStart(4, '0')}`,
    conversation_id: CONVERSATION,
    sender_id: OTHER,
    content: `message ${n}`,
    status: 'sent',
    created_at: new Date(START + n * 1000).toISOString(),
    deleted_at: null,
    ...overrides,
  } as MessageWithSender;
}

/** Someone writes: stored on the server, and pushed live only if the phone listens. */
function write(msg: MessageWithSender) {
  server.push(msg);
  if (isListening) act(() => live?.onInsert?.(msg));
}

const newestFirst = (a: MessageWithSender, b: MessageWithSender) =>
  b.created_at.localeCompare(a.created_at) || b.id.localeCompare(a.id);

async function readServer(_id: string, options: GetMessagesOptions = {}) {
  const { limit = 50, offset = 0, before } = options;
  if (!isOnline) throw new Error('Network request failed');
  return server
    .filter(m => !m.deleted_at)
    .filter(m => !before || newestFirst(before as MessageWithSender, m) < 0)
    .sort(newestFirst)
    .slice(offset, offset + limit)
    .map(m => ({ ...m }));
}

const returnToApp = () =>
  act(async () => {
    focusManager.setFocused(false);
    focusManager.setFocused(true);
  });

const join = () =>
  act(async () => {
    live?.onSubscribed?.();
  });

async function openChat() {
  const queryClient = new QueryClient({
    // Same freshness as the app: a return within 2 minutes reloads nothing.
    defaultOptions: { queries: { retry: false, staleTime: 120_000 }, mutations: { retry: false } },
  });
  const onMissedMessages = jest.fn();
  const wrapper = ({ children }: { children: ReactNode }) =>
    createElement(QueryClientProvider, { client: queryClient }, children);
  const hook = renderHook(
    () => {
      useChatRealtime(CONVERSATION, ME, { onMissedMessages });
      // Read here: React Query only re-renders for the fields read while rendering.
      const { data, isSuccess, hasNextPage, fetchNextPage } = useMessages(CONVERSATION);
      return { list: { data, isSuccess, hasNextPage, fetchNextPage }, send: useSendMessage() };
    },
    { wrapper }
  );
  await waitFor(() => expect(hook.result.current.list.isSuccess).toBe(true));
  await join();

  const data = () => hook.result.current.list.data as InfiniteData<MessageWithSender[]> | undefined;
  const shown = () => (data()?.pages.flat() ?? []).filter(m => !m.deleted_at);
  const expectSameAsServer = () =>
    waitFor(() => {
      const expected = server
        .filter(m => !m.deleted_at)
        .sort(newestFirst)
        .slice(0, shown().length);
      expect(shown().map(m => m.id)).toEqual(expected.map(m => m.id));
    });
  return { ...hook, onMissedMessages, data, shown, expectSameAsServer };
}

const reads = () => (getMessages as jest.Mock).mock.calls.length;

beforeEach(() => {
  jest.clearAllMocks();
  server = [1, 2, 3].map(n => message(n));
  live = null;
  isListening = true;
  isOnline = true;
  focusManager.setFocused(true);
  (getMessages as jest.Mock).mockImplementation(readServer);
  (subscribeToMessages as jest.Mock).mockImplementation(
    (_id: string, callbacks: MessageEventCallback) => {
      live = callbacks;
      return () => {
        live = null;
      };
    }
  );
});

afterEach(() => {
  jest.useRealTimers();
  focusManager.setFocused(undefined);
});

describe('returning to an open chat', () => {
  it('shows the message written while the app was in the background, before newer ones', async () => {
    const chat = await openChat();

    isListening = false;
    write(message(4));
    isListening = true;
    await returnToApp();
    write(message(5));

    await waitFor(() =>
      expect(chat.shown().map(m => m.content)).toEqual([5, 4, 3, 2, 1].map(n => `message ${n}`))
    );
  });

  it('does the same after the network was lost while the app stayed open', async () => {
    const chat = await openChat();

    isListening = false;
    write(message(4));
    write(message(5));
    isListening = true;
    await join();

    await chat.expectSameAsServer();
    expect(chat.shown()).toHaveLength(5);
  });

  it('retries when the network is not back yet on return', async () => {
    const chat = await openChat();
    jest.useFakeTimers({ doNotFake: ['queueMicrotask'] });

    isListening = false;
    write(message(4));
    isOnline = false;
    await returnToApp();
    expect(chat.shown()).toHaveLength(3);

    isOnline = true;
    await act(async () => {
      await jest.advanceTimersByTimeAsync(1100);
    });
    expect(chat.shown().map(m => m.id)).toEqual(['m0004', 'm0003', 'm0002', 'm0001']);
  });

  it('marks the chat as read only when someone else wrote', async () => {
    const chat = await openChat();
    await returnToApp();
    expect(chat.onMissedMessages).not.toHaveBeenCalled();

    isListening = false;
    write(message(4, { sender_id: ME }));
    await returnToApp();
    await chat.expectSameAsServer();
    expect(chat.onMissedMessages).not.toHaveBeenCalled();

    write(message(5));
    await returnToApp();
    await waitFor(() => expect(chat.onMissedMessages).toHaveBeenCalledTimes(1));
  });

  it('shows edits and removes messages deleted in the meantime', async () => {
    const chat = await openChat();

    server[1] = { ...server[1], content: 'edited', is_edited: true };
    server[2] = { ...server[2], content: '', deleted_at: new Date().toISOString() };
    await returnToApp();

    await waitFor(() => expect(chat.shown().map(m => m.content)).toEqual(['edited', 'message 1']));
  });

  it('starts over when more was missed than one read returns', async () => {
    const chat = await openChat();

    isListening = false;
    for (let n = 4; n <= 80; n += 1) write(message(n));
    await returnToApp();

    await waitFor(() => expect(chat.shown()[0]?.id).toBe('m0080'));
    await chat.expectSameAsServer();
    expect(chat.shown()).toHaveLength(50);

    await act(async () => {
      await chat.result.current.list.fetchNextPage();
    });
    await waitFor(() => expect(chat.shown()).toHaveLength(80));
    await chat.expectSameAsServer();
  });

  it('reads the server once, however many pages are open', async () => {
    server = Array.from({ length: 160 }, (_, n) => message(n));
    const chat = await openChat();
    for (let page = 2; page <= 4; page += 1) {
      await act(async () => {
        await chat.result.current.list.fetchNextPage();
      });
      await waitFor(() => expect(chat.data()?.pages).toHaveLength(page));
    }
    expect(chat.shown()).toHaveLength(160);

    const before = reads();
    await returnToApp();
    await act(async () => undefined);
    expect(reads() - before).toBe(1);
    expect(chat.shown()).toHaveLength(160);
  });
});

describe('while the chat is loading', () => {
  /** Holds the first read's answer, taken from the server before anything else happens. */
  function holdFirstRead() {
    let release: () => void = () => undefined;
    (getMessages as jest.Mock).mockImplementationOnce(async (...args) => {
      const answer = await readServer(...(args as Parameters<typeof readServer>));
      await new Promise<void>(resolve => {
        release = resolve;
      });
      return answer;
    });
    return () => act(async () => release());
  }

  it('keeps a live message the load was too early to read', async () => {
    const release = holdFirstRead();
    const opening = openChat();
    await act(async () => undefined);
    write(message(4));
    await release();

    const chat = await opening;
    await waitFor(() => expect(chat.shown()[0]?.id).toBe('m0004'));
    await chat.expectSameAsServer();
  });

  it('finds what was written between the load and the live connection', async () => {
    isListening = false;
    (subscribeToMessages as jest.Mock).mockImplementationOnce((_id, callbacks) => {
      live = callbacks;
      server.push(message(4));
      return () => undefined;
    });
    (getMessages as jest.Mock).mockResolvedValueOnce([3, 2, 1].map(n => message(n)));

    const chat = await openChat();
    await waitFor(() => expect(chat.shown()[0]?.id).toBe('m0004'));
  });
});

describe('older messages', () => {
  it('neither skips nor repeats any when new ones arrive between two pages', async () => {
    server = Array.from({ length: 120 }, (_, n) => message(n));
    const chat = await openChat();

    for (let n = 120; n < 127; n += 1) write(message(n));
    server = server.filter(m => m.id !== 'm0100');
    for (let page = 0; page < 2; page += 1) {
      await act(async () => {
        await chat.result.current.list.fetchNextPage();
      });
    }

    await waitFor(() => expect(chat.result.current.list.hasNextPage).toBe(false));
    const ids = chat.shown().map(m => m.id);
    expect(new Set(ids).size).toBe(ids.length);
    expect(server.every(m => ids.includes(m.id))).toBe(true);
  });
});

describe('a message sent from this phone', () => {
  it('shows once when the catch-up finds it before the send answers', async () => {
    const chat = await openChat();
    let answer: (m: MessageWithSender) => void = () => undefined;
    (sendMessage as jest.Mock).mockImplementation(
      () =>
        new Promise(resolve => {
          answer = resolve;
        })
    );

    act(() => {
      chat.result.current.send.mutate({
        conversation_id: CONVERSATION,
        sender_id: ME,
        content: 'hello',
      });
    });
    await waitFor(() => expect(sendMessage).toHaveBeenCalled());
    const { id } = (sendMessage as jest.Mock).mock.calls[0][0];
    const stored = message(4, { id, sender_id: ME, content: 'hello' });
    server.push(stored);
    await returnToApp();
    await act(async () => answer(stored));

    await waitFor(() =>
      expect(chat.shown().map(m => m.content)).toEqual([
        'hello',
        'message 3',
        'message 2',
        'message 1',
      ])
    );
  });
});
