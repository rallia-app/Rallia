// Same rule as packages/shared-services/src/bookings/paymentMatch.ts; a test compares them.

export interface BookedSlot {
  organization_id: string | null;
  court_id: string | null;
  player_id: string | null;
  booking_date: string;
  start_time: string;
  end_time: string;
}

const id = (value: string | null | undefined) => (value ?? '').toLowerCase();
const minute = (value: string | null | undefined) => (value ?? '').slice(0, 5);

/** True when this payment was taken for this very booking, and not for something else. */
export function isPaymentOfBooking(
  metadata: Record<string, string> | null | undefined,
  booking: BookedSlot
): boolean {
  if (!metadata || !booking.organization_id || !booking.court_id) return false;
  return (
    id(metadata.organization_id) === id(booking.organization_id) &&
    id(metadata.court_id) === id(booking.court_id) &&
    id(metadata.player_id) === id(booking.player_id ?? 'guest') &&
    metadata.booking_date === booking.booking_date &&
    minute(metadata.start_time) === minute(booking.start_time) &&
    minute(metadata.end_time) === minute(booking.end_time)
  );
}
