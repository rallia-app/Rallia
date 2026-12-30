import en from '../../../shared-translations/src/locales/en-US.json';
import fr from '../../../shared-translations/src/locales/fr-CA.json';

import {
  accountDeletionLines,
  needsPayoutSetup,
  type AccountDeletionEvent,
  type AccountDeletionPlan,
} from './accountDeletion';

const event = (e: Partial<AccountDeletionEvent>): AccountDeletionEvent => ({
  action: 'leave',
  kind: 'tournament',
  id: 'e',
  name: 'Open',
  currency: 'CAD',
  ...e,
});
const plan = (p: Partial<AccountDeletionPlan>): AccountDeletionPlan => ({
  events: [],
  credit_cents: 0,
  owed: [],
  payout_ready: false,
  payment_in_progress: false,
  token: 't',
  ...p,
});
const CASES: [string, Partial<AccountDeletionPlan>, [string, object][]][] = [
  ['nothing to warn about', {}, []],
  ['a free event', { events: [event({})] }, [['leave', { name: 'Open' }]]],
  [
    'a partial refund, and what is kept',
    { events: [event({ card_cents: 2500, kept_cents: 2500 })] },
    [
      ['leaveRefund', { name: 'Open', amount: '$25.00' }],
      ['kept', { name: 'Open', amount: '$25.00' }],
    ],
  ],
  [
    'a partner who paid, card and credit',
    { events: [event({ card_cents: 4000, credit_cents: 1000, to_partner: true })] },
    [['leavePartner', { name: 'Open', amount: '$50.00' }]],
  ],
  [
    'their own credit back is only in the credit they lose',
    { events: [event({ credit_cents: 1000 })], credit_cents: 1000 },
    [
      ['leave', { name: 'Open' }],
      ['credit', { amount: '$10.00' }],
    ],
  ],
  [
    'a co-organizer takes over',
    { events: [event({ action: 'hand_over', to_name: 'Un', players: 8 })] },
    [['handOver', { name: 'Open', organizer: 'Un', players: 8 }]],
  ],
  [
    'cancelled: free, paid by card, paid with credit too',
    {
      events: [
        event({ action: 'cancel', players: 3, entries_refunded: 0 }),
        event({ action: 'cancel', players: 9, entries_refunded: 4, card_cents: 20000 }),
        event({
          action: 'cancel',
          players: 9,
          entries_refunded: 4,
          card_cents: 19000,
          credit_cents: 1000,
        }),
      ],
    },
    [
      ['cancel', { name: 'Open', players: 3 }],
      ['cancelRefund', { name: 'Open', players: 9, entries: 4, amount: '$200.00' }],
      [
        'cancelRefundCredit',
        { name: 'Open', players: 9, entries: 4, amount: '$190.00', credit: '$10.00' },
      ],
    ],
  ],
  [
    'money owed without a payout account, and a payment in progress',
    { owed: [{ cents: 12345, currency: 'CAD' }], payment_in_progress: true },
    [
      ['owed', { amount: '$123.45' }],
      ['payment', {}],
    ],
  ],
  [
    'money owed that will be paid',
    { owed: [{ cents: 100, currency: 'CAD' }], payout_ready: true },
    [['owedReady', { amount: '$1.00' }]],
  ],
];

it.each(CASES)('%s', (_, given, expected) => {
  expect(accountDeletionLines(plan(given)).map(l => [l.key, l.params])).toEqual(expected);
});

it('offers the payout setup only when money has nowhere to go', () => {
  const owed = [{ cents: 100, currency: 'CAD' }];
  expect(needsPayoutSetup(plan({ owed }))).toBe(true);
  expect(needsPayoutSetup(plan({ owed, payout_ready: true }))).toBe(false);
  expect(needsPayoutSetup(plan({}))).toBe(false);
});

it('every sentence exists for the person and for the team, with the same values, in both languages', () => {
  const texts = [en, fr].flatMap(d => [
    d.settings.deleteAccountPlan as Record<string, string>,
    d.admin.users.detail.actions.deletePlan as Record<string, string>,
  ]);
  for (const line of CASES.flatMap(([, given]) => accountDeletionLines(plan(given)))) {
    for (const text of texts) {
      const used = [...(text[line.key] ?? '').matchAll(/\{(\w+)\}/g)].map(m => m[1]).sort();
      expect([line.key, used]).toEqual([line.key, Object.keys(line.params).sort()]);
    }
  }
});
