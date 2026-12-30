import type { BackblazeKey } from './backblaze.ts';

export interface VideoDeps {
  /** Null until the key is set for this project. */
  key: BackblazeKey | null;
  /** The videos the app recorded for this account. */
  listRecorded: (userId: string) => Promise<string[]>;
  erase: (userId: string, key: BackblazeKey) => Promise<number>;
  forget: (fileIds: string[]) => Promise<void>;
}

/** Backblaze first, our record of the video last: a failure in between is tried again. */
export async function removeVideos(userId: string, deps: VideoDeps): Promise<void> {
  const recorded = await deps.listRecorded(userId);
  if (!deps.key) {
    if (recorded.length === 0) return;
    throw new Error(
      `${recorded.length} video(s) kept: BACKBLAZE_ERASE_KEY_ID and BACKBLAZE_ERASE_APP_KEY are not set`
    );
  }
  await deps.erase(userId, deps.key);
  if (recorded.length > 0) await deps.forget(recorded);
}
