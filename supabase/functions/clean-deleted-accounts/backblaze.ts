export interface BackblazeKey {
  keyId: string;
  appKey: string;
}

interface FileVersion {
  fileId: string;
  fileName: string;
}

interface Session {
  apiUrl: string;
  token: string;
  bucketId: string;
}

const AUTHORIZE_URL = 'https://api.backblazeb2.com/b2api/v4/b2_authorize_account';
const PAGE = 1000;
const MAX_PAGES = 20;

/** Where the app puts the proof videos of a player. */
export const videoFolder = (userId: string) => `rating-proofs/${userId}/`;

async function failure(step: string, response: Response): Promise<Error & { code?: string }> {
  const body = (await response.json().catch(() => ({}))) as { code?: string };
  return Object.assign(
    new Error(`Backblaze ${step}: ${response.status} ${body.code ?? ''}`.trim()),
    { code: body.code }
  );
}

async function authorize(key: BackblazeKey, send: typeof fetch): Promise<Session> {
  const response = await send(AUTHORIZE_URL, {
    headers: { Authorization: `Basic ${btoa(`${key.keyId}:${key.appKey}`)}` },
  });
  if (!response.ok) throw await failure('sign-in', response);
  const { authorizationToken, apiInfo } = await response.json();
  const { apiUrl, allowed } = apiInfo.storageApi;
  // The bucket comes from the key itself, so the key can never reach another one.
  if (allowed?.buckets?.length !== 1) {
    throw new Error('Backblaze key must be limited to the video bucket');
  }
  return { apiUrl, token: authorizationToken, bucketId: allowed.buckets[0].id };
}

/**
 * Erases every version of every proof video of a player, including the ones the
 * app never recorded. A version that is already gone counts as erased.
 */
export async function eraseVideos(
  userId: string,
  key: BackblazeKey,
  send: typeof fetch = fetch
): Promise<number> {
  if (!/^[0-9a-f-]{36}$/i.test(userId)) throw new Error('not a user id');
  const session = await authorize(key, send);
  const call = (name: string, body: unknown) =>
    send(`${session.apiUrl}/b2api/v4/${name}`, {
      method: 'POST',
      headers: { Authorization: session.token, 'Content-Type': 'application/json' },
      body: JSON.stringify(body),
    });

  const prefix = videoFolder(userId);
  let erased = 0;
  let from: { startFileName?: string; startFileId?: string } = {};
  for (let page = 0; page < MAX_PAGES; page++) {
    const response = await call('b2_list_file_versions', {
      bucketId: session.bucketId,
      prefix,
      maxFileCount: PAGE,
      ...from,
    });
    if (!response.ok) throw await failure('list', response);
    const { files, nextFileName, nextFileId } = (await response.json()) as {
      files: FileVersion[];
      nextFileName: string | null;
      nextFileId: string | null;
    };

    for (const file of files) {
      if (!file.fileName.startsWith(prefix)) continue;
      const removal = await call('b2_delete_file_version', {
        fileName: file.fileName,
        fileId: file.fileId,
      });
      if (!removal.ok) {
        const error = await failure('delete', removal);
        if (error.code !== 'file_not_present') throw error;
      }
      erased++;
    }
    if (!nextFileName) return erased;
    from = { startFileName: nextFileName, startFileId: nextFileId ?? undefined };
  }
  throw new Error('Backblaze list: more videos left for the next run');
}
