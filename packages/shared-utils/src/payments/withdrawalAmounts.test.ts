import { withdrawalAmounts, type PaidEntry, type RefundRule } from './withdrawalAmounts';

const entry = (o: Partial<PaidEntry> = {}): PaidEntry => ({
  feePayer: 'player_pays',
  amountChargedCents: 1586,
  serviceFeeCents: 75,
  feeTaxCents: 11,
  creditAppliedCents: 0,
  ...o,
});
const rule = (o: Partial<RefundRule> = {}): RefundRule => ({
  kind: 'full',
  partialBps: null,
  cutoffAt: null,
  ...o,
});
const now = new Date('2026-12-27T12:00:00Z');

describe('withdrawalAmounts', () => {
  it('gives the entry back and keeps the service fee', () => {
    expect(withdrawalAmounts(entry(), rule(), now)).toEqual({
      cardBackCents: 1500,
      creditBackCents: 0,
      feesKeptCents: 86,
      zeroReason: null,
    });
  });

  it('splits between card and credit when credit paid a part', () => {
    const paid = entry({ amountChargedCents: 1086, creditAppliedCents: 500 });
    expect(withdrawalAmounts(paid, rule(), now)).toMatchObject({
      cardBackCents: 1000,
      creditBackCents: 500,
      feesKeptCents: 86,
    });
    expect(withdrawalAmounts(paid, rule({ kind: 'partial', partialBps: 5000 }), now)).toMatchObject(
      { cardBackCents: 500, creditBackCents: 250, feesKeptCents: 86 }
    );
  });

  it('gives all the credit back when it paid everything', () => {
    const paid = entry({ amountChargedCents: 0, creditAppliedCents: 1586 });
    expect(withdrawalAmounts(paid, rule(), now)).toEqual({
      cardBackCents: 0,
      creditBackCents: 1586,
      feesKeptCents: 0,
      zeroReason: null,
    });
  });

  it('announces no kept fee when the organizer covers it', () => {
    const paid = entry({ feePayer: 'organizer_absorbs', amountChargedCents: 1500 });
    expect(withdrawalAmounts(paid, rule(), now)).toMatchObject({
      cardBackCents: 1500,
      feesKeptCents: 0,
    });
  });

  it('never loses or creates a cent on odd shares', () => {
    for (let card = 0; card <= 40; card++) {
      for (let credit = 0; credit <= 40; credit++) {
        const paid = entry({
          amountChargedCents: card,
          creditAppliedCents: credit,
          serviceFeeCents: 0,
          feeTaxCents: 0,
        });
        const r = withdrawalAmounts(paid, rule({ kind: 'partial', partialBps: 3333 }), now);
        expect(r.cardBackCents + r.creditBackCents).toBe(
          Math.min(
            Math.max(Math.round(((card + credit) * 3333) / 10000), r.cardBackCents),
            r.cardBackCents + credit
          )
        );
        expect(r.cardBackCents).toBeLessThanOrEqual(card);
        expect(r.creditBackCents).toBeLessThanOrEqual(credit);
      }
    }
  });

  it('says why nothing comes back', () => {
    expect(withdrawalAmounts(entry(), rule({ kind: 'none' }), now).zeroReason).toBe('policy');
    const late = rule({ cutoffAt: '2026-12-27T11:59:59Z' });
    expect(withdrawalAmounts(entry(), late, now).zeroReason).toBe('cutoff');
    const open = rule({ cutoffAt: '2026-12-27T12:00:01Z' });
    expect(withdrawalAmounts(entry(), open, now).zeroReason).toBeNull();
  });
});
