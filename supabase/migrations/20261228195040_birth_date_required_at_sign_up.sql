-- Sign-up cannot be finished without a birth date. The login and an empty profile
-- exist before it is asked, so only the end of sign-up is refused, never the login.
-- Body from 20261227023045, plus the birth date.
CREATE OR REPLACE FUNCTION public.complete_onboarding(p_player_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_caller uuid := auth.uid();
  v_target uuid := coalesce(p_player_id, auth.uid());
  v_gaps   text[];
begin
  if v_target is null then
    raise exception 'complete_onboarding: no player' using errcode = '42501';
  end if;

  -- Only the player themselves or the service role (web API routes) may
  -- complete. Admins read gaps; they do not complete on a player's behalf.
  if v_target is distinct from v_caller
     and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'complete_onboarding: not allowed' using errcode = '42501';
  end if;

  v_gaps := public.get_onboarding_gaps(v_target);

  -- Asked at sign-up only: get_onboarding_gaps() also runs for players who joined before.
  if not exists (select 1 from public.profile where id = v_target and btrim(first_name) <> '') then
    v_gaps := array_append(v_gaps, 'name');
  end if;
  if not exists (select 1 from public.player where id = v_target and gender is not null) then
    v_gaps := array_append(v_gaps, 'gender');
  end if;
  -- Accounts already finished are never asked again.
  if exists (select 1 from public.profile
              where id = v_target and birth_date is null and onboarding_completed is distinct from true) then
    v_gaps := array_append(v_gaps, 'birth_date');
  end if;
  -- The website's join and booking pages do not ask for hours.
  if v_target = v_caller
     and not exists (select 1 from public.player_availability where player_id = v_target and is_active) then
    v_gaps := array_append(v_gaps, 'availability');
  end if;

  if cardinality(v_gaps) > 0 then
    return jsonb_build_object('ok', false, 'missing', to_jsonb(v_gaps));
  end if;

  update public.profile
     set onboarding_completed = true
   where id = v_target
     and onboarding_completed is distinct from true;

  return jsonb_build_object('ok', true);
end;
$function$;

-- The same rule for a direct write of the flag. Server code is not concerned.
CREATE FUNCTION public.require_birth_date_at_sign_up()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF private.is_client_write() AND (TG_OP = 'INSERT' OR OLD.onboarding_completed IS DISTINCT FROM true) THEN
    RAISE EXCEPTION 'BIRTH_DATE_REQUIRED' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.require_birth_date_at_sign_up() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER require_birth_date_at_sign_up BEFORE INSERT OR UPDATE ON public.profile
  FOR EACH ROW WHEN (NEW.onboarding_completed IS TRUE AND NEW.birth_date IS NULL)
  EXECUTE FUNCTION public.require_birth_date_at_sign_up();
