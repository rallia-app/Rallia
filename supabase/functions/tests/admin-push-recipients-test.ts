import { assertEquals } from 'jsr:@std/assert';

import { type AdminDeviceRow, devicesForAlert } from '../_shared/admin-push-recipients.ts';

const device = (role: string | null): AdminDeviceRow => ({
  admin_id: role ?? 'gone',
  push_token: `token-${role}`,
  platform: 'ios',
  admin: role === null ? null : { role },
});
const devices = ['super_admin', 'moderator', 'support', 'analyst', null].map(device);
const reached = (roles: string[] | null) => devicesForAlert(devices, roles).map(d => d.admin_id);

Deno.test('an alert reaches only the roles it names', () => {
  assertEquals(reached(['super_admin', 'moderator']), ['super_admin', 'moderator']);
  assertEquals(reached(['support']), ['support']);
});

Deno.test('an alert without roles goes to super admins only', () => {
  assertEquals(reached(null), ['super_admin']);
  assertEquals(reached([]), []);
});
