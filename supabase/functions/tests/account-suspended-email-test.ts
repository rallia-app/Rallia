import { assert, assertEquals } from 'jsr:@std/assert@1';

import { channelsForAccount } from '../send-notification/delivery-rules.ts';
import { generateEmailHtml } from '../send-notification/templates/match.ts';
import type { DeliveryChannel, NotificationRecord } from '../send-notification/types.ts';

const all = new Set<DeliveryChannel>(['email', 'push', 'sms']);

Deno.test('a suspended player gets nothing but the suspension e-mail', () => {
  assertEquals([...channelsForAccount('match_invitation', 'suspended', all)], []);
  assertEquals([...channelsForAccount('new_message', 'suspended', all)], []);
  // Even if they turned every e-mail off.
  assertEquals([...channelsForAccount('account_suspended', 'suspended', new Set())], ['email']);
  assertEquals([...channelsForAccount('account_suspended', 'suspended', all)], ['email']);
});

Deno.test('a deleted account gets nothing at all', () => {
  assertEquals([...channelsForAccount('match_invitation', 'deleted', all)], []);
  assertEquals([...channelsForAccount('account_suspended', 'deleted', all)], []);
});

Deno.test('other players keep their preferences', () => {
  assertEquals(channelsForAccount('match_invitation', 'active', all), all);
  assertEquals(channelsForAccount('match_invitation', null, all), all);
});

const record = (body: string): NotificationRecord => ({
  id: 'n',
  user_id: 'u',
  type: 'account_suspended',
  target_id: null,
  title: 'Ton compte Rallia est suspendu',
  body,
  payload: { reasonCode: 'spam' },
  priority: 'high',
  scheduled_at: null,
  expires_at: null,
  read_at: null,
  organization_id: null,
  created_at: '',
  updated_at: '',
});

for (const locale of ['fr-CA', 'en-US']) {
  Deno.test(`suspension e-mail (${locale}): reason, no app link, no unsubscribe, escaped`, () => {
    const html = generateEmailHtml(
      record('Raison : <b>spam</b>. contact@rallia.ca'),
      locale,
      'https://rallia.app'
    );
    assert(html.includes('&lt;b&gt;spam'), 'admin text must be escaped');
    assert(!html.includes('/api/go'), 'no link into an app they cannot open');
    assert(!/unsubscribe|désabonner|settings\/notifications/i.test(html), 'no unsubscribe');
    assert(!html.includes('account.footerNote') && !html.includes('preheader.'), 'translated');
  });
}

Deno.test('other e-mails keep their button and unsubscribe link', () => {
  const html = generateEmailHtml(
    { ...record('x'), type: 'match_cancelled' },
    'fr-CA',
    'https://rallia.app',
    'https://rallia.app/u'
  );
  assert(html.includes('/api/go') && html.includes('https://rallia.app/u'));
});
