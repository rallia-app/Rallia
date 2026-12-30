import { assertEquals } from 'jsr:@std/assert@1';

import { withoutAddresses } from '../resend-webhook/log-payload.ts';

Deno.test('the e-mail log keeps the event and drops every address', () => {
  const event = {
    type: 'email.delivered',
    created_at: '2026-12-28T00:00:00Z',
    data: {
      email_id: 'r1',
      to: ['someone@example.test'],
      cc: ['c@example.test'],
      bcc: ['b@example.test'],
      subject: 'Hi',
    },
  };
  const logged = withoutAddresses(event);
  assertEquals(logged.data, { email_id: 'r1', subject: 'Hi' } as unknown as typeof event.data);
  assertEquals(logged.type, 'email.delivered');
  assertEquals(event.data.to, ['someone@example.test']);
});
