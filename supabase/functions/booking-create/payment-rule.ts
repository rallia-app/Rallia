export interface PaymentRuleInput {
  isFreeSlot: boolean;
  isOrgStaff: boolean;
  /** Staff booking for a player or a guest, usually paid at the club. */
  isStaffBooking: boolean;
  skipPayment?: boolean;
}

/** Only club staff may waive the payment of a priced slot. */
export function isPaymentWaived(input: PaymentRuleInput): boolean {
  if (input.isFreeSlot) return true;
  if (!input.isOrgStaff) return false;
  return input.skipPayment === true || (input.isStaffBooking && input.skipPayment !== false);
}
