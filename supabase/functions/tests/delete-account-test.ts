import { assertEquals } from 'jsr:@std/assert@1';

import { confirmationToken, deletionAnswer } from '../delete-account/answer.ts';

Deno.test('only a real token counts as a confirmation', () => {
  assertEquals(confirmationToken({ token: 'abc' }), 'abc');
  for (const body of [null, {}, { token: '' }, { token: 1 }, 'abc'])
    assertEquals(confirmationToken(body), null);
});

Deno.test('installed versions get the refusal they know', () => {
  const blockers = { mode: 'blocked' };
  assertEquals(deletionAnswer({ result: 'confirm', plan: {} }, null, blockers), {
    status: 409,
    body: {
      error: 'Account is linked to an active tournament or league',
      code: 'lt_records',
      reason: 'active_events',
      blockers,
    },
  });
});

Deno.test('a plan that changed since it was shown comes back to be shown again', () => {
  const plan = { token: 'new' };
  const answer = deletionAnswer({ result: 'confirm', plan }, 'old', null);
  assertEquals(answer.status, 409);
  assertEquals(answer.body.code, 'plan_changed');
  assertEquals(answer.body.plan, plan);
});

Deno.test('deleted now, or accepted and finished by the server', () => {
  assertEquals(deletionAnswer({ result: 'deleted' }, 't', null).body, {
    success: true,
    mode: 'anonymized',
  });
  assertEquals(deletionAnswer({ result: 'pending' }, 't', null), {
    status: 200,
    body: { success: true, mode: 'pending' },
  });
});
