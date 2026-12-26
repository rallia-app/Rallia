import { readdirSync, readFileSync } from 'fs';
import { join } from 'path';

import { ADMIN_RIGHTS, adminCan, protectedAccounts } from './adminRights';

const MIGRATIONS = join(__dirname, '../../../supabase/migrations');

describe('admin rights', () => {
  it('matches the list in the database', () => {
    const latest = readdirSync(MIGRATIONS)
      .filter(f => f.endsWith('.sql'))
      .sort()
      .map(f => readFileSync(join(MIGRATIONS, f), 'utf8'))
      .filter(sql => sql.includes('INSERT INTO private.admin_right '))
      .pop();
    const block = latest?.split('INSERT INTO private.admin_right ')[1].split(';')[0] ?? '';
    const inDatabase = Object.fromEntries(
      [...block.matchAll(/\('([a-z_.]+)',\s*'\{([a-z_,]+)\}'\)/g)].map(m => [m[1], m[2].split(',')])
    );
    expect(inDatabase).toEqual(ADMIN_RIGHTS);
  });

  it('gives a super admin every right and nobody without a role any', () => {
    for (const right of Object.keys(ADMIN_RIGHTS) as (keyof typeof ADMIN_RIGHTS)[]) {
      expect(adminCan('super_admin', right)).toBe(true);
      expect(adminCan(null, right)).toBe(false);
      expect(adminCan('player', right)).toBe(false);
    }
  });

  it('protects admins from moderators, and everyone from themselves', () => {
    const targets = ['player', 'moderator', 'super', 'other-super'];
    const admins = ['moderator', 'super', 'other-super'];
    expect(protectedAccounts({ id: 'moderator', role: 'moderator' }, targets, admins)).toEqual([
      'moderator',
      'super',
      'other-super',
    ]);
    expect(protectedAccounts({ id: 'super', role: 'super_admin' }, targets, admins)).toEqual([
      'super',
    ]);
  });
});
