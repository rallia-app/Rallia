/**
 * Edge Function: Clean Deleted Accounts
 *
 * Erases the files of the accounts that were deleted. Called right after a
 * deletion by anonymize_account, then every hour while an account is pending.
 *
 * The proof videos are at Backblaze. Secrets: BACKBLAZE_ERASE_KEY_ID and
 * BACKBLAZE_ERASE_APP_KEY, an application key limited to the video bucket that
 * can list and delete files.
 */

import { createClient } from '@supabase/supabase-js';

import { requireSecretApikey } from '../_shared/auth.ts';

import { eraseVideos } from './backblaze.ts';
import { cleanAccounts, type StoredFile } from './cleanup.ts';
import { removeVideos } from './videos.ts';

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

Deno.serve(async req => {
  const authError = requireSecretApikey(req);
  if (authError) return authError;

  const admin = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  const keyId = Deno.env.get('BACKBLAZE_ERASE_KEY_ID');
  const appKey = Deno.env.get('BACKBLAZE_ERASE_APP_KEY');

  const { data: userIds, error } = await admin.rpc('pending_account_cleanups');
  if (error) {
    console.error('Pending accounts not read:', error.message);
    return json({ success: false, error: error.message }, 500);
  }

  const result = await cleanAccounts((userIds ?? []) as string[], {
    listFiles: async userId => {
      const { data, error } = await admin.rpc('deleted_account_files', { p_user_id: userId });
      if (error) throw new Error(error.message);
      return (data ?? []) as StoredFile[];
    },
    removeFiles: async (bucket, names) => {
      const { error } = await admin.storage.from(bucket).remove(names);
      if (error) throw new Error(`${bucket}: ${error.message}`);
    },
    removeVideos: userId =>
      removeVideos(userId, {
        key: keyId && appKey ? { keyId, appKey } : null,
        listRecorded: async id => {
          const { data, error } = await admin.rpc('deleted_account_videos', { p_user_id: id });
          if (error) throw new Error(error.message);
          return ((data ?? []) as { file_id: string }[]).map(v => v.file_id);
        },
        erase: eraseVideos,
        forget: async ids => {
          const { error } = await admin.from('file').delete().in('id', ids);
          if (error) throw new Error(error.message);
        },
      }),
    record: async (userId, failure) => {
      const { data, error } = await admin.rpc('record_account_cleanup', {
        p_user_id: userId,
        p_error: failure,
      });
      if (error) console.error('Outcome not saved:', userId, error.message);
      return data === true;
    },
  });
  console.log('Deleted accounts cleaned:', JSON.stringify(result));
  return json({ success: result.pending === 0, ...result });
});
