/** What one entry cost its payer, straight from their payment row. */
export interface PaidEntry {
  feePayer: 'player_pays' | 'organizer_absorbs';
  /** Taken from the card. */
  amountChargedCents: number;
  serviceFeeCents: number;
  feeTaxCents: number;
  /** Paid with Rallia credit, on top of the card. */
  creditAppliedCents: number;
}

export interface RefundRule {
  kind: 'none' | 'partial' | 'full';
  partialBps: number | null;
  cutoffAt: string | null;
}

export interface WithdrawalAmounts {
  cardBackCents: number;
  creditBackCents: number;
  /** Service fee and its taxes, paid by the player and never returned. */
  feesKeptCents: number;
  /** Why nothing comes back, when nothing does. */
  zeroReason: 'policy' | 'cutoff' | null;
}

/**
 * Mirrors tournament_request_refund / season_request_refund, so the sheet shows
 * what the server will do. The server still decides.
 */
export function withdrawalAmounts(
  paid: PaidEntry,
  rule: RefundRule,
  now: Date = new Date()
): WithdrawalAmounts {
  const fees = paid.feePayer === 'player_pays' ? paid.serviceFeeCents + paid.feeTaxCents : 0;
  const nothing = { cardBackCents: 0, creditBackCents: 0, feesKeptCents: 0 };
  if (rule.kind === 'none') return { ...nothing, zeroReason: 'policy' };
  if (rule.cutoffAt && now > new Date(rule.cutoffAt)) return { ...nothing, zeroReason: 'cutoff' };

  const cardEntry = Math.max(paid.amountChargedCents - fees, 0);
  const wholeEntry = Math.max(paid.amountChargedCents + paid.creditAppliedCents - fees, 0);
  let cardBackCents = cardEntry;
  let creditBackCents = paid.creditAppliedCents;
  if (rule.kind === 'partial') {
    const share = (cents: number) => Math.round((cents * (rule.partialBps ?? 0)) / 10000);
    cardBackCents = share(cardEntry);
    creditBackCents = Math.min(
      Math.max(share(wholeEntry) - cardBackCents, 0),
      paid.creditAppliedCents
    );
  }
  const total = paid.amountChargedCents + paid.creditAppliedCents;
  return {
    cardBackCents,
    creditBackCents,
    feesKeptCents: Math.min(fees, total - cardBackCents - creditBackCents),
    zeroReason: cardBackCents + creditBackCents > 0 ? null : 'policy',
  };
}
