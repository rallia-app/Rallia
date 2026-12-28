/**
 * Pure operations on the cached messages of a conversation (newest first,
 * split in pages), shared by the live updates, the catch-up and the send flow.
 */

import type { MessageWithSender } from '@rallia/shared-services';

export type MessageCursor = Pick<MessageWithSender, 'created_at' | 'id'>;
export type MessagesPages = {
  pages: MessageWithSender[][];
  pageParams: (MessageCursor | null)[];
};

const OPTIMISTIC_PREFIX = 'optimistic-';

/** Id of the placeholder shown while the message `id` is being sent. */
export const optimisticId = (id: string) => `${OPTIMISTIC_PREFIX}${id}`;
const isOptimistic = (message: MessageWithSender) => message.id.startsWith(OPTIMISTIC_PREFIX);

// Postgres keeps microseconds, Date only milliseconds.
function toMicroseconds(timestamp: string): number {
  const fraction = /\.(\d+)/.exec(timestamp)?.[1] ?? '';
  return Date.parse(timestamp) * 1000 + Number(fraction.slice(3, 6).padEnd(3, '0'));
}

function isOlder(a: MessageCursor, b: MessageCursor): boolean {
  const diff = toMicroseconds(a.created_at) - toMicroseconds(b.created_at);
  return diff === 0 ? a.id < b.id : diff < 0;
}

/** Where the next (older) page starts. */
export function getOldestCursor(page: MessageWithSender[]): MessageCursor | undefined {
  const sent = page.filter(message => !isOptimistic(message));
  const oldest = sent[sent.length - 1];
  return oldest && { created_at: oldest.created_at, id: oldest.id };
}

/** Adds a message at its place in time, or in place of its placeholder. No-op when present. */
export function insertMessage(data: MessagesPages, message: MessageWithSender): MessagesPages {
  if (data.pages.some(page => page.some(m => m.id === message.id))) return data;

  const pages = data.pages.map(page => page.filter(m => m.id !== optimisticId(message.id)));
  const found = pages.findIndex(page => {
    const oldest = getOldestCursor(page);
    return !!oldest && isOlder(oldest, message);
  });
  const lastFilled = pages.filter(page => page.length > 0).length - 1;
  const pageIndex = found !== -1 ? found : Math.max(0, lastFilled);
  const page = pages[pageIndex] ?? [];
  const index = page.findIndex(m => !isOptimistic(m) && isOlder(m, message));
  const position = index === -1 ? page.length : index;
  pages[pageIndex] = [...page.slice(0, position), message, ...page.slice(position)];
  return { ...data, pages };
}

const COMPARED_FIELDS = ['content', 'status', 'is_edited', 'edited_at', 'deleted_at'] as const;

function isSameMessage(a: MessageWithSender, b: MessageWithSender): boolean {
  return (
    COMPARED_FIELDS.every(field => (a[field] ?? null) === (b[field] ?? null)) &&
    a.sender?.id === b.sender?.id &&
    a.reply_to?.id === b.reply_to?.id &&
    JSON.stringify(a.metadata ?? null) === JSON.stringify(b.metadata ?? null)
  );
}

/**
 * Brings the cache up to date with `latest`, the newest messages on the server
 * (at most `limit`).
 *
 * `before` is the cache when that read started: whatever changed in `current`
 * since then came in live, so it is newer than `latest` and stays. Returns
 * `current` itself when nothing changed, and null when `latest` does not reach
 * back to a known message, so messages in between may be missing.
 */
export function mergeLatestMessages(
  current: MessagesPages,
  before: MessagesPages,
  latest: MessageWithSender[],
  limit: number
): MessagesPages | null {
  const known = new Map(before.pages.flat().map(message => [message.id, message]));
  const oldest = latest[latest.length - 1];
  const isComplete = latest.length < limit;
  if (!isComplete && oldest && !known.has(oldest.id)) return null;

  const byId = new Map(latest.map(message => [message.id, message]));
  let changed = false;
  const pages = current.pages.map(page =>
    page.map(message => {
      if (isOptimistic(message) || known.get(message.id) !== message) return message;
      const fetched = byId.get(message.id);
      if (fetched) {
        if (isSameMessage(message, fetched)) return message;
        changed = true;
        return { ...message, ...fetched };
      }
      // The server no longer returns it: deleted while we were not listening.
      const isCovered = isComplete || (!!oldest && isOlder(oldest, message));
      if (!isCovered || message.deleted_at) return message;
      changed = true;
      return { ...message, content: '', deleted_at: new Date().toISOString() };
    })
  );

  return latest.reduce(insertMessage, changed ? { ...current, pages } : current);
}

/**
 * Starts over from the newest messages when too many were missed to join them
 * to the cached ones. Older messages load again when scrolling up.
 */
export function restartFromLatest(
  current: MessagesPages,
  before: MessagesPages,
  latest: MessageWithSender[]
): MessagesPages {
  const known = new Set(before.pages.flat().map(message => message.id));
  const arrivedSince = current.pages
    .flat()
    .filter(message => isOptimistic(message) || !known.has(message.id));
  return latest.reduceRight(insertMessage, { pages: [arrivedSince], pageParams: [null] });
}
