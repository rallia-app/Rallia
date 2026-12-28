export interface SeasonRefundAmounts {
  cardCents: number;
  creditCents: number;
  /** Set for a whole-season cancellation, left out for one player. */
  paidCount?: number;
}

export interface RefundLine {
  key: string;
  params: { amountCents: number; count?: number };
}

/**
 * What the organizer reads about money before cancelling a season or removing a
 * player. Both give the whole entry back, whatever the season's refund policy.
 */
export function seasonRefundLines({
  cardCents,
  creditCents,
  paidCount,
}: SeasonRefundAmounts): RefundLine[] {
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
