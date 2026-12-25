import { assertEquals } from 'jsr:@std/assert';
import { isPaymentWaived } from '../booking-create/payment-rule.ts';

const player = { isFreeSlot: false, isOrgStaff: false, isStaffBooking: false };
const staff = { isFreeSlot: false, isOrgStaff: true, isStaffBooking: false };

Deno.test('a player cannot waive the payment of a priced slot', () => {
  assertEquals(isPaymentWaived({ ...player, skipPayment: true }), false);
  assertEquals(isPaymentWaived(player), false);
});

Deno.test('a free slot needs no payment', () => {
  assertEquals(isPaymentWaived({ ...player, isFreeSlot: true }), true);
});

Deno.test('club staff can waive the payment', () => {
  assertEquals(isPaymentWaived({ ...staff, skipPayment: true }), true);
  assertEquals(isPaymentWaived(staff), false);
});

Deno.test('a staff booking for someone else is paid at the club unless asked otherwise', () => {
  assertEquals(isPaymentWaived({ ...staff, isStaffBooking: true }), true);
  assertEquals(isPaymentWaived({ ...staff, isStaffBooking: true, skipPayment: false }), false);
});
