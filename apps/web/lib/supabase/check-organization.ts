import { createClient } from '@/lib/supabase/server';
import type { Enums } from '@/types';

/**
 * Check if a user is linked to at least one active organization
 * @param userId - The user's profile ID (auth.users.id)
 * @returns true if user has at least one organization, false otherwise
 */
export async function hasOrganizationMembership(userId: string): Promise<boolean> {
  const supabase = await createClient();

  const { data, error } = await supabase
    .from('organization_member')
    .select('id')
    .eq('user_id', userId)
    .is('left_at', null) // Only count active memberships
    .limit(1);

  if (error) {
    console.error('Error checking organization membership:', error);
    // Default to false on error, will redirect to onboarding
    return false;
  }

  return (data?.length ?? 0) > 0;
}

/** The role someone holds in a club today, or null when they left or never joined. */
export async function getClubRole(
  supabase: Awaited<ReturnType<typeof createClient>>,
  organizationId: string,
  userId: string
): Promise<Enums<'member_role'> | null> {
  const { data } = await supabase
    .from('organization_member')
    .select('role')
    .eq('organization_id', organizationId)
    .eq('user_id', userId)
    .is('left_at', null)
    .maybeSingle();

  return data?.role ?? null;
}

const PROGRAM_STAFF: Enums<'member_role'>[] = ['owner', 'admin', 'staff'];

/** People sign themselves up; signing up someone else is for the club's team. */
export async function maySignUpPlayer(
  supabase: Awaited<ReturnType<typeof createClient>>,
  organizationId: string,
  userId: string,
  playerId: string
): Promise<boolean> {
  if (playerId === userId) return true;
  const role = await getClubRole(supabase, organizationId, userId);
  return !!role && PROGRAM_STAFF.includes(role);
}
