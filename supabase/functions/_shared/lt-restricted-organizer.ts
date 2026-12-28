import { errorText, sendPaymentAlerts } from './lt-payment-alerts.ts';

import type { SupabaseClient } from '@supabase/supabase-js';

// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, any, any>;

/**
 * An organizer's Stripe account stopped taking cards while sign-ups are open: tell
 * the organizer, and e-mail the team now instead of at the next hourly run.
 */
export async function reportRestrictedOrganizer(
  admin: Admin,
  organizerId: string,
  testMode: boolean
): Promise<void> {
  const { data: reported, error } = await admin.rpc('lt_report_restricted_organizer', {
    p_organizer_id: organizerId,
  });
  if (error) throw error;
  if (!reported) return;
  try {
    await sendPaymentAlerts(admin, testMode);
  } catch (e) {
    // Recorded already: the hourly job e-mails it.
    console.error('[lt-restricted-organizer] e-mail not sent now', errorText(e));
  }
}
