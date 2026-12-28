export interface SeasonRefundAmounts {
  cardCents: number;
  creditCents: number;
  /** One player: already refunded before, by hand in Stripe. */
  refundedCents?: number;
  /** Set for a whole-season cancellation, left out for one player. */
  paidCount?: number;
}

export interface RefundLine {
  key: string;
  params: { amountCents: number; count?: number; refundedCents?: number };
}

/**
 * What the organizer reads about money before cancelling a season or removing a
 * player. Both give the whole entry back, whatever the season's refund policy.
 */
export function seasonRefundLines({
  cardCents,
  creditCents,
  refundedCents = 0,
  paidCount,
}: SeasonRefundAmounts): RefundLine[] {
  if (paidCount === undefined && refundedCents > 0) {
    return removalLines('eventPayments.removalRest', { cardCents, creditCents, refundedCents });
  }
  const lines: RefundLine[] = [];
  const whole = paidCount !== undefined;
  if (cardCents > 0) {
    lines.push({
      key: whole ? 'leagueDetail.seasonRefund.everyone' : 'leagueDetail.seasonRefund.player',
      params: { amountCents: cardCents, ...(whole && { count: paidCount }) },
    });
  }
  if (creditCents > 0) {
    lines.push({
      key: whole
        ? 'leagueDetail.seasonRefund.everyoneCredit'
        : 'leagueDetail.seasonRefund.playerCredit',
      params: { amountCents: creditCents },
    });
  }
  return lines;
}

/** Same for a player removed from a tournament. */
export function tournamentRemovalLines(amounts: SeasonRefundAmounts): RefundLine[] {
  return removalLines(
    (amounts.refundedCents ?? 0) > 0 ? 'eventPayments.removalRest' : 'eventPayments.removalFull',
    amounts
  );
}

function removalLines(
  cardKey: string,
  { cardCents, creditCents, refundedCents }: SeasonRefundAmounts
): RefundLine[] {
  const lines: RefundLine[] = [];
  if (cardCents > 0) {
    lines.push({
      key: cardKey,
      params: { amountCents: cardCents, ...(refundedCents ? { refundedCents } : {}) },
    });
  }
  if (creditCents > 0) {
    lines.push({
      key: 'leagueDetail.seasonRefund.playerCredit',
      params: { amountCents: creditCents },
    });
  }
  return lines;
}
