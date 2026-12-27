import type { AdminRole } from '@rallia/shared-hooks';
import { canOpenPage, type AdminPage } from '@/lib/admin-rbac';
import { getAdminRole } from '@/lib/supabase/check-admin';
import { createClient } from '@/lib/supabase/server';
import { redirect } from 'next/navigation';

/**
 * Server-side guard for admin pages: sends anyone whose role may not open the
 * page to /admin/dashboard. If the role lookup fails, AdminCheckError reaches
 * the error boundary instead of redirecting the admin out.
 */
export async function requireAdminPage(page: AdminPage): Promise<AdminRole> {
  const supabase = await createClient();
  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    redirect('/admin/sign-in');
  }

  const role = (await getAdminRole(user.id)) as AdminRole | null;

  if (!role || !canOpenPage(role, page)) {
    redirect('/admin/dashboard');
  }

  return role;
}
