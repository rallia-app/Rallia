import { assertEquals } from 'jsr:@std/assert';

import { type AdminRoleLookup, refuseUnlessAdmin } from '../_shared/admin-session.ts';

const ROLES: Record<string, string | null> = {
  boss: 'super_admin',
  helper: 'support',
  player: null,
};
const lookup: AdminRoleLookup = token =>
  Promise.resolve(token in ROLES ? { role: ROLES[token] } : null);
const request = (token?: string) =>
  new Request('http://x', { headers: token ? { 'x-admin-token': token } : {} });

Deno.test('only an admin with the right role goes on', async () => {
  const status = async (token?: string) =>
    (await refuseUnlessAdmin(request(token), ['super_admin'], lookup))?.status ?? 'ok';
  assertEquals(await status(), 401);
  assertEquals(await status('unknown'), 401);
  assertEquals(await status('player'), 403);
  assertEquals(await status('helper'), 403);
  assertEquals(await status('boss'), 'ok');
});
