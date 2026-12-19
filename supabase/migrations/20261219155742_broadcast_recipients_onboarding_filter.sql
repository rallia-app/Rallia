-- Lets admin email segments reach players who never finished onboarding.
DROP FUNCTION IF EXISTS public.get_broadcast_recipients(uuid[], text[], text, text, text, timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone, text, text[], integer, integer);

CREATE OR REPLACE FUNCTION public.get_broadcast_recipients(p_sport_ids uuid[] DEFAULT NULL::uuid[], p_locales text[] DEFAULT NULL::text[], p_city text DEFAULT NULL::text, p_province text DEFAULT NULL::text, p_country text DEFAULT NULL::text, p_active_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_inactive_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_joined_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_joined_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_subscription text DEFAULT NULL::text, p_genders text[] DEFAULT NULL::text[], p_min_age integer DEFAULT NULL::integer, p_max_age integer DEFAULT NULL::integer, p_onboarding text DEFAULT 'completed'::text)
 RETURNS TABLE(user_id uuid, email text, first_name text, preferred_locale text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  IF p_onboarding IS NULL OR p_onboarding NOT IN ('completed', 'incomplete', 'any') THEN
    RAISE EXCEPTION 'invalid p_onboarding: %', p_onboarding USING ERRCODE = '22023';
  END IF;
  RETURN QUERY

  SELECT
    p.id                                        AS user_id,
    p.email,
    p.first_name,
    COALESCE(p.preferred_locale::text, 'en-US') AS preferred_locale
  FROM public.profile p
  LEFT JOIN public.player pl ON pl.id = p.id
  WHERE (
      (p_onboarding = 'completed' AND p.onboarding_completed = TRUE)
      OR (p_onboarding = 'incomplete' AND p.onboarding_completed IS NOT TRUE)
      OR p_onboarding = 'any'
    )
    -- Unfinished signups count only once they confirmed their email
    AND (
      p.onboarding_completed = TRUE
      OR EXISTS (
        SELECT 1 FROM auth.users u
        WHERE u.id = p.id AND u.email_confirmed_at IS NOT NULL
      )
    )
    AND p.email IS NOT NULL
    AND p.email_status = 'ok'
    AND NOT p.is_demo
    AND (p.account_status IS NULL OR p.account_status = 'active')
    -- Locale (multi)
    AND (p_locales IS NULL OR p.preferred_locale::text = ANY(p_locales))
    -- Location
    AND (p_city IS NULL OR pl.city ILIKE p_city)
    AND (p_province IS NULL OR pl.province ILIKE p_province)
    AND (p_country IS NULL OR pl.country ILIKE p_country)
    -- Activity window
    AND (p_active_since IS NULL OR p.last_active_at >= p_active_since)
    AND (p_inactive_before IS NULL OR p.last_active_at < p_inactive_before)
    -- Signup window
    AND (p_joined_since IS NULL OR p.created_at >= p_joined_since)
    AND (p_joined_before IS NULL OR p.created_at < p_joined_before)
    -- Demographics
    AND (p_genders IS NULL OR pl.gender::text = ANY(p_genders))
    AND (
      p_min_age IS NULL
      OR (p.birth_date IS NOT NULL
          AND p.birth_date <= (CURRENT_DATE - make_interval(years => p_min_age)))
    )
    AND (
      p_max_age IS NULL
      OR (p.birth_date IS NOT NULL
          AND p.birth_date > (CURRENT_DATE - make_interval(years => p_max_age + 1)))
    )
    -- Sport (multi, OR)
    AND (
      p_sport_ids IS NULL OR EXISTS (
        SELECT 1 FROM public.player_sport ps
        WHERE ps.player_id = p.id AND ps.sport_id = ANY(p_sport_ids)
      )
    )
    -- Subscription state
    AND (
      p_subscription IS NULL
      OR (p_subscription = 'subscribers' AND EXISTS (
            SELECT 1 FROM public.player_subscription sub
            WHERE sub.player_id = p.id AND sub.status = 'active'))
      OR (p_subscription = 'non_subscribers' AND NOT EXISTS (
            SELECT 1 FROM public.player_subscription sub
            WHERE sub.player_id = p.id AND sub.status = 'active'))
    )
    -- Consent
    AND NOT EXISTS (
      SELECT 1 FROM public.notification_preference np
      WHERE np.user_id           = p.id
        AND np.notification_type = 'admin_broadcast'
        AND np.channel           = 'email'
        AND np.enabled           = FALSE
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_broadcast_recipients(uuid[], text[], text, text, text, timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone, text, text[], integer, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_broadcast_recipients(uuid[], text[], text, text, text, timestamp with time zone, timestamp with time zone, timestamp with time zone, timestamp with time zone, text, text[], integer, integer, text) TO authenticated, service_role;
