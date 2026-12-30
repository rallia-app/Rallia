export interface StoredFile {
  bucket_id: string;
  name: string;
}

export interface CleanupDeps {
  listFiles: (userId: string) => Promise<StoredFile[]>;
  removeFiles: (bucket: string, names: string[]) => Promise<void>;
  /** The proof videos, which live at Backblaze. */
  removeVideos: (userId: string) => Promise<void>;
  /** Saves the outcome. True when nothing is left to erase. */
  record: (userId: string, error: string | null) => Promise<boolean>;
}

const MAX_BATCHES = 40;

async function eraseFiles(userId: string, deps: CleanupDeps): Promise<void> {
  let previousFirst: string | undefined;
  for (let batch = 0; batch < MAX_BATCHES; batch++) {
    const files = await deps.listFiles(userId);
    if (files.length === 0) return;

    const first = `${files[0].bucket_id}/${files[0].name}`;
    if (first === previousFirst)
      throw new Error(`files are not being erased in ${files[0].bucket_id}`);
    previousFirst = first;

    const byBucket = new Map<string, string[]>();
    for (const file of files) {
      byBucket.set(file.bucket_id, [...(byBucket.get(file.bucket_id) ?? []), file.name]);
    }
    for (const [bucket, names] of byBucket) await deps.removeFiles(bucket, names);
  }
}

/** Erases every file of these deleted accounts. One that fails is kept for the next run. */
export async function cleanAccounts(
  userIds: string[],
  deps: CleanupDeps
): Promise<{ done: number; pending: number }> {
  let done = 0;
  for (const userId of userIds) {
    // Apart: one storage that is down must not keep the files of the other.
    const failures: string[] = [];
    for (const erase of [() => eraseFiles(userId, deps), () => deps.removeVideos(userId)]) {
      try {
        await erase();
      } catch (error) {
        failures.push((error as Error).message);
      }
    }
    const failure = failures.length > 0 ? failures.join('; ') : null;
    if (failure) console.error('Files of a deleted account not erased:', userId, failure);
    if (await deps.record(userId, failure)) done++;
  }
  return { done, pending: userIds.length - done };
}
