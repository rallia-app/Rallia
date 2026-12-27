import { isPaymentOfBooking, type BookedSlot } from './payment-match.ts';

export type RefundStatus = 'none' | 'pending' | 'partial' | 'refunded' | 'failed';

export interface BookingPayment extends BookedSlot {
  id: string;
  stripe_payment_intent_id: string;
}

export interface BookingRefund {
  refundAmountCents: number;
  refundStatus: RefundStatus;
  refundMessage: string;
}

/** The part of the Stripe client used here, so the tests need no Stripe package. */
export interface PaymentService {
  paymentIntents: {
    retrieve(id: string): Promise<{
      id: string;
      status: string;
      amount_received: number;
      currency: string;
      metadata: Record<string, string>;
    }>;
    cancel(id: string): Promise<unknown>;
  };
  refunds: {
    create(
      params: {
        payment_intent: string;
        amount: number;
        reason: 'requested_by_customer';
        reverse_transfer: true;
        metadata: Record<string, string>;
      },
      options: { idempotencyKey: string }
    ): Promise<{ amount: number }>;
  };
}

const FAILED = 'Failed to process refund. Please contact support.';

/** Gives back the payment of a cancelled booking. `refundFor` applies the club's policy. */
export async function refundBookingPayment(
  stripe: PaymentService,
  booking: BookingPayment,
  refundFor: (paidCents: number) => { refundAmountCents: number; refundPercent: number },
  metadata: Record<string, string>
): Promise<BookingRefund | null> {
  const paymentIntent = await stripe.paymentIntents.retrieve(booking.stripe_payment_intent_id);

  if (!isPaymentOfBooking(paymentIntent.metadata, booking)) {
    console.error('[booking-cancel] payment is not for this booking', booking.id);
    return { refundAmountCents: 0, refundStatus: 'failed', refundMessage: FAILED };
  }

  if (
    paymentIntent.status === 'requires_payment_method' ||
    paymentIntent.status === 'requires_confirmation' ||
    paymentIntent.status === 'requires_action'
  ) {
    await stripe.paymentIntents.cancel(paymentIntent.id);
    return {
      refundAmountCents: 0,
      refundStatus: 'none',
      refundMessage: 'Payment cancelled (not yet processed)',
    };
  }

  if (paymentIntent.status !== 'succeeded') return null;

  // What was paid counts, not the price or charge written on the booking.
  const { refundAmountCents, refundPercent } = refundFor(paymentIntent.amount_received);
  if (refundAmountCents <= 0) {
    return {
      refundAmountCents: 0,
      refundStatus: 'none',
      refundMessage: 'No refund - cancelled outside refund window',
    };
  }

  const refund = await stripe.refunds.create(
    {
      payment_intent: paymentIntent.id,
      amount: refundAmountCents,
      reason: 'requested_by_customer',
      // The club received the money, so the refund comes out of its balance.
      reverse_transfer: true,
      metadata: { booking_id: booking.id, ...metadata },
    },
    { idempotencyKey: `booking-refund-${booking.id}` }
  );

  return {
    refundAmountCents,
    refundStatus: refund.amount === paymentIntent.amount_received ? 'refunded' : 'partial',
    refundMessage: `Refunded ${refundPercent}% (${refund.amount / 100} ${paymentIntent.currency?.toUpperCase()})`,
  };
}
