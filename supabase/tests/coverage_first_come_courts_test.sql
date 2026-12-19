-- ============================================
-- Coverage check counts first-come public courts in live or beta markets
-- ============================================
-- Covers 20261216215854_coverage_counts_first_come_courts.
--
--   * a first-come court in a waitlist market does not open coverage
--   * the same court opens it once the market is live, and in beta
--   * members-only and court-less facilities never count
--   * first-come courts outside every market (Sacramento) never count
--   * anon can still call the RPC (pre-onboarding)
--
-- Run against a seeded local stack (needs 20261214224448_market_entity):
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/coverage_first_come_courts_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

-- Fixture: a first-come park in San Francisco's Mission with one court.
INSERT INTO public.facility (id, organization_id, name, slug, latitude, longitude, location,
                             is_first_come_first_serve, membership_required, is_active)
SELECT 'c0000000-0000-4000-8000-000000000001', o.id, 'Test Mission Park', 'test-mission-park-coverage',
       37.7596, -122.4269,
       extensions.ST_SetSRID(extensions.ST_MakePoint(-122.4269, 37.7596), 4326)::extensions.geography,
       TRUE, FALSE, TRUE
FROM public.organization o
ORDER BY o.id
LIMIT 1;

INSERT INTO public.court (id, facility_id, name, court_number, is_active)
VALUES ('c0000000-0000-4000-8000-000000000002', 'c0000000-0000-4000-8000-000000000001', 'Court 1', 1, TRUE);

-- Isolate the fixture from real San Francisco courts (rolled back below).
UPDATE public.facility SET is_active = FALSE
WHERE market_id = (SELECT id FROM public.market WHERE slug = 'san-francisco')
  AND id <> 'c0000000-0000-4000-8000-000000000001';

-- 0. Fixture lands in the SF market, which starts on the waitlist
DO $$
BEGIN
  IF (SELECT m.slug FROM public.facility f JOIN public.market m ON m.id = f.market_id
      WHERE f.id = 'c0000000-0000-4000-8000-000000000001') IS DISTINCT FROM 'san-francisco' THEN
    RAISE EXCEPTION 'FAIL 0: fixture facility is not in the san-francisco market';
  END IF;
  UPDATE public.market SET status = 'waitlist' WHERE slug = 'san-francisco';
  RAISE NOTICE 'PASS 0: fixture';
END $$;

-- 1. Waitlist market: no coverage
DO $$
BEGIN
  IF public.check_postal_code_coverage(37.7599, -122.4148, 15) THEN
    RAISE EXCEPTION 'FAIL 1: a waitlist market opened coverage';
  END IF;
  RAISE NOTICE 'PASS 1: waitlist market stays closed';
END $$;

-- 2. Live and beta markets: coverage
DO $$
BEGIN
  UPDATE public.market SET status = 'live' WHERE slug = 'san-francisco';
  IF NOT public.check_postal_code_coverage(37.7599, -122.4148, 15) THEN
    RAISE EXCEPTION 'FAIL 2: a live market with a first-come court is not covered';
  END IF;
  UPDATE public.market SET status = 'beta' WHERE slug = 'san-francisco';
  IF NOT public.check_postal_code_coverage(37.7599, -122.4148, 15) THEN
    RAISE EXCEPTION 'FAIL 2: a beta market with a first-come court is not covered';
  END IF;
  IF public.check_postal_code_coverage(37.7599, -122.4148, 0.5) THEN
    RAISE EXCEPTION 'FAIL 2: radius is ignored';
  END IF;
  RAISE NOTICE 'PASS 2: live and beta markets open coverage';
END $$;

-- 3. Members-only and court-less facilities never count
DO $$
BEGIN
  UPDATE public.facility SET membership_required = TRUE
  WHERE id = 'c0000000-0000-4000-8000-000000000001';
  IF public.check_postal_code_coverage(37.7599, -122.4148, 15) THEN
    RAISE EXCEPTION 'FAIL 3: a members-only facility opened coverage';
  END IF;
  UPDATE public.facility SET membership_required = FALSE
  WHERE id = 'c0000000-0000-4000-8000-000000000001';
  UPDATE public.court SET is_active = FALSE WHERE id = 'c0000000-0000-4000-8000-000000000002';
  IF public.check_postal_code_coverage(37.7599, -122.4148, 15) THEN
    RAISE EXCEPTION 'FAIL 3: a facility without active courts opened coverage';
  END IF;
  UPDATE public.court SET is_active = TRUE WHERE id = 'c0000000-0000-4000-8000-000000000002';
  RAISE NOTICE 'PASS 3: members-only and court-less facilities never count';
END $$;

-- 4. First-come courts outside every market never count
DO $$
BEGIN
  INSERT INTO public.facility (id, organization_id, name, slug, latitude, longitude, location,
                               is_first_come_first_serve, membership_required, is_active)
  SELECT 'c0000000-0000-4000-8000-000000000003', o.id, 'Test Sacramento Park', 'test-sacramento-park-coverage',
         38.5816, -121.4944,
         extensions.ST_SetSRID(extensions.ST_MakePoint(-121.4944, 38.5816), 4326)::extensions.geography,
         TRUE, FALSE, TRUE
  FROM public.organization o
  ORDER BY o.id
  LIMIT 1;
  INSERT INTO public.court (facility_id, name, court_number, is_active)
  VALUES ('c0000000-0000-4000-8000-000000000003', 'Court 1', 1, TRUE);
  IF (SELECT market_id FROM public.facility WHERE id = 'c0000000-0000-4000-8000-000000000003') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL 4: Sacramento fixture landed in a market';
  END IF;
  IF public.check_postal_code_coverage(38.5816, -121.4944, 15) THEN
    RAISE EXCEPTION 'FAIL 4: first-come courts outside every market opened coverage';
  END IF;
  RAISE NOTICE 'PASS 4: courts outside every market never count';
END $$;

-- 5. anon can still call it
DO $$
BEGIN
  IF NOT has_function_privilege('anon',
       'public.check_postal_code_coverage(double precision, double precision, double precision)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL 5: anon lost EXECUTE';
  END IF;
  RAISE NOTICE 'PASS 5: anon keeps EXECUTE';
END $$;

ROLLBACK;
