import { formatPrice } from '../formatters';

/** What an account deletion does to the events and money of a person (account_deletion_plan). */
export interface AccountDeletionPlan {
  events: AccountDeletionEvent[];
  credit_cents: number;
  owed: { cents: number; currency: string }[];
  payout_ready: boolean;
  payment_in_progress: boolean;
  /** Sent back to confirm: the server refuses if anything changed since. */
  token: string;
}

export interface AccountDeletionEvent {
  action: 'leave' | 'hand_over' | 'cancel';
  kind: 'tournament' | 'league';
  id: string;
  name: string;
  to_name?: string | null;
  players?: number;
  entries_refunded?: number;
  card_cents?: number;
  credit_cents?: number;
  kept_cents?: number;
  to_partner?: boolean;
  currency?: string;
}

export type AccountDeletionLineKey =
  | 'leave'
  | 'leaveRefund'
  | 'leavePartner'
  | 'kept'
  | 'handOver'
  | 'cancel'
  | 'cancelRefund'
  | 'cancelRefundCredit'
  | 'credit'
  | 'owed'
  | 'owedReady'
  | 'payment';

export interface AccountDeletionLine {
  key: AccountDeletionLineKey;
  params: Record<string, string | number>;
}

/** An organizer owed money that has nowhere to go yet. */
export const needsPayoutSetup = (plan: AccountDeletionPlan): boolean =>
  plan.owed.length > 0 && !plan.payout_ready;

/** The sentences to show before confirming. Empty when nothing needs a warning. */
export function accountDeletionLines(
  plan: AccountDeletionPlan,
  locale?: string
): AccountDeletionLine[] {
  const lines: AccountDeletionLine[] = [];
  const add = (key: AccountDeletionLineKey, params: AccountDeletionLine['params'] = {}) =>
    lines.push({ key, params });
  const money = (cents: number, currency = 'CAD') => formatPrice(cents, currency, { locale });

  for (const event of plan.events) {
    const { name, currency } = event;
    const card = event.card_cents ?? 0;
    const credit = event.credit_cents ?? 0;
    const players = event.players ?? 0;

    if (event.action === 'hand_over') {
      add('handOver', { name, players, organizer: event.to_name ?? '' });
    } else if (event.action === 'cancel') {
      const entries = event.entries_refunded ?? 0;
      if (entries === 0) add('cancel', { name, players });
      else if (credit === 0) {
        add('cancelRefund', { name, players, entries, amount: money(card, currency) });
      } else {
        add('cancelRefundCredit', {
          name,
          players,
          entries,
          amount: money(card, currency),
          credit: money(credit, currency),
        });
      }
    } else {
      // Credit given back to the person themselves is part of the credit they lose.
      if (event.to_partner && card + credit > 0) {
        add('leavePartner', { name, amount: money(card + credit, currency) });
      } else if (card > 0) add('leaveRefund', { name, amount: money(card, currency) });
      else add('leave', { name });
      if ((event.kept_cents ?? 0) > 0) {
        add('kept', { name, amount: money(event.kept_cents ?? 0, currency) });
      }
    }
  }

  if (plan.credit_cents > 0) add('credit', { amount: money(plan.credit_cents) });
  for (const { cents, currency } of plan.owed) {
    add(plan.payout_ready ? 'owedReady' : 'owed', { amount: money(cents, currency) });
  }
  if (plan.payment_in_progress) add('payment');
  return lines;
}
