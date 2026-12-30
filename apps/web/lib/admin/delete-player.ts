import type { createServiceRoleClient } from '@/lib/supabase/server';

import { recordAdminAction, recordOutcome } from './audit';

type AdminDb = ReturnType<typeof createServiceRoleClient>;

export type DeletionResult = 'deleted' | 'anonymized' | 'blocked';

const USER_STORAGE_BUCKETS = [
  'profile-pictures',
  'rating-proof-images',
  'rating-proof-documents',
  'rating-proof-videos',
  'feedback-screenshots',
  'report-evidence',
];

/**
 * Delete a player the way the delete-account function does it for the player:
 * refused during an active tournament or league, anonymized when past events
 * keep their results, deleted otherwise.
 */
export async function deletePlayer(
  adminDb: AdminDb,
  adminId: string,
  playerId: string
): Promise<DeletionResult> {
  const { data: blockers, error: blockersError } = await adminDb.rpc('account_deletion_blockers', {
    p_user_id: playerId,
  });
  const mode = (blockers as { mode?: string } | null)?.mode;
  if (blockersError || !mode) {
    throw new Error(`account check failed: ${blockersError?.message ?? 'no answer'}`);
  }
  if (mode === 'blocked') return 'blocked';

  const logId = await recordAdminAction(adminDb, {
    p_admin_id: adminId,
    p_action_type: 'delete',
    p_entity_type: 'player',
    p_entity_id: playerId,
    p_metadata: { source: 'website', mode },
    p_severity: 'warning',
  });

  for (const bucket of USER_STORAGE_BUCKETS) {
    try {
      const { data: files } = await adminDb.storage.from(bucket).list(playerId);
      if (files && files.length > 0) {
        await adminDb.storage.from(bucket).remove(files.map(f => `${playerId}/${f.name}`));
      }
    } catch (storageError) {
      console.error('Failed to clean up %s for %s:', bucket, playerId, storageError);
    }
  }

  const { error } =
    mode === 'anonymize'
      ? await adminDb.rpc('anonymize_account', { p_user_id: playerId })
      : await adminDb.auth.admin.deleteUser(playerId);
  if (error) {
    await recordOutcome(adminDb, logId, { result: 'failed' });
    throw new Error(error.message);
  }

  const result = mode === 'anonymize' ? 'anonymized' : 'deleted';
  await recordOutcome(adminDb, logId, { result });
  return result;
}
