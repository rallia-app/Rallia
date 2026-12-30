import type { AccountDeletionPlan } from '@rallia/shared-utils';

import { AuthSessionUnavailableError, requireSession } from '../auth';
import { supabase } from '../supabase';

export type AccountDeletionOutcome =
  | { result: 'deleted' | 'pending' }
  /** Nothing was deleted: the plan is no longer the one the person confirmed. */
  | { result: 'changed'; plan: AccountDeletionPlan };

/** What deleting their account would do to the signed-in person's events and money. */
export async function getAccountDeletionPlan(): Promise<AccountDeletionPlan> {
  await requireSession('account_deletion_plan');
  const { data, error } = await supabase.rpc('account_deletion_plan');
  if (error) throw new Error(error.message);
  return data as unknown as AccountDeletionPlan;
}

/** Deletes the signed-in person's account. `token` comes from the plan they were shown. */
export async function deleteAccount(token: string): Promise<AccountDeletionOutcome> {
  // A dead session would go out as the anon key and come back 401.
  await requireSession('delete-account');
  const { data, error } = await supabase.functions.invoke('delete-account', { body: { token } });
  if (!error && data?.success) {
    return { result: data.mode === 'pending' ? 'pending' : 'deleted' };
  }

  // invoke surfaces a non-2xx as FunctionsHttpError carrying the Response on `context`.
  const response = (error as { context?: Partial<Response> } | null)?.context;
  if (response?.status === 401) throw new AuthSessionUnavailableError('delete-account');
  const body =
    typeof response?.json === 'function' ? await response.json().catch(() => null) : null;
  if (body?.code === 'plan_changed') return { result: 'changed', plan: body.plan };
  throw new Error(body?.error || error?.message || data?.error || 'Deletion failed');
}
