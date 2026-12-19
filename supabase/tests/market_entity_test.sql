-- ============================================
-- Market entity: seed, derivation, sync triggers, grants
-- ============================================
-- Covers 20261214224448_market_entity.
--
--   * Montreal (live), San Francisco and San Diego (waitlist) are seeded
--   * derive_market_id maps known points to the right market, NULL outside
--   * player and match triggers read the coordinates behind their generated
--     location columns, and unrelated updates keep the market
--   * facility trigger derives from location
--   * an unknown time zone is rejected
--   * anon can read markets, authenticated cannot write them
--
-- Run against a seeded local stack:
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/market_entity_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

CREATE TEMP TABLE _pt(lat float8, lng float8, expected text) ON COMMIT DROP;
INSERT INTO _pt VALUES
  (45.57, -73.71, 'montreal'),        -- Laval
  (45.53, -73.50, 'montreal'),        -- Longueuil
  (37.76, -122.42, 'san-francisco'),  -- Mission
  (37.80, -122.27, 'san-francisco'),  -- Oakland
  (37.34, -121.89, 'san-francisco'),  -- San Jose
  (32.84, -117.27, 'san-diego'),      -- La Jolla
  (33.20, -117.38, 'san-diego'),      -- Oceanside
  (37.97, -122.53, 'san-francisco'),  -- San Rafael
  (38.10, -122.26, 'san-francisco'),  -- Vallejo
  (37.46, -122.43, 'san-francisco'),  -- Half Moon Bay
  (32.84, -116.77, 'san-diego'),      -- Alpine
  (32.58, -117.11, 'san-diego'),      -- Imperial Beach
  (38.30, -122.29, NULL),             -- Napa
  (36.97, -122.03, NULL),             -- Santa Cruz
  (33.49, -117.15, NULL),             -- Temecula
  (46.81, -71.21, NULL),              -- Quebec City
  (43.65, -79.38, NULL),              -- Toronto
  (34.05, -118.24, NULL),             -- Los Angeles
  (32.51, -117.03, NULL);             -- Tijuana

-- 1. Seed
DO $$
BEGIN
  IF (SELECT count(*) FROM public.market WHERE slug IN ('montreal', 'san-francisco', 'san-diego')) <> 3 THEN
    RAISE EXCEPTION 'FAIL 1: expected the three seeded markets';
  END IF;
  IF (SELECT status FROM public.market WHERE slug = 'montreal') <> 'live'
     OR (SELECT status FROM public.market WHERE slug = 'san-diego') <> 'waitlist' THEN
    RAISE EXCEPTION 'FAIL 1: unexpected market status';
  END IF;
  IF EXISTS (SELECT 1 FROM public.market WHERE NOT extensions.ST_Covers(boundary, center)) THEN
    RAISE EXCEPTION 'FAIL 1: a market center lies outside its boundary';
  END IF;
  RAISE NOTICE 'PASS 1: seed';
END $$;

-- 2. Derivation
DO $$
DECLARE r record; v_slug text;
BEGIN
  FOR r IN SELECT * FROM _pt LOOP
    SELECT m.slug INTO v_slug FROM public.market m
    WHERE m.id = public.derive_market_id(
      extensions.ST_SetSRID(extensions.ST_MakePoint(r.lng, r.lat), 4326)::extensions.geography);
    IF v_slug IS DISTINCT FROM r.expected THEN
      RAISE EXCEPTION 'FAIL 2: (%, %) gave %, expected %', r.lat, r.lng, v_slug, r.expected;
    END IF;
  END LOOP;
  IF public.derive_market_id(NULL) IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL 2: NULL location should give NULL';
  END IF;
  RAISE NOTICE 'PASS 2: derive_market_id';
END $$;

-- 3. Player trigger
DO $$
DECLARE v_player uuid; v_sf uuid := (SELECT id FROM public.market WHERE slug = 'san-francisco');
BEGIN
  SELECT id INTO v_player FROM public.player WHERE latitude IS NOT NULL LIMIT 1;
  IF v_player IS NULL THEN RAISE EXCEPTION 'FAIL 3: no located player fixture'; END IF;

  UPDATE public.player SET latitude = 37.76, longitude = -122.42 WHERE id = v_player;
  IF (SELECT market_id FROM public.player WHERE id = v_player) IS DISTINCT FROM v_sf THEN
    RAISE EXCEPTION 'FAIL 3: moving a player to SF did not set the SF market';
  END IF;

  UPDATE public.player SET updated_at = now() WHERE id = v_player;
  IF (SELECT market_id FROM public.player WHERE id = v_player) IS DISTINCT FROM v_sf THEN
    RAISE EXCEPTION 'FAIL 3: an unrelated update changed the market';
  END IF;

  UPDATE public.player SET latitude = 43.65, longitude = -79.38 WHERE id = v_player;
  IF (SELECT market_id FROM public.player WHERE id = v_player) IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL 3: a player outside every market should have none';
  END IF;
  RAISE NOTICE 'PASS 3: player trigger';
END $$;

-- 4. Match trigger (custom location, no facility)
DO $$
DECLARE v_match uuid; v_sd uuid := (SELECT id FROM public.market WHERE slug = 'san-diego');
BEGIN
  SELECT id INTO v_match FROM public.match LIMIT 1;
  IF v_match IS NULL THEN RAISE EXCEPTION 'FAIL 4: no match fixture'; END IF;

  UPDATE public.match
  SET location_type = 'custom', facility_id = NULL, custom_latitude = 32.84, custom_longitude = -117.27
  WHERE id = v_match;
  IF (SELECT market_id FROM public.match WHERE id = v_match) IS DISTINCT FROM v_sd THEN
    RAISE EXCEPTION 'FAIL 4: a custom San Diego location did not set the SD market';
  END IF;

  UPDATE public.match SET updated_at = now() WHERE id = v_match;
  IF (SELECT market_id FROM public.match WHERE id = v_match) IS DISTINCT FROM v_sd THEN
    RAISE EXCEPTION 'FAIL 4: an unrelated update changed the market';
  END IF;
  RAISE NOTICE 'PASS 4: match trigger';
END $$;

-- 5. Facility trigger
DO $$
DECLARE v_fac uuid; v_sd uuid := (SELECT id FROM public.market WHERE slug = 'san-diego');
BEGIN
  SELECT id INTO v_fac FROM public.facility LIMIT 1;
  UPDATE public.facility
  SET location = extensions.ST_SetSRID(extensions.ST_MakePoint(-117.16, 32.72), 4326)::extensions.geography
  WHERE id = v_fac;
  IF (SELECT market_id FROM public.facility WHERE id = v_fac) IS DISTINCT FROM v_sd THEN
    RAISE EXCEPTION 'FAIL 5: a San Diego facility did not get the SD market';
  END IF;
  RAISE NOTICE 'PASS 5: facility trigger';
END $$;

-- 6. Time zone validation
DO $$
BEGIN
  BEGIN
    UPDATE public.market SET timezone = 'Mars/Base' WHERE slug = 'montreal';
    RAISE EXCEPTION 'FAIL 6: an unknown time zone was accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;
  RAISE NOTICE 'PASS 6: time zone validation';
END $$;

-- 7. Grants
SET LOCAL ROLE anon;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.market) < 3 THEN
    RAISE EXCEPTION 'FAIL 7: anon cannot read markets';
  END IF;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
DO $$
BEGIN
  BEGIN
    UPDATE public.market SET name = 'x' WHERE slug = 'montreal';
    RAISE EXCEPTION 'FAIL 7: authenticated could update a market';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  RAISE NOTICE 'PASS 7: grants';
END $$;
RESET ROLE;

ROLLBACK;
