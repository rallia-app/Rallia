export const CLUB_BOOKING_CLOSED = 'club_booking_closed';

// Same text as clubBooking.courtClosed in the locale files (checked by a test).
export const COURT_BOOKING_CLOSED_MESSAGE: Record<'en-US' | 'fr-CA', string> = {
  'en-US': 'Court booking in Rallia is closed for now. You can still book directly with the club.',
  'fr-CA':
    'La réservation de terrains dans Rallia est fermée pour le moment. Tu peux toujours réserver directement auprès du club.',
};

/** Reads the switch. Anything but a clear "on" counts as closed. */
// deno-lint-ignore no-explicit-any
export async function isClubBookingOpen(supabase: any): Promise<boolean> {
  const { data, error } = await supabase
    .from('feature_switch')
    .select('enabled')
    .eq('key', 'club_booking')
    .maybeSingle();
  if (error) console.error('Could not read the club booking switch:', error.message);
  return !error && data?.enabled === true;
}

export function courtBookingClosedMessage(locale: string | null | undefined): string {
  return COURT_BOOKING_CLOSED_MESSAGE[locale?.startsWith('fr') ? 'fr-CA' : 'en-US'];
}
