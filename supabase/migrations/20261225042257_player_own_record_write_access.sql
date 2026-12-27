-- Players edit their own row and profile, except what Rallia decides about them.
-- Protected columns silently keep their value: installed apps send whole forms.
CREATE FUNCTION public.guard_player_server_columns()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.is_certified_organizer := false;
    NEW.certified_organizer_at := NULL;
    NEW.certified_organizer_by := NULL;
    NEW.certified_organizer_notes := NULL;
    NEW.reputation_score := 0;
  ELSE
    NEW.is_certified_organizer := OLD.is_certified_organizer;
    NEW.certified_organizer_at := OLD.certified_organizer_at;
    NEW.certified_organizer_by := OLD.certified_organizer_by;
    NEW.certified_organizer_notes := OLD.certified_organizer_notes;
    NEW.reputation_score := OLD.reputation_score;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_player_server_columns() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_player_server_columns BEFORE INSERT OR UPDATE ON public.player
  FOR EACH ROW EXECUTE FUNCTION public.guard_player_server_columns();

CREATE FUNCTION public.guard_profile_server_columns()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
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
  ELSE
    NEW.referred_by := OLD.referred_by;
    NEW.referral_code := OLD.referral_code;
    NEW.is_house_organizer := OLD.is_house_organizer;
    NEW.account_status := OLD.account_status;
    NEW.email_verified := OLD.email_verified;
    NEW.email_status := OLD.email_status;
    NEW.created_at := OLD.created_at;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_profile_server_columns() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_profile_server_columns BEFORE INSERT OR UPDATE ON public.profile
  FOR EACH ROW EXECUTE FUNCTION public.guard_profile_server_columns();
