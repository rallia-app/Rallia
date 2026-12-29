import type { createServiceRoleClient } from '@/lib/supabase/server';
import type { Database, Json } from '@/types';

type AdminDb = ReturnType<typeof createServiceRoleClient>;
type LogArgs = Database['public']['Functions']['log_admin_action']['Args'];

/**
 * Write the line in the activity log before the action it describes. Throws when
 * the line cannot be written, so that the action does not happen without a trace.
 */
export async function recordAdminAction(adminDb: AdminDb, args: LogArgs): Promise<string> {
  const { data, error } = await adminDb.rpc('log_admin_action', args);
  if (error || !data) {
    throw new Error(`activity log write failed: ${error?.message ?? 'no id returned'}`);
  }
  return data;
}

/** Add how the action ended to its line. */
export async function recordOutcome(adminDb: AdminDb, logId: string, outcome: Json): Promise<void> {
  const { error } = await adminDb
    .from('admin_audit_log')
    .update({ new_data: outcome })
    .eq('id', logId);
  if (error) {
    console.error('[admin audit] outcome not recorded:', error.message);
  }
}
