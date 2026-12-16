-- ============================================
-- Match Organizer: nearby first-come-first-served parks are suggested
-- ============================================
-- Covers 20261216205029_match_organizer_suggest_nearby_first_come.
--
-- Two players far from every seeded facility, 10 km travel radius, free at
-- 19:00 every day. Walk-in tennis parks at 1-5 km: only the 3 nearest appear.
-- A walk-in park for another sport, one beyond the radius, and nothing else
-- must not appear. A favorited walk-in park beyond the radius still does.
-- Every walk-in option is court_state = 'first_come'.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/match_organizer_first_come_parks_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

DO $$
DECLARE
    c_lat constant float8 := 62.0;
    c_lng constant float8 := -136.0;
    v_tennis uuid;
    v_pickle uuid;
    v_org    uuid;
    v_p      uuid[];
    v_near   uuid[] := '{}';
    v_f      uuid;
    v_far    uuid;
    v_other  uuid;
    v_fav    uuid;
    v_km     int;
    v_ids    uuid[];
    v_states text[];
BEGIN
    SELECT id INTO v_tennis FROM sport WHERE name = 'tennis';
    SELECT id INTO v_pickle FROM sport WHERE name = 'pickleball';
    SELECT id INTO v_org FROM organization LIMIT 1;

    SELECT array_agg(player_id) INTO v_p FROM (
      SELECT ps.player_id FROM player_sport ps
       WHERE ps.sport_id = v_tennis AND ps.is_active
         AND NOT public.is_admin(ps.player_id)
       ORDER BY ps.player_id LIMIT 2) t;
    ASSERT array_length(v_p, 1) = 2, 'need two tennis players';

    UPDATE player SET latitude = c_lat, longitude = c_lng, max_travel_distance = 10 WHERE id = ANY(v_p);
    DELETE FROM player_favorite_facility WHERE player_id = ANY(v_p);
    DELETE FROM player_availability WHERE player_id = ANY(v_p);
    INSERT INTO player_availability (player_id, day, hour_of_day, is_active)
    SELECT p, d, 19, true
      FROM unnest(v_p) p,
           unnest(ARRAY['monday','tuesday','wednesday','thursday','friday',
                        'saturday','sunday']::day_enum[]) d;

    -- Walk-in tennis parks 1..5 km north (1 degree of latitude is ~111 km).
    FOR v_km IN 1..5 LOOP
        INSERT INTO facility (organization_id, name, slug, latitude, longitude, location, timezone,
                              is_first_come_first_serve)
        VALUES (v_org, '[TEST-FC] Park ' || v_km || ' km', 'test-fc-' || v_km || '-' || gen_random_uuid(),
                c_lat + v_km / 111.0, c_lng,
                extensions.ST_SetSRID(extensions.ST_MakePoint(c_lng, c_lat + v_km / 111.0), 4326),
                'America/Toronto', true)
        RETURNING id INTO v_f;
        INSERT INTO facility_sport (facility_id, sport_id) VALUES (v_f, v_tennis);
        v_near := v_near || v_f;
    END LOOP;

    INSERT INTO facility (organization_id, name, slug, latitude, longitude, location, timezone,
                          is_first_come_first_serve)
    VALUES (v_org, '[TEST-FC] Pickleball only', 'test-fc-pb-' || gen_random_uuid(),
            c_lat - 0.5 / 111.0, c_lng,
            extensions.ST_SetSRID(extensions.ST_MakePoint(c_lng, c_lat - 0.5 / 111.0), 4326),
            'America/Toronto', true)
    RETURNING id INTO v_other;
    INSERT INTO facility_sport (facility_id, sport_id) VALUES (v_other, v_pickle);

    INSERT INTO facility (organization_id, name, slug, latitude, longitude, location, timezone,
                          is_first_come_first_serve)
    VALUES (v_org, '[TEST-FC] Too far', 'test-fc-far-' || gen_random_uuid(),
            c_lat - 40 / 111.0, c_lng,
            extensions.ST_SetSRID(extensions.ST_MakePoint(c_lng, c_lat - 40 / 111.0), 4326),
            'America/Toronto', true)
    RETURNING id INTO v_far;
    INSERT INTO facility_sport (facility_id, sport_id) VALUES (v_far, v_tennis);

    INSERT INTO facility (organization_id, name, slug, latitude, longitude, location, timezone,
                          is_first_come_first_serve)
    VALUES (v_org, '[TEST-FC] Favorite far', 'test-fc-fav-' || gen_random_uuid(),
            c_lat + 30 / 111.0, c_lng,
            extensions.ST_SetSRID(extensions.ST_MakePoint(c_lng, c_lat + 30 / 111.0), 4326),
            'America/Toronto', true)
    RETURNING id INTO v_fav;
    INSERT INTO facility_sport (facility_id, sport_id) VALUES (v_fav, v_tennis);
    INSERT INTO player_favorite_facility (player_id, facility_id, sport_id) VALUES (v_p[1], v_fav, v_tennis);

    SELECT array_agg(DISTINCT facility_id), array_agg(DISTINCT court_state)
      INTO v_ids, v_states
      FROM public.match_organizer_options(v_p, v_tennis, 14, 500);

    ASSERT v_ids @> ARRAY[v_near[1], v_near[2], v_near[3]], 'the 3 nearest walk-in parks are suggested';
    ASSERT NOT (v_ids && ARRAY[v_near[4], v_near[5]]), 'only the 3 nearest walk-in parks, not 4 and 5 km';
    ASSERT NOT (v_ids && ARRAY[v_other]), 'a park without the sport is never suggested';
    ASSERT NOT (v_ids && ARRAY[v_far]), 'a walk-in park beyond the travel radius is not suggested';
    ASSERT v_ids @> ARRAY[v_fav], 'a favorited walk-in park is suggested even beyond the radius';
    ASSERT v_states = ARRAY['first_come'], format('walk-in options are first_come, got %s', v_states);
    ASSERT array_length(v_ids, 1) = 4, format('expected exactly 4 parks, got %s', array_length(v_ids, 1));

    RAISE NOTICE 'OK first-come parks';
END $$;

ROLLBACK;
