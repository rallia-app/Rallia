import { NextResponse } from 'next/server';
import { getTranslations } from 'next-intl/server';

import { createServiceRoleClient } from '@/lib/supabase/server';

/** Reads the switch. Anything but a clear "on" counts as closed. */
export async function isClubBookingOpen(): Promise<boolean> {
  const { data, error } = await createServiceRoleClient()
    .from('feature_switch')
    .select('enabled')
    .eq('key', 'club_booking')
    .maybeSingle();
  if (error) console.error('Could not read the club booking switch:', error.message);
  return !error && data?.enabled === true;
}

export async function clubBookingClosedResponse(
  userId: string,
  reason: 'courtClosed' | 'programClosed'
): Promise<NextResponse> {
  const { data: profile } = await createServiceRoleClient()
    .from('profile')
    .select('preferred_locale')
    .eq('id', userId)
    .maybeSingle();
  const locale = profile?.preferred_locale?.startsWith('fr') ? 'fr-CA' : 'en-US';
  const t = await getTranslations({ locale, namespace: 'clubBooking' });
  return NextResponse.json({ error: t(reason), code: 'club_booking_closed' }, { status: 403 });
}
