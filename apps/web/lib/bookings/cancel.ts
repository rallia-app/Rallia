/**
 * Booking Cancellation Service
 *
 * Handles cancelling bookings with refund processing based on cancellation policy.
 */

import type { SupabaseClient } from '@supabase/supabase-js';
import type {
  CancelBookingParams,
  CancelBookingResult,
  RefundStatus,
} from '@rallia/shared-services';
import {
  getCancellationPolicy,
  calculateRefundAmount,
  isPaymentOfBooking,
} from '@rallia/shared-services';
import { createRefund, cancelPaymentIntent, getPaymentIntent } from '@/lib/stripe/payments';
import { organizationNotificationFactory } from '@rallia/shared-services';

/**
 * Cancel a booking
 */
export async function cancelBooking(
  supabase: SupabaseClient,
  params: CancelBookingParams
): Promise<CancelBookingResult> {
  // 1. Get the booking
  const { data: booking, error: bookingError } = await supabase
    .from('booking')
    .select(
      `
      id,
      organization_id,
      court_id,
      player_id,
      booking_date,
      start_time,
      end_time,
      status,
      price_cents,
      stripe_payment_intent_id
    `
    )
    .eq('id', params.bookingId)
    .single();

  if (bookingError || !booking) {
    throw new Error('Booking not found');
  }

  // 2. Check if booking can be cancelled
  if (booking.status === 'cancelled') {
    throw new Error('Booking is already cancelled');
  }

  if (booking.status === 'completed') {
    throw new Error('Cannot cancel a completed booking');
  }

  // 3. Calculate hours until booking
  const bookingDateTime = new Date(`${booking.booking_date}T${booking.start_time}`);
  const now = new Date();
  const hoursUntilBooking = (bookingDateTime.getTime() - now.getTime()) / (1000 * 60 * 60);

  // 4. Get cancellation policy
  const policy = await getCancellationPolicy(supabase, booking.organization_id);

  // 5. Calculate refund amount
  const refundFor = (paidCents: number) =>
    params.forceCancel
      ? { refundAmountCents: paidCents, refundPercent: 100 }
      : calculateRefundAmount(paidCents, hoursUntilBooking, policy);
  let { refundAmountCents, refundPercent } = refundFor(booking.price_cents);

  // 6. Process refund if applicable
  let refundStatus: RefundStatus = 'none';
  let refundMessage: string | undefined;

  if (booking.stripe_payment_intent_id) {
    try {
      // Check the PaymentIntent status
      const paymentIntent = await getPaymentIntent(booking.stripe_payment_intent_id);

      if (!isPaymentOfBooking(paymentIntent.metadata, booking)) {
        console.error('Payment is not for this booking', booking.id);
        refundAmountCents = 0;
        refundStatus = 'failed';
        refundMessage = 'Failed to process refund. Please contact support.';
      } else if (
        paymentIntent.status === 'requires_payment_method' ||
        paymentIntent.status === 'requires_confirmation' ||
        paymentIntent.status === 'requires_action'
      ) {
        // Payment not completed yet, just cancel the intent
        await cancelPaymentIntent(booking.stripe_payment_intent_id);
        refundStatus = 'none';
        refundMessage = 'Payment cancelled (not yet processed)';
      } else if (paymentIntent.status === 'succeeded') {
        // What was paid counts, not the price or charge written on the booking.
        ({ refundAmountCents, refundPercent } = refundFor(paymentIntent.amount_received));

        if (refundAmountCents > 0) {
          const refundResult = await createRefund({
            paymentIntentId: paymentIntent.id,
            amountCents: refundAmountCents,
            reason: 'requested_by_customer',
            metadata: {
              booking_id: booking.id,
              cancelled_by: params.cancelledBy,
              reason: params.reason || 'Customer requested cancellation',
            },
            // The club received the money, so the refund comes out of its balance.
            reverseTransfer: true,
            idempotencyKey: `booking-refund-${booking.id}`,
          });

          refundStatus =
            refundResult.amountCents === paymentIntent.amount_received ? 'refunded' : 'partial';
          refundMessage = `Refunded ${refundPercent}% (${refundResult.amountCents / 100} ${paymentIntent.currency?.toUpperCase()})`;
        } else {
          refundStatus = 'none';
          refundMessage = 'No refund - cancelled outside refund window';
        }
      }
    } catch (stripeError) {
      console.error('Error processing refund:', stripeError);
      refundStatus = 'failed';
      refundMessage = 'Failed to process refund. Please contact support.';
    }
  }

  // 7. Update booking status
  const { error: updateError } = await supabase
    .from('booking')
    .update({
      status: 'cancelled',
      cancelled_at: new Date().toISOString(),
      cancelled_by: params.cancelledBy,
      cancellation_reason: params.reason,
      refund_amount_cents: refundAmountCents,
      refund_status: refundStatus,
      updated_at: new Date().toISOString(),
    })
    .eq('id', params.bookingId);

  if (updateError) {
    throw new Error(`Failed to update booking: ${updateError.message}`);
  }

  // 8. Send notifications
  try {
    // Get court details for notification
    const { data: courtData } = await supabase
      .from('court')
      .select('name, facility:facility_id(name)')
      .eq('id', booking.court_id)
      .single();

    let playerName = 'A player';
    if (booking.player_id) {
      const { data: playerData } = await supabase
        .from('profile')
        .select('full_name')
        .eq('id', booking.player_id)
        .single();
      if (playerData?.full_name) {
        playerName = playerData.full_name;
      }
    }

    const courtName = courtData?.name || 'Court';
    const facilityName = (courtData?.facility as { name?: string } | null)?.name || '';

    // Determine if cancelled by player or organization
    const cancelledByPlayer = params.cancelledBy === booking.player_id;

    if (cancelledByPlayer) {
      // Notify organization staff that a player cancelled
      await organizationNotificationFactory.bookingCancelledByPlayer(
        booking.organization_id,
        booking.id,
        {
          bookingId: booking.id,
          courtName,
          facilityName,
          bookingDate: booking.booking_date,
          startTime: booking.start_time,
          endTime: booking.end_time,
          playerName,
        }
      );
    } else if (booking.player_id) {
      // Notify player that organization cancelled their booking
      await organizationNotificationFactory.bookingCancelledByOrg(
        booking.organization_id,
        booking.player_id,
        booking.id,
        {
          bookingId: booking.id,
          courtName,
          facilityName,
          bookingDate: booking.booking_date,
          startTime: booking.start_time,
          endTime: booking.end_time,
        }
      );
    }
  } catch (notifError) {
    // Don't fail the cancellation if notification fails
    console.error('Failed to send cancellation notifications:', notifError);
  }

  return {
    success: true,
    refundAmountCents,
    refundStatus,
    message: refundMessage,
  };
}
