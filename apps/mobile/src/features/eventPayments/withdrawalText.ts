import type { MyEntryPayment, TournamentRefundResult } from '@rallia/shared-services';
import { formatPrice, withdrawalAmounts, type RefundRule } from '@rallia/shared-utils';

import type { TranslationKey } from '../../hooks';

type Translate = (key: TranslationKey, options?: Record<string, string | number>) => string;

/** The refund columns tournaments and seasons share. */
interface EventRefundColumns {
  refund_policy_kind: RefundRule['kind'];
  refund_partial_bps: number | null;
  refund_cutoff_at: string | null;
}

/** What was paid, what comes back and where, for the withdrawal confirmation. */
export function withdrawalLines(
  payment: MyEntryPayment,
  event: EventRefundColumns,
  t: Translate,
  locale: string,
  zeroKeys: { policy: TranslationKey; cutoff: TranslationKey }
): string {
  const money = (cents: number) => formatPrice(cents, payment.currency, { locale });
  const back = withdrawalAmounts(payment, {
    kind: event.refund_policy_kind,
    partialBps: event.refund_partial_bps,
    cutoffAt: event.refund_cutoff_at,
  });
  const card = payment.amountChargedCents;
  const credit = payment.creditAppliedCents;
  const paid =
    credit === 0
      ? t('eventPayments.paidCard', { amount: money(card) })
      : card === 0
        ? t('eventPayments.paidCredit', { credit: money(credit) })
        : t('eventPayments.paidCardAndCredit', { amount: money(card), credit: money(credit) });
  const cutoff = event.refund_cutoff_at
    ? new Date(event.refund_cutoff_at).toLocaleDateString(locale, {
        year: 'numeric',
        month: 'short',
        day: 'numeric',
      })
    : '';
  return [
    paid,
    back.cardBackCents > 0
      ? t('eventPayments.backToCard', { amount: money(back.cardBackCents) })
      : null,
    back.creditBackCents > 0
      ? t('eventPayments.backToCredit', { amount: money(back.creditBackCents) })
      : null,
    back.zeroReason ? t(zeroKeys[back.zeroReason], { date: cutoff }) : null,
    back.feesKeptCents > 0
      ? t('eventPayments.feesKept', { amount: money(back.feesKeptCents) })
      : null,
  ]
    .filter(Boolean)
    .join('\n');
}

/** Toast once the withdrawal went through, with what really came back. */
export function refundedText(
  result: TournamentRefundResult,
  currency: string,
  t: Translate,
  locale: string,
  nothingKey: TranslationKey
): string {
  const amount = formatPrice(result.refundedCents, currency, { locale });
  const credit = formatPrice(result.creditReturnedCents, currency, { locale });
  if (result.refundedCents > 0 && result.creditReturnedCents > 0)
    return t('eventPayments.refundedCardAndCredit', { amount, credit });
  if (result.refundedCents > 0) return t('eventPayments.refundedCard', { amount });
  if (result.creditReturnedCents > 0) return t('eventPayments.refundedCredit', { credit });
  return t(nothingKey);
}
