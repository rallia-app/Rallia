/**
 * Live updates only reach a phone that is listening: what is written while the
 * app is in the background or offline never arrives. The catch-up reads the
 * newest messages once and merges them, instead of reloading every page.
 */

import type { QueryClient, QueryKey } from '@tanstack/react-query';
import { getMessages, type MessageWithSender } from '@rallia/shared-services';

import { mergeLatestMessages, restartFromLatest, type MessagesPages } from './chatMessagesCache';

export const MESSAGES_PAGE_SIZE = 50;
/** Enough to cover the moment between the first load and the live connection. */
export const RECENT_MESSAGES_LIMIT = 10;
const RETRY_DELAYS_MS = [1000, 4000];

interface CatchUpOptions {
  queryClient: QueryClient;
  queryKey: QueryKey;
  conversationId: string;
  /** Called with the messages that had been missed, newest first. */
  onMissed: (messages: MessageWithSender[]) => void;
}

export interface CatchUp {
  run: (limit: number) => void;
  stop: () => void;
}

const wait = (ms: number) => new Promise<void>(resolve => setTimeout(resolve, ms));

export function createCatchUp(options: CatchUpOptions): CatchUp {
  const { queryClient, queryKey, conversationId, onMissed } = options;
  let isRunning = false;
  let isStopped = false;
  let queuedLimit = 0;

  const readCache = () => queryClient.getQueryData<MessagesPages>(queryKey);

  const catchUp = async (limit: number): Promise<void> => {
    // A load in progress replaces the cache when it lands: merge after it.
    const query = queryClient.getQueryCache().find({ queryKey, exact: true });
    if (query?.state.fetchStatus === 'fetching') await query.promise?.catch(() => undefined);

    const before = readCache();
    if (!before || isStopped) return;

    const latest = await getMessages(conversationId, { limit });
    const current = readCache();
    if (!current || isStopped) return;

    const merged = mergeLatestMessages(current, before, latest, limit);
    if (!merged && limit < MESSAGES_PAGE_SIZE) return catchUp(MESSAGES_PAGE_SIZE);

    const next = merged ?? restartFromLatest(current, before, latest);
    if (next === current) return;

    const cachedIds = new Set(current.pages.flat().map(message => message.id));
    queryClient.setQueryData(queryKey, next);
    const missed = latest.filter(message => !cachedIds.has(message.id));
    if (missed.length > 0) onMissed(missed);
  };

  // The first requests after waking up often fail while the network comes back.
  const catchUpWithRetry = async (limit: number, attempt = 0): Promise<void> => {
    try {
      await catchUp(limit);
    } catch {
      const delay = RETRY_DELAYS_MS[attempt];
      if (delay === undefined || isStopped) return;
      await wait(delay);
      if (!isStopped) await catchUpWithRetry(limit, attempt + 1);
    }
  };

  const run = async (limit: number): Promise<void> => {
    if (isRunning) {
      queuedLimit = Math.max(queuedLimit, limit);
      return;
    }
    isRunning = true;
    await catchUpWithRetry(limit);
    isRunning = false;

    const nextLimit = queuedLimit;
    queuedLimit = 0;
    if (nextLimit > 0 && !isStopped) await run(nextLimit);
  };

  return {
    run: limit => void run(limit),
    stop: () => {
      isStopped = true;
    },
  };
}
