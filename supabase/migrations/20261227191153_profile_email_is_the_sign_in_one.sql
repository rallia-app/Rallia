-- The address on a profile is the one used to sign in.
CREATE FUNCTION private.my_sign_in_email()
RETURNS text
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$ SELECT u.email::text FROM auth.users u WHERE u.id = (SELECT auth.uid()) $$;
REVOKE ALL ON FUNCTION private.my_sign_in_email() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.my_sign_in_email() TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.guard_profile_server_columns()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.referred_by := NULL;
    NEW.referral_code := NULL;
    NEW.is_house_organizer := false;
    NEW.account_status := 'active';
    NEW.email_verified := false;
    NEW.email_status := 'ok';
    NEW.created_at := now();
    NEW.email := private.my_sign_in_email();
  ELSE
    NEW.referred_by := OLD.referred_by;
    NEW.referral_code := OLD.referral_code;
    NEW.is_house_organizer := OLD.is_house_organizer;
    NEW.account_status := OLD.account_status;
    NEW.email_verified := OLD.email_verified;
    NEW.email_status := OLD.email_status;
    NEW.created_at := OLD.created_at;
    IF NEW.email IS DISTINCT FROM OLD.email THEN
      NEW.email := COALESCE(private.my_sign_in_email(), OLD.email);
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;
