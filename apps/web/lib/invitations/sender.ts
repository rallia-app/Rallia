import type { createServiceRoleClient } from '@/lib/supabase/server';
import type { Tables } from '@/types';

type Invitation = Pick<
  Tables<'invitation'>,
  'inviter_id' | 'role' | 'organization_id' | 'metadata'
>;

/** Whether the person who sent this invitation still holds the right to send it. */
export async function isInvitationSenderAllowed(
  admin: ReturnType<typeof createServiceRoleClient>,
  invitation: Invitation
): Promise<boolean> {
  if (!invitation.inviter_id) return false;

  const metadata = invitation.metadata;
  const orgRole =
    metadata && typeof metadata === 'object' && !Array.isArray(metadata)
      ? metadata.org_role
      : undefined;

  const { data, error } = await admin.rpc('invitation_sender_allowed', {
    p_inviter_id: invitation.inviter_id,
    p_role: invitation.role,
    p_organization_id: invitation.organization_id as string,
    p_org_role: typeof orgRole === 'string' ? orgRole : 'member',
  });

  if (error) {
    console.error('Error checking invitation sender:', error);
    return false;
  }
  return data === true;
}
