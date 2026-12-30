import { accountDeletionLines, type AccountDeletionPlan } from '@rallia/shared-utils';

import type { createServiceRoleClient } from '@/lib/supabase/server';

import { recordAdminAction, recordOutcome } from './audit';

type AdminDb = ReturnType<typeof createServiceRoleClient>;

export type DeletionOutcome =
  | { result: 'anonymized' | 'pending' }
  /** Nothing done: the admin has not seen what it does to events and money. */
  | { result: 'confirm'; plan: AccountDeletionPlan };

export async function getDeletionPlan(
  adminDb: AdminDb,
  playerId: string
): Promise<AccountDeletionPlan> {
  const { data, error } = await adminDb.rpc('account_deletion_plan', { p_user_id: playerId });
  if (error || !data) throw new Error(`account check failed: ${error?.message ?? 'no answer'}`);
  return data as unknown as AccountDeletionPlan;
}

/**
 * Delete a player the way the delete-account function does it for the player.
 * `token` comes from the plan the admin was shown; without it, only an account
 * whose deletion needs no warning goes through.
 */
export async function deletePlayer(
  adminDb: AdminDb,
  adminId: string,
  playerId: string,
  token?: string
): Promise<DeletionOutcome> {
  const plan = await getDeletionPlan(adminDb, playerId);
  if (token ? token !== plan.token : accountDeletionLines(plan).length > 0) {
    return { result: 'confirm', plan };
  }

  const logId = await recordAdminAction(adminDb, {
    p_admin_id: adminId,
    p_action_type: 'delete',
    p_entity_type: 'player',
    p_entity_id: playerId,
    p_metadata: { source: 'website', events: plan.events.length },
    p_severity: 'warning',
  });

  const { data, error } = await adminDb.rpc('request_account_deletion', {
    p_user_id: playerId,
    p_token: plan.token,
  });
  if (error) {
    await recordOutcome(adminDb, logId, { result: 'failed' });
    throw new Error(error.message);
  }

  const answer = data as unknown as {
    result: 'deleted' | 'pending' | 'confirm';
    plan: AccountDeletionPlan;
  };
  if (answer.result === 'confirm') {
    await recordOutcome(adminDb, logId, { result: 'not_confirmed' });
    return { result: 'confirm', plan: answer.plan };
  }
  const result = answer.result === 'pending' ? 'pending' : 'anonymized';
  await recordOutcome(adminDb, logId, { result });
  return { result };
}
