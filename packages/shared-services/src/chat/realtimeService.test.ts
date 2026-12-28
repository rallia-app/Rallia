/**
 * Two screens can listen to the same conversation (a community chat and the
 * community page above it). realtime-js returns the same channel for the same
 * topic, and removing it cuts off everyone: closing one must not silence the other.
 */

type Handler = (message: { payload: unknown }) => void;

const mockChannels = new Map<string, FakeChannel>();

class FakeChannel {
  handlers: [string, Handler][] = [];
  isOpen = false;
  onStatus?: (status: string) => void;

  constructor(readonly topic: string) {}

  on(_type: string, filter: { event: string }, handler: Handler) {
    this.handlers.push([filter.event, handler]);
    return this;
  }

  subscribe(onStatus?: (status: string) => void) {
    if (this.isOpen) return this;
    this.isOpen = true;
    this.onStatus = onStatus;
    onStatus?.('SUBSCRIBED');
    return this;
  }

  push(event: string, payload: unknown) {
    if (this.isOpen) this.handlers.forEach(([e, handler]) => e === event && handler({ payload }));
  }
}

jest.mock('../supabase', () => ({
  supabase: {
    channel: (topic: string) => {
      const channel = mockChannels.get(topic) ?? new FakeChannel(topic);
      mockChannels.set(topic, channel);
      return channel;
    },
    removeChannel: jest.fn(async (channel: FakeChannel) => {
      channel.isOpen = false;
      mockChannels.delete(channel.topic);
      return 'ok';
    }),
    realtime: { setAuth: jest.fn(() => Promise.resolve()) },
  },
}));

import { subscribeToMessages, unsubscribeFromChannel } from './realtimeService';
import { supabase } from '../supabase';

const flush = () => new Promise(resolve => setImmediate(resolve));
const TOPIC = 'chat:conversation';
const insert = (id: string) =>
  mockChannels.get(TOPIC)?.push('INSERT', { record: { id, status: 'sent' } });

// Before, a subscription was the channel itself; now it is a function.
const stop = (subscription: unknown) =>
  typeof subscription === 'function'
    ? subscription()
    : unsubscribeFromChannel(subscription as Parameters<typeof unsubscribeFromChannel>[0]);

describe('subscribeToMessages', () => {
  beforeEach(() => {
    mockChannels.clear();
    jest.clearAllMocks();
  });

  it('keeps the chat live when another screen on the same conversation closes', async () => {
    const chat = jest.fn();
    const communityPage = jest.fn();
    const chatSubscription = subscribeToMessages('conversation', { onInsert: chat });
    await flush();
    const pageSubscription = subscribeToMessages('conversation', { onInsert: communityPage });
    await flush();

    insert('first');
    expect(chat).toHaveBeenCalledTimes(1);
    expect(communityPage).toHaveBeenCalledTimes(1);

    stop(pageSubscription);
    await flush();
    insert('second');
    expect(chat).toHaveBeenCalledTimes(2);
    expect(communityPage).toHaveBeenCalledTimes(1);

    stop(chatSubscription);
    await flush();
    expect(supabase.removeChannel).toHaveBeenCalledTimes(1);
  });

  it('tells every listener when the channel is live, late ones and reconnections included', async () => {
    const first = jest.fn();
    const late = jest.fn();
    const subscriptions = [subscribeToMessages('conversation', { onSubscribed: first })];
    await flush();
    subscriptions.push(subscribeToMessages('conversation', { onSubscribed: late }));
    expect([first.mock.calls.length, late.mock.calls.length]).toEqual([1, 1]);

    mockChannels.get(TOPIC)?.onStatus?.('SUBSCRIBED');
    expect([first.mock.calls.length, late.mock.calls.length]).toEqual([2, 2]);
    subscriptions.forEach(stop);
  });

  it('opens a new channel after the last listener left', async () => {
    stop(subscribeToMessages('conversation', {}));
    await flush();
    const again = jest.fn();
    const subscription = subscribeToMessages('conversation', { onInsert: again });
    await flush();
    insert('third');
    expect(again).toHaveBeenCalledTimes(1);
    stop(subscription);
  });
});
