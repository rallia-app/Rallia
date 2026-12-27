-- Admins, invitations, club teams, club bookings and club payment accounts are
-- written by the server or by someone who holds the right.

-- True when the statement comes straight from an app or a browser, not from the
-- server or from inside one of our SECURITY DEFINER functions.
CREATE FUNCTION private.is_client_write()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$ SELECT current_user IN ('anon', 'authenticated') $$;
REVOKE ALL ON FUNCTION private.is_client_write() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_client_write() TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Admins
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.is_super_admin()
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.admin WHERE id = (SELECT auth.uid()) AND role = 'super_admin');
$$;
REVOKE ALL ON FUNCTION private.is_super_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_super_admin() TO authenticated, service_role;

ALTER POLICY "Admins can insert admin records" ON public.admin WITH CHECK ((SELECT private.is_super_admin()));
ALTER POLICY "Admins can update admin records" ON public.admin
  USING ((SELECT private.is_super_admin())) WITH CHECK ((SELECT private.is_super_admin()));
ALTER POLICY "Admins can delete admin records" ON public.admin USING ((SELECT private.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Club roles
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.club_role(p_organization_id uuid)
RETURNS public.member_role
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT role FROM public.organization_member
   WHERE organization_id = p_organization_id AND user_id = (SELECT auth.uid()) AND left_at IS NULL
   ORDER BY role = 'owner' DESC, role = 'admin' DESC
   LIMIT 1;
$$;
REVOKE ALL ON FUNCTION private.club_role(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.club_role(uuid) TO authenticated, service_role;

-- An owner manages everyone but owners; an admin manages managers, staff and members.
CREATE FUNCTION private.can_manage_club_role(p_organization_id uuid, p_role public.member_role)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$
  SELECT COALESCE(CASE private.club_role(p_organization_id)
    WHEN 'owner' THEN p_role <> 'owner'
    WHEN 'admin' THEN p_role IN ('manager', 'staff', 'member')
  END, false);
$$;
REVOKE ALL ON FUNCTION private.can_manage_club_role(uuid, public.member_role) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.can_manage_club_role(uuid, public.member_role) TO authenticated, service_role;

-- The person who just created a club may enter it while it has no member yet.
CREATE FUNCTION private.is_founding_club(p_organization_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.organization o WHERE o.id = p_organization_id AND o.owner_id = (SELECT auth.uid()))
     AND NOT EXISTS (SELECT 1 FROM public.organization_member m WHERE m.organization_id = p_organization_id);
$$;
REVOKE ALL ON FUNCTION private.is_founding_club(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.is_founding_club(uuid) TO authenticated, service_role;

ALTER POLICY "Org admins or self can insert membership" ON public.organization_member
  WITH CHECK (user_id = (SELECT auth.uid()) AND left_at IS NULL AND private.is_founding_club(organization_id));
ALTER POLICY "Org admins or self can delete membership" ON public.organization_member
  USING (user_id = (SELECT auth.uid()) OR private.can_manage_club_role(organization_id, role));

CREATE FUNCTION public.guard_organization_member()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;

  -- Only the role, the permissions and leaving can change, and never after leaving.
  IF (to_jsonb(NEW) - '{role,permissions,left_at}'::text[]) IS DISTINCT FROM (to_jsonb(OLD) - '{role,permissions,left_at}'::text[])
     OR OLD.left_at IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  IF OLD.user_id = (SELECT auth.uid()) THEN
    IF NEW.role IS DISTINCT FROM OLD.role OR NEW.permissions IS DISTINCT FROM OLD.permissions THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
  ELSIF NOT private.can_manage_club_role(OLD.organization_id, OLD.role)
     OR NOT private.can_manage_club_role(OLD.organization_id, NEW.role) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_organization_member() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_organization_member BEFORE UPDATE ON public.organization_member
  FOR EACH ROW EXECUTE FUNCTION public.guard_organization_member();

ALTER POLICY "Authenticated users can create organizations" ON public.organization
  WITH CHECK (owner_id = (SELECT auth.uid()) OR (SELECT public.is_admin()));

CREATE FUNCTION public.guard_organization_owner()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write() AND NEW.owner_id IS DISTINCT FROM OLD.owner_id THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_organization_owner() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_organization_owner BEFORE UPDATE ON public.organization
  FOR EACH ROW EXECUTE FUNCTION public.guard_organization_owner();

-- ---------------------------------------------------------------------------
-- Invitations: every row sends an e-mail in Rallia's name
-- ---------------------------------------------------------------------------
-- A role held by the inviter, checked again when the invitation is accepted.
CREATE FUNCTION public.invitation_sender_allowed(
  p_inviter_id uuid, p_role public.app_role_enum, p_organization_id uuid, p_org_role text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.admin WHERE id = p_inviter_id AND role = 'super_admin')
      OR (p_role = 'organization_member' AND EXISTS (
            SELECT 1 FROM public.organization_member m
             WHERE m.organization_id = p_organization_id AND m.user_id = p_inviter_id AND m.left_at IS NULL
               AND ((m.role = 'owner' AND p_org_role IN ('admin', 'manager', 'staff', 'member'))
                 OR (m.role = 'admin' AND p_org_role IN ('manager', 'staff', 'member')))));
$$;
REVOKE ALL ON FUNCTION public.invitation_sender_allowed(uuid, public.app_role_enum, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.invitation_sender_allowed(uuid, public.app_role_enum, uuid, text) TO service_role;

CREATE FUNCTION private.may_send_invitation(p_role public.app_role_enum, p_organization_id uuid, p_org_role text)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$ SELECT public.invitation_sender_allowed((SELECT auth.uid()), p_role, p_organization_id, p_org_role) $$;
REVOKE ALL ON FUNCTION private.may_send_invitation(public.app_role_enum, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.may_send_invitation(public.app_role_enum, uuid, text) TO authenticated, service_role;

ALTER POLICY "Users can create invitations" ON public.invitation
  WITH CHECK (inviter_id = (SELECT auth.uid())
    AND status = 'pending' AND accepted_at IS NULL AND invited_user_id IS NULL
    AND (admin_role IS NULL OR role = 'admin')
    AND private.may_send_invitation(role, organization_id, metadata ->> 'org_role'));

CREATE FUNCTION public.guard_invitation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO ''
AS $$
DECLARE
  c_daily_limit constant integer := 50;
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NOT private.is_super_admin() THEN
      PERFORM pg_advisory_xact_lock(hashtextextended('invitation:' || NEW.inviter_id::text, 0));
      IF (SELECT count(*) FROM public.invitation i
           WHERE i.inviter_id = NEW.inviter_id AND i.created_at > now() - interval '24 hours') >= c_daily_limit THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITATION_LIMIT_REACHED';
      END IF;
    END IF;
    NEW.created_at := now();
    RETURN NEW;
  END IF;

  -- A sent invitation can only be cancelled.
  IF (to_jsonb(NEW) - '{status,revoked_at,revoked_by,revoke_reason,updated_at}'::text[])
       IS DISTINCT FROM (to_jsonb(OLD) - '{status,revoked_at,revoked_by,revoke_reason,updated_at}'::text[])
     OR (NEW.status IS DISTINCT FROM OLD.status AND NEW.status <> 'cancelled') THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_invitation() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_invitation BEFORE INSERT OR UPDATE ON public.invitation
  FOR EACH ROW EXECUTE FUNCTION public.guard_invitation();

-- A deleted invitation would free a place under the daily limit.
ALTER POLICY "Inviter or admin can delete invitations" ON public.invitation USING ((SELECT private.is_super_admin()));

-- ---------------------------------------------------------------------------
-- Club bookings: players book through the server, club staff keep their access
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS booking_insert_own ON public.booking;
DROP POLICY IF EXISTS booking_update_own ON public.booking;

-- ---------------------------------------------------------------------------
-- Club payment account: written by the server after asking Stripe
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS org_stripe_insert_org_owner ON public.organization_stripe_account;
DROP POLICY IF EXISTS org_stripe_update_org_owner ON public.organization_stripe_account;
ALTER POLICY org_stripe_select_org_members ON public.organization_stripe_account
  USING (EXISTS (SELECT 1 FROM public.organization_member om
                  WHERE om.organization_id = organization_stripe_account.organization_id
                    AND om.user_id = (SELECT auth.uid()) AND om.left_at IS NULL));
