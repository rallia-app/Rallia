import { assertEquals } from 'jsr:@std/assert';
import en from '../../../packages/shared-translations/src/locales/en-US.json' with { type: 'json' };
import fr from '../../../packages/shared-translations/src/locales/fr-CA.json' with { type: 'json' };
import {
  COURT_BOOKING_CLOSED_MESSAGE,
  courtBookingClosedMessage,
  isClubBookingOpen,
} from '../_shared/club-booking.ts';

// deno-lint-ignore no-explicit-any
function dbAnswering(answer: { data: any; error: any }) {
  const query = {
    select: () => query,
    eq: () => query,
    maybeSingle: () => Promise.resolve(answer),
  };
  return { from: () => query };
}

Deno.test('booking is open only when the switch says so', async () => {
  assertEquals(
    await isClubBookingOpen(dbAnswering({ data: { enabled: true }, error: null })),
    true
  );
  assertEquals(
    await isClubBookingOpen(dbAnswering({ data: { enabled: false }, error: null })),
    false
  );
  assertEquals(await isClubBookingOpen(dbAnswering({ data: null, error: null })), false);
  assertEquals(
    await isClubBookingOpen(dbAnswering({ data: { enabled: true }, error: { message: 'down' } })),
    false
  );
});

Deno.test('the closed message follows the player language', () => {
  assertEquals(courtBookingClosedMessage('fr-CA'), COURT_BOOKING_CLOSED_MESSAGE['fr-CA']);
  assertEquals(courtBookingClosedMessage('en-US'), COURT_BOOKING_CLOSED_MESSAGE['en-US']);
  assertEquals(courtBookingClosedMessage(null), COURT_BOOKING_CLOSED_MESSAGE['en-US']);
});

Deno.test('the closed message matches the locale files', () => {
  assertEquals(COURT_BOOKING_CLOSED_MESSAGE['en-US'], en.clubBooking.courtClosed);
  assertEquals(COURT_BOOKING_CLOSED_MESSAGE['fr-CA'], fr.clubBooking.courtClosed);
});
