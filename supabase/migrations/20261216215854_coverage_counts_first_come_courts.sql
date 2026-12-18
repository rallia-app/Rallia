-- ============================================
-- Coverage check: count first-come public courts in launched markets
-- ============================================
-- check_postal_code_coverage only counted facilities with listed
-- availability (court slots, one-time availability, or a booking provider).
-- US public courts are almost all first come, first served with none of
-- those, so a US postal code could never pass.
--
-- Adds condition 4: an active, first-come, non-member facility with at
-- least one active court counts when its market is live or in beta. Markets
-- on the waitlist (San Francisco, San Diego until launch) and places outside
-- every market (the 2026-07 Canadian expansion import) keep the old rule, so
-- flipping a market's status is what opens signups there.
--
-- Body copied from 20260417000000_add_check_postal_code_coverage_rpc.sql;
-- conditions 1-3 are unchanged.
-- ============================================

CREATE OR REPLACE FUNCTION public.check_postal_code_coverage(
  p_latitude DOUBLE PRECISION,
  p_longitude DOUBLE PRECISION,
  p_radius_km DOUBLE PRECISION DEFAULT 15.0
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
STABLE
SET search_path = public, extensions, pg_catalog
AS $$
DECLARE
  v_point extensions.geography;
BEGIN
  v_point := extensions.ST_SetSRID(
    extensions.ST_MakePoint(p_longitude, p_latitude),
    4326
  )::extensions.geography;

  RETURN EXISTS (
    SELECT 1
    FROM public.facility f
    LEFT JOIN public.organization o ON o.id = f.organization_id
    LEFT JOIN public.data_provider fp ON fp.id = f.data_provider_id AND fp.is_active = TRUE
    LEFT JOIN public.data_provider op ON op.id = o.data_provider_id AND op.is_active = TRUE
    WHERE f.is_active = TRUE
      AND f.location IS NOT NULL
      AND extensions.ST_DWithin(f.location, v_point, p_radius_km * 1000)
      AND (
        -- 1. Recurring court slots
        EXISTS (
          SELECT 1
          FROM public.court c
          INNER JOIN public.court_slot cs ON cs.court_id = c.id
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
        )
        OR
        EXISTS (
          SELECT 1
          FROM public.court_slot cs
          WHERE cs.facility_id = f.id
            AND cs.court_id IS NULL
        )
        OR
        -- 2. Future one-time availability
        EXISTS (
          SELECT 1
          FROM public.court_one_time_availability ota
          WHERE ota.facility_id = f.id
            AND ota.is_available = TRUE
            AND ota.availability_date >= CURRENT_DATE
        )
        OR
        -- 3. Active booking provider, on the facility or its organization
        (
          f.external_provider_id IS NOT NULL
          AND (fp.id IS NOT NULL OR op.id IS NOT NULL)
        )
        OR
        -- 4. First-come public courts in a live or beta market
        (
          f.is_first_come_first_serve = TRUE
          AND f.membership_required = FALSE
          AND EXISTS (
            SELECT 1
            FROM public.market m
            WHERE m.id = f.market_id
              AND m.status IN ('live', 'beta')
          )
          AND EXISTS (
            SELECT 1
            FROM public.court c
            WHERE c.facility_id = f.id
              AND c.is_active = TRUE
          )
        )
      )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.check_postal_code_coverage(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION) TO anon;
GRANT EXECUTE ON FUNCTION public.check_postal_code_coverage(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION) TO authenticated;

COMMENT ON FUNCTION public.check_postal_code_coverage IS
  'Returns TRUE if coordinates are within p_radius_km of a facility with court availability, or of a first-come public court in a live or beta market. Used for pre-onboarding postal code coverage validation.';
