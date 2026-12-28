import fs from 'node:fs';
import path from 'node:path';

import { seasonRefundLines, tournamentRemovalLines } from './refundCopy';

const locale = (name: string) =>
  JSON.parse(
    fs.readFileSync(
      path.join(__dirname, `../../../shared-translations/src/locales/${name}.json`),
      'utf8'
    )
  );
const read = (tree: unknown, key: string) =>
  key.split('.').reduce<unknown>((o, k) => (o as Record<string, unknown>)?.[k], tree);

describe('seasonRefundLines', () => {
  it('names the whole card amount for a removed player', () => {
    expect(seasonRefundLines({ cardCents: 1500, creditCents: 0 })).toEqual([
      { key: 'leagueDetail.seasonRefund.player', params: { amountCents: 1500 } },
    ]);
  });

  it('adds the credit that goes back, alone when the card paid nothing', () => {
    expect(seasonRefundLines({ cardCents: 1000, creditCents: 500 }).map(l => l.key)).toEqual([
      'leagueDetail.seasonRefund.player',
      'leagueDetail.seasonRefund.playerCredit',
    ]);
    expect(seasonRefundLines({ cardCents: 0, creditCents: 1500 })).toEqual([
      { key: 'leagueDetail.seasonRefund.playerCredit', params: { amountCents: 1500 } },
    ]);
  });

  it('counts the paid players when the whole season is cancelled', () => {
    expect(seasonRefundLines({ cardCents: 3000, creditCents: 200, paidCount: 2 })).toEqual([
      { key: 'leagueDetail.seasonRefund.everyone', params: { amountCents: 3000, count: 2 } },
      { key: 'leagueDetail.seasonRefund.everyoneCredit', params: { amountCents: 200 } },
    ]);
  });

  it('shows only what is left after an earlier refund, for a season and a tournament', () => {
    const amounts = { cardCents: 1000, creditCents: 200, refundedCents: 500 };
    const lines = [
      { key: 'eventPayments.removalRest', params: { amountCents: 1000, refundedCents: 500 } },
      { key: 'leagueDetail.seasonRefund.playerCredit', params: { amountCents: 200 } },
    ];
    expect(seasonRefundLines(amounts)).toEqual(lines);
    expect(tournamentRemovalLines(amounts)).toEqual(lines);
    expect(tournamentRemovalLines({ cardCents: 1500, creditCents: 0, refundedCents: 0 })).toEqual([
      { key: 'eventPayments.removalFull', params: { amountCents: 1500 } },
    ]);
  });

  it('says nothing when nobody paid', () => {
    expect(seasonRefundLines({ cardCents: 0, creditCents: 0, paidCount: 0 })).toEqual([]);
  });

  it.each(['en-US', 'fr-CA'])('has its sentences in %s, with every placeholder', name => {
    const tree = locale(name);
    const lines = [
      ...seasonRefundLines({ cardCents: 1, creditCents: 1 }),
      ...seasonRefundLines({ cardCents: 1, creditCents: 1, paidCount: 1 }),
      ...tournamentRemovalLines({ cardCents: 1, creditCents: 1 }),
      ...tournamentRemovalLines({ cardCents: 1, creditCents: 1, refundedCents: 1 }),
    ];
    for (const { key, params } of lines) {
      const text = read(tree, key);
      expect(text).toEqual(expect.stringContaining('{amount}'));
      if (params.count !== undefined) expect(text).toEqual(expect.stringContaining('{count}'));
      if (params.refundedCents) expect(text).toEqual(expect.stringContaining('{refunded}'));
    }
  });

  it.each([
    ['en-US', /can.t join|won't be able to join/],
    ['fr-CA', /ne pourra plus/],
  ])('warns in %s that a removed player cannot come back to the season', (name, blocked) => {
    const { roster, confirm } = locale(name).leagueDetail;
    expect(roster.removeConfirmFree).toMatch(blocked);
    expect(confirm.removeMessagePaid).toMatch(blocked);
  });
});
