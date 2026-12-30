import { assertEquals, assertRejects } from 'jsr:@std/assert@1';

import { eraseVideos } from '../clean-deleted-accounts/backblaze.ts';
import { cleanAccounts, type StoredFile } from '../clean-deleted-accounts/cleanup.ts';
import { removeVideos } from '../clean-deleted-accounts/videos.ts';

const PAGE = 500;

/** Storage of a few accounts, listed by pages like the real one. */
function storage(
  files: Record<string, StoredFile[]>,
  broken: string[] = [],
  removeVideos: (id: string) => Promise<void> = () => Promise.resolve()
) {
  const recorded: Record<string, string | null> = {};
  let removals = 0;
  return {
    files,
    recorded,
    removals: () => removals,
    deps: {
      listFiles: (id: string) => Promise.resolve((files[id] ?? []).slice(0, PAGE)),
      removeFiles: (bucket: string, names: string[]) => {
        if (broken.includes(bucket)) return Promise.reject(new Error(`${bucket}: down`));
        if (bucket === 'silent') return Promise.resolve();
        removals++;
        for (const id of Object.keys(files)) {
          files[id] = files[id].filter(f => f.bucket_id !== bucket || !names.includes(f.name));
        }
        return Promise.resolve();
      },
      removeVideos,
      record: (id: string, error: string | null) => {
        recorded[id] = error;
        return Promise.resolve(error === null && (files[id] ?? []).length === 0);
      },
    },
  };
}
const many = (id: string, bucket: string, n: number): StoredFile[] =>
  Array.from({ length: n }, (_, i) => ({ bucket_id: bucket, name: `${id}/${i}.jpg` }));

Deno.test('erases every file, past 100 and past one page, in every bucket', async () => {
  const s = storage({
    a: [...many('a', 'group-images', 3), ...many('a', 'profile-pictures', 1200)],
  });
  assertEquals(await cleanAccounts(['a'], s.deps), { done: 1, pending: 0 });
  assertEquals(s.files.a, []);
  assertEquals(s.recorded, { a: null });
});

Deno.test('an account without files is done at once', async () => {
  const s = storage({});
  assertEquals(await cleanAccounts(['a'], s.deps), { done: 1, pending: 0 });
  assertEquals(s.removals(), 0);
});

Deno.test('a failure keeps the account for the next run and does not stop the others', async () => {
  const s = storage({ a: many('a', 'report-evidence', 2), b: many('b', 'profile-pictures', 2) }, [
    'report-evidence',
  ]);
  assertEquals(await cleanAccounts(['a', 'b'], s.deps), { done: 1, pending: 1 });
  assertEquals(s.recorded, { a: 'report-evidence: down', b: null });
  assertEquals(s.files.b, []);
});

Deno.test('storage that says yes but erases nothing does not loop forever', async () => {
  const s = storage({ a: many('a', 'silent', 2) });
  assertEquals(await cleanAccounts(['a'], s.deps), { done: 0, pending: 1 });
  assertEquals(s.recorded.a, 'files are not being erased in silent');
});

Deno.test('Backblaze down: the other files go anyway, the account stays pending', async () => {
  const s = storage({ a: many('a', 'profile-pictures', 2) }, [], () =>
    Promise.reject(new Error('Backblaze list: 503'))
  );
  assertEquals(await cleanAccounts(['a'], s.deps), { done: 0, pending: 1 });
  assertEquals(s.files.a, []);
  assertEquals(s.recorded.a, 'Backblaze list: 503');
});

const ME = '11111111-1111-4111-8111-111111111111';
const OTHER = '22222222-2222-4222-8222-222222222222';
const KEY = { keyId: 'id', appKey: 'app' };
type Version = { fileId: string; fileName: string };

/** Backblaze with one bucket, two versions per page. */
function backblaze(
  versions: Version[],
  options: { buckets?: number; refuse?: string; gone?: string; authorize?: number } = {}
) {
  const calls: string[] = [];
  const reply = (body: unknown, status = 200) =>
    Promise.resolve(new Response(JSON.stringify(body), { status }));
  const send = ((url: string, init: RequestInit) => {
    const name = url.split('/').pop()!;
    calls.push(name);
    if (name === 'b2_authorize_account') {
      if (options.authorize) return reply({ code: 'unauthorized' }, options.authorize);
      const buckets = Array.from({ length: options.buckets ?? 1 }, (_, i) => ({
        id: `bucket${i}`,
      }));
      return reply({
        authorizationToken: 'token',
        apiInfo: { storageApi: { apiUrl: 'https://api.test', allowed: { buckets } } },
      });
    }
    const body = JSON.parse(init.body as string);
    if (name === 'b2_list_file_versions') {
      assertEquals(body.bucketId, 'bucket0');
      const mine = versions.filter(v => v.fileName.startsWith(body.prefix));
      const start = body.startFileId ? mine.findIndex(v => v.fileId >= body.startFileId) : 0;
      const rest = start < 0 ? [] : mine.slice(start);
      return reply({
        files: rest.slice(0, 2),
        nextFileName: rest[2]?.fileName ?? null,
        nextFileId: rest[2]?.fileId ?? null,
      });
    }
    if (body.fileId === options.refuse) return reply({ code: 'access_denied' }, 401);
    if (body.fileId === options.gone) return reply({ code: 'file_not_present' }, 400);
    versions.splice(
      versions.findIndex(v => v.fileId === body.fileId),
      1
    );
    return reply({});
  }) as unknown as typeof fetch;
  return { versions, calls, send };
}
const video = (user: string, n: number, file = n): Version => ({
  fileId: `v${n}`,
  fileName: `rating-proofs/${user}/${file}.mp4`,
});

Deno.test("every version of every video goes, page after page, and nobody else's", async () => {
  const b = backblaze([
    video(ME, 1),
    video(ME, 2, 1),
    video(ME, 3),
    video(ME, 4),
    video(ME, 5),
    video(OTHER, 6),
  ]);
  assertEquals(await eraseVideos(ME, KEY, b.send), 5);
  assertEquals(b.versions, [video(OTHER, 6)]);
});

Deno.test('a video already gone counts as erased', async () => {
  const b = backblaze([video(ME, 1), video(ME, 2)], { gone: 'v1' });
  assertEquals(await eraseVideos(ME, KEY, b.send), 2);
});

Deno.test('a refused deletion stops, and the next run finishes', async () => {
  const b = backblaze([video(ME, 1), video(ME, 2), video(ME, 3)], { refuse: 'v2' });
  await assertRejects(() => eraseVideos(ME, KEY, b.send), Error, 'Backblaze delete: 401');
  assertEquals(b.versions, [video(ME, 2), video(ME, 3)]);
  assertEquals(await eraseVideos(ME, KEY, backblaze(b.versions).send), 2);
  assertEquals(b.versions, []);
});

Deno.test('a key open to several buckets, or refused, erases nothing', async () => {
  for (const [options, message] of [
    [{ buckets: 2 }, 'limited to the video bucket'],
    [{ buckets: 0 }, 'limited to the video bucket'],
    [{ authorize: 401 }, 'Backblaze sign-in: 401'],
  ] as const) {
    const b = backblaze([video(ME, 1)], options);
    await assertRejects(() => eraseVideos(ME, KEY, b.send), Error, message);
    assertEquals(b.calls, ['b2_authorize_account']);
  }
});

Deno.test('never lists the whole bucket', async () => {
  const b = backblaze([video(ME, 1)]);
  await assertRejects(() => eraseVideos('', KEY, b.send), Error, 'not a user id');
  assertEquals(b.calls, []);
});

function videoDeps(recorded: string[], key: typeof KEY | null, erase?: () => Promise<number>) {
  const forgotten: string[] = [];
  let erased = 0;
  return {
    forgotten,
    erased: () => erased,
    deps: {
      key,
      listRecorded: () => Promise.resolve(recorded),
      erase:
        erase ??
        (() => {
          erased++;
          return Promise.resolve(1);
        }),
      forget: (ids: string[]) => {
        forgotten.push(...ids);
        return Promise.resolve();
      },
    },
  };
}

Deno.test('without the key: an account with a video waits, one without is done', async () => {
  const waits = videoDeps(['f1'], null);
  await assertRejects(() => removeVideos(ME, waits.deps), Error, 'BACKBLAZE_ERASE_KEY_ID');
  assertEquals(waits.forgotten, []);
  await removeVideos(ME, videoDeps([], null).deps);
});

Deno.test('the record of a video goes only after the video', async () => {
  const ok = videoDeps(['f1', 'f2'], KEY);
  await removeVideos(ME, ok.deps);
  assertEquals(ok.forgotten, ['f1', 'f2']);

  const failed = videoDeps(['f1'], KEY, () => Promise.reject(new Error('Backblaze delete: 503')));
  await assertRejects(() => removeVideos(ME, failed.deps), Error, '503');
  assertEquals(failed.forgotten, []);
});

Deno.test('a video the app never recorded is looked for too', async () => {
  const s = videoDeps([], KEY);
  await removeVideos(ME, s.deps);
  assertEquals(s.erased(), 1);
});
