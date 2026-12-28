import { assert, assertEquals } from 'jsr:@std/assert@1';

import {
  NOTIFICATION_DEFAULTS,
  type NotificationKind,
} from '../../../packages/shared-types/src/notificationDefaults.ts';
import { channelsByPreference } from '../send-notification/delivery-rules.ts';
import { generateEmailHtml } from '../send-notification/templates/match.ts';
import type { DeliveryChannel, NotificationRecord } from '../send-notification/types.ts';

const byDefault = (type: string) => [...channelsByPreference(type, new Map())];

Deno.test('every kind the database knows has default channels', async () => {
  const types = await Deno.readTextFile(
    new URL('../../../packages/shared-types/src/supabase.ts', import.meta.url)
  );
  const kinds = types
    .split('notification_type_enum: [')[1]
    .split(']')[0]
    .match(/[a-z_]+/g)!;
  assert(kinds.length > 50);
  assertEquals([...kinds].sort(), Object.keys(NOTIFICATION_DEFAULTS).sort());
});

Deno.test('cancellations, removals and decisions leave the bell', () => {
  for (const type of [
    'season_cancelled',
    'session_cancelled',
    'tournament_registration_approved',
    'tournament_registration_removed',
    'tournament_match_walkover',
    'tournament_dispute_escalated',
    'session_score_contested',
    'league_member_rejected',
    'season_member_removed',
  ]) {
    assertEquals(byDefault(type), ['email', 'push'], type);
  }
});

Deno.test('the check-in reminder never leaves the bell', () => {
  assertEquals(byDefault('availability_refresh_reminder'), []);
  // Not even for a player who once turned every channel on.
  const allOn = new Map<DeliveryChannel, boolean>([
    ['email', true],
    ['push', true],
    ['sms', true],
  ]);
  assertEquals([...channelsByPreference('availability_refresh_reminder', allOn)], []);
});

Deno.test('a kind without defaults stays in the bell', () => {
  assertEquals(byDefault('kind_nobody_listed'), []);
});

Deno.test("the player's own choice wins over the default", () => {
  const prefs = new Map<DeliveryChannel, boolean>([
    ['email', false],
    ['sms', true],
  ]);
  assertEquals([...channelsByPreference('season_cancelled', prefs)], ['push', 'sms']);
});

const email = (type: NotificationKind, locale: string) =>
  generateEmailHtml(
    {
      id: 'n',
      user_id: 'u',
      type,
      target_id: null,
      title: 'T',
      body: 'B',
      payload: { tournamentId: '11111111-1111-4111-8111-111111111111' },
      priority: 'high',
      scheduled_at: null,
      expires_at: null,
      read_at: null,
      organization_id: null,
      created_at: '',
      updated_at: '',
    } satisfies NotificationRecord,
    locale,
    'https://rallia.example'
  );

Deno.test('the new tournament e-mails open the tournament', () => {
  for (const type of [
    'tournament_registration_approved',
    'tournament_registration_removed',
    'tournament_match_walkover',
    'tournament_dispute_escalated',
    'tournament_action_required',
  ] as const) {
    assert(email(type, 'fr-CA').includes('to=tournament'), type);
  }
  // A game to decide is not a registration to complete.
  assert(!email('tournament_action_required', 'en-US').includes('Complete your registration'));
});
