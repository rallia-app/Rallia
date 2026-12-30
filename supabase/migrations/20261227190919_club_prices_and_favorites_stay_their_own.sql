-- A club's prices and closed times stay on its own courts, and the court search keeps favourites private.
CREATE FUNCTION private.club_owns_place(p_organization_id uuid, p_facility_id uuid, p_court_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT (p_facility_id IS NULL OR EXISTS (
            SELECT 1 FROM public.facility f WHERE f.id = p_facility_id AND f.organization_id = p_organization_id))
     AND (p_court_id IS NULL OR EXISTS (
            SELECT 1 FROM public.court c JOIN public.facility f ON f.id = c.facility_id
             WHERE c.id = p_court_id AND f.organization_id = p_organization_id
               AND (p_facility_id IS NULL OR c.facility_id = p_facility_id)))
$$;
REVOKE ALL ON FUNCTION private.club_owns_place(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.club_owns_place(uuid, uuid, uuid) TO authenticated, service_role;

ALTER POLICY pricing_rule_insert_org_staff ON public.pricing_rule TO authenticated
  WITH CHECK (EXISTS (SELECT 1 FROM public.organization_member om
             WHERE om.organization_id = pricing_rule.organization_id AND om.user_id = (SELECT auth.uid())
               AND om.left_at IS NULL AND om.role IN ('admin', 'owner'))
    AND private.club_owns_place(organization_id, facility_id, court_id));
ALTER POLICY pricing_rule_update_org_staff ON public.pricing_rule TO authenticated
  WITH CHECK (EXISTS (SELECT 1 FROM public.organization_member om
             WHERE om.organization_id = pricing_rule.organization_id AND om.user_id = (SELECT auth.uid())
               AND om.left_at IS NULL AND om.role IN ('admin', 'owner'))
    AND private.club_owns_place(organization_id, facility_id, court_id));

ALTER POLICY availability_block_insert_org_staff ON public.availability_block
  WITH CHECK (EXISTS (SELECT 1 FROM public.organization_member om
              JOIN public.facility f ON f.organization_id = om.organization_id
             WHERE f.id = availability_block.facility_id AND om.user_id = (SELECT auth.uid())
               AND om.left_at IS NULL AND om.role IN ('admin', 'owner'))
    AND (court_id IS NULL OR EXISTS (SELECT 1 FROM public.court c
                                      WHERE c.id = availability_block.court_id AND c.facility_id = availability_block.facility_id)));
ALTER POLICY availability_block_update_org_staff ON public.availability_block
  WITH CHECK (EXISTS (SELECT 1 FROM public.organization_member om
              JOIN public.facility f ON f.organization_id = om.organization_id
             WHERE f.id = availability_block.facility_id AND om.user_id = (SELECT auth.uid())
               AND om.left_at IS NULL AND om.role IN ('admin', 'owner'))
    AND (court_id IS NULL OR EXISTS (SELECT 1 FROM public.court c
                                      WHERE c.id = availability_block.court_id AND c.facility_id = availability_block.facility_id)));

CREATE OR REPLACE FUNCTION public.search_facilities_nearby(p_sport_ids uuid[], p_latitude double precision, p_longitude double precision, p_search_query text DEFAULT NULL::text, p_max_distance_km double precision DEFAULT NULL::double precision, p_facility_types text[] DEFAULT NULL::text[], p_surface_types text[] DEFAULT NULL::text[], p_court_types text[] DEFAULT NULL::text[], p_has_lighting boolean DEFAULT NULL::boolean, p_membership_required boolean DEFAULT NULL::boolean, p_has_availabilities boolean DEFAULT NULL::boolean, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_user_gender text DEFAULT NULL::text, p_player_id uuid DEFAULT NULL::uuid, p_favorites_only boolean DEFAULT NULL::boolean, p_organization_nature text DEFAULT NULL::text, p_has_open_slots boolean DEFAULT NULL::boolean, p_slot_date date DEFAULT NULL::date, p_min_hour integer DEFAULT NULL::integer, p_max_hour integer DEFAULT NULL::integer)
 RETURNS TABLE(id uuid, name character varying, city character varying, address character varying, distance_meters double precision, facility_type text, organization_nature text, data_provider_id uuid, data_provider_type text, booking_url_template text, external_provider_id text, timezone text, sport_ids uuid[], is_first_come_first_serve boolean, membership_required boolean, court_count integer, upcoming_match_count integer, latitude double precision, longitude double precision, is_favorite boolean, availability_slots jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET jit TO 'off'
AS $function$
DECLARE
  v_market UUID := public.derive_market_id(CASE WHEN p_latitude IS NOT NULL AND p_longitude IS NOT NULL THEN extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography END);
  v_blocked UUID[] := private.blocked_player_ids(auth.uid());
BEGIN
  -- Favourites are only those of the person asking.
  IF COALESCE((SELECT auth.role()), '') IN ('anon', 'authenticated')
     AND p_player_id IS DISTINCT FROM (SELECT auth.uid()) THEN
    p_player_id := NULL;
  END IF;

  RETURN QUERY
  SELECT sub.id, sub.name, sub.city, sub.address, sub.distance_meters,
         sub.facility_type, sub.organization_nature,
         sub.data_provider_id, sub.data_provider_type,
         sub.booking_url_template, sub.external_provider_id, sub.timezone,
         sub.sport_ids, sub.is_first_come_first_serve, sub.membership_required,
         sub.court_count, sub.upcoming_match_count,
         sub.latitude, sub.longitude,
         sub.is_favorite,
         COALESCE(slots.availability_slots, '[]'::jsonb) AS availability_slots
  FROM (
    SELECT
      f.id,
      f.name,
      f.city,
      f.address,
      extensions.ST_Distance(
        f.location,
        extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography
      ) AS distance_meters,
      f.facility_type::TEXT AS facility_type,
      o.nature::TEXT AS organization_nature,
      COALESCE(f.data_provider_id, o.data_provider_id) AS data_provider_id,
      COALESCE(fp.provider_type, op.provider_type) AS data_provider_type,
      COALESCE(fp.booking_url_template, op.booking_url_template) AS booking_url_template,
      f.external_provider_id,
      f.timezone,
      ARRAY(
        SELECT fs2.sport_id
        FROM facility_sport fs2
        WHERE fs2.facility_id = f.id
          AND fs2.sport_id = ANY(p_sport_ids)
      ) AS sport_ids,
      f.is_first_come_first_serve,
      f.membership_required,
      (
        SELECT COUNT(*)::INT
        FROM court c
        INNER JOIN court_sport cs ON cs.court_id = c.id
        WHERE c.facility_id = f.id
          AND c.is_active = TRUE
          AND cs.sport_id = ANY(p_sport_ids)
      ) AS court_count,
      (
        SELECT COUNT(*)::INT
        FROM match m
        WHERE m.facility_id = f.id
          AND m.sport_id = ANY(p_sport_ids)
          AND m.visibility = 'public'
          AND m.created_by <> ALL (v_blocked)
          AND m.cancelled_at IS NULL
          AND (m.match_date + m.start_time) > (NOW() AT TIME ZONE COALESCE(m.timezone, 'UTC'))
          AND (
            m.preferred_opponent_gender IS NULL
            OR p_user_gender IS NULL
            OR m.preferred_opponent_gender = p_user_gender::gender_enum
          )
      ) AS upcoming_match_count,
      f.latitude::DOUBLE PRECISION AS latitude,
      f.longitude::DOUBLE PRECISION AS longitude,
      (p_player_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM player_favorite_facility pff
        WHERE pff.facility_id = f.id
          AND pff.player_id = p_player_id
          AND pff.sport_id = ANY(p_sport_ids)
      )) AS is_favorite
    FROM facility f
    INNER JOIN facility_sport fs ON fs.facility_id = f.id
    LEFT JOIN organization o ON o.id = f.organization_id
    LEFT JOIN data_provider fp ON fp.id = f.data_provider_id
    LEFT JOIN data_provider op ON op.id = o.data_provider_id
    WHERE fs.sport_id = ANY(p_sport_ids)
      AND f.is_active = TRUE
      AND (v_market IS NULL OR f.market_id = v_market OR p_favorites_only IS TRUE)
      AND (
        p_search_query IS NULL
        OR NOT EXISTS (
          SELECT 1
          FROM unnest(string_to_array(
            btrim(regexp_replace(p_search_query, '\s+', ' ', 'g')), ' '
          )) AS word
          WHERE word <> ''
          AND NOT (
            extensions.unaccent(f.name::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(f.city::text) ILIKE '%' || extensions.unaccent(word) || '%'
            OR extensions.unaccent(COALESCE(f.address::text, '')) ILIKE '%' || extensions.unaccent(word) || '%'
          )
        )
      )
      AND (
        p_max_distance_km IS NULL
        OR extensions.ST_DWithin(
          f.location,
          extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitude, p_latitude), 4326)::extensions.geography,
          p_max_distance_km * 1000
        )
      )
      AND (
        p_facility_types IS NULL
        OR f.facility_type::TEXT = ANY(p_facility_types)
      )
      AND (
        p_surface_types IS NULL
        OR EXISTS (
          SELECT 1 FROM court c
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND c.surface_type::TEXT = ANY(p_surface_types)
        )
      )
      AND (
        p_court_types IS NULL
        OR EXISTS (
          SELECT 1 FROM court c
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND (
              ('indoor' = ANY(p_court_types) AND c.indoor = TRUE)
              OR ('outdoor' = ANY(p_court_types) AND c.indoor = FALSE)
            )
        )
      )
      AND (
        p_has_lighting IS NULL
        OR EXISTS (
          SELECT 1 FROM court c
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND c.lighting = p_has_lighting
        )
      )
      AND (
        p_membership_required IS NULL
        OR f.membership_required = p_membership_required
      )
      AND (
        p_has_availabilities IS NOT TRUE
        OR f.external_provider_id IS NOT NULL
        OR EXISTS (
          SELECT 1 FROM court_slot cs
          JOIN court c ON c.id = cs.court_id
          WHERE c.facility_id = f.id
            AND c.is_active = TRUE
            AND cs.is_available = TRUE
        )
        OR EXISTS (
          SELECT 1 FROM court_one_time_availability cota
          WHERE cota.facility_id = f.id
            AND cota.is_available = TRUE
            AND cota.availability_date >= CURRENT_DATE
        )
      )
      AND (
        p_has_open_slots IS NOT TRUE
        OR EXISTS (
          SELECT 1 FROM public.facility_availability_snapshot fas
          WHERE fas.facility_id = f.id
            AND fas.is_available = TRUE
            AND fas.slot_start > now()
            AND fas.sport_id = ANY(p_sport_ids)
        )
      )
      -- Day + time-of-day availability filter. When any bound is set, require a
      -- matching open snapshot slot; the day and hour are read in the facility's
      -- local timezone so they line up with what the card displays.
      AND (
        (p_slot_date IS NULL AND p_min_hour IS NULL AND p_max_hour IS NULL)
        OR EXISTS (
          SELECT 1 FROM public.facility_availability_snapshot fas
          WHERE fas.facility_id = f.id
            AND fas.is_available = TRUE
            AND fas.slot_start > now()
            AND fas.sport_id = ANY(p_sport_ids)
            AND (
              p_slot_date IS NULL
              OR (fas.slot_start AT TIME ZONE COALESCE(f.timezone, 'UTC'))::date = p_slot_date
            )
            AND (
              p_min_hour IS NULL
              OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(f.timezone, 'UTC'))) >= p_min_hour
            )
            AND (
              p_max_hour IS NULL
              OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(f.timezone, 'UTC'))) <= p_max_hour
            )
        )
      )
      AND (
        p_favorites_only IS NOT TRUE
        OR (p_player_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM player_favorite_facility pff
          WHERE pff.facility_id = f.id
            AND pff.player_id = p_player_id
            AND pff.sport_id = ANY(p_sport_ids)
        ))
      )
      AND (
        p_organization_nature IS NULL
        OR o.nature::TEXT = p_organization_nature
      )
    GROUP BY f.id, f.name, f.city, f.address, f.location, f.facility_type,
             f.data_provider_id, f.external_provider_id, f.timezone,
             f.is_first_come_first_serve, f.membership_required,
             f.latitude, f.longitude,
             o.nature, o.data_provider_id,
             fp.provider_type, op.provider_type,
             fp.booking_url_template, op.booking_url_template
  ) sub
  -- Inline availability slots from the snapshot. Runs only for paginated
  -- rows (after LIMIT/OFFSET). Uses idx_fas_facility_sport_window for the
  -- (facility_id, sport_id, slot_start) lookup. When a day/time filter is
  -- active the slots are scoped to the same window so the card shows the
  -- matching openings rather than the whole snapshot week.
  LEFT JOIN LATERAL (
    SELECT jsonb_agg(
      jsonb_build_object(
        'external_court_id', fas.external_court_id,
        'slot_start',        fas.slot_start,
        'slot_end',          fas.slot_end,
        'external_slot_id',  fas.external_slot_id,
        'court_name',        fas.court_name,
        'court_number',      fas.court_number,
        'price_cents',       fas.price_cents,
        'currency',          fas.currency,
        'source',            fas.source,
        'sport_id',          fas.sport_id,
        'booking_url',       fas.booking_url
      )
      ORDER BY fas.slot_start, fas.external_court_id
    ) AS availability_slots
    FROM public.facility_availability_snapshot fas
    WHERE fas.facility_id = sub.id
      AND fas.is_available = TRUE
      AND fas.slot_start > now()
      AND fas.sport_id = ANY(p_sport_ids)
      AND (
        p_slot_date IS NULL
        OR (fas.slot_start AT TIME ZONE COALESCE(sub.timezone, 'UTC'))::date = p_slot_date
      )
      AND (
        p_min_hour IS NULL
        OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(sub.timezone, 'UTC'))) >= p_min_hour
      )
      AND (
        p_max_hour IS NULL
        OR EXTRACT(HOUR FROM (fas.slot_start AT TIME ZONE COALESCE(sub.timezone, 'UTC'))) <= p_max_hour
      )
  ) slots ON TRUE
  ORDER BY sub.distance_meters ASC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;
