-- ============================================================================
-- Migration: market entity
-- Description:
--   Introduces public.market, one row per city Rallia operates in or is
--   preparing (Montreal live, San Francisco and San Diego on the waitlist),
--   holding the per-city facts that are hardcoded today: time zone, currency,
--   distance unit, default locale, map center and boundary.
--
--   Adds a nullable market_id to player, facility, match, network,
--   tournaments and leagues, kept in sync by triggers and backfilled here.
--   Nothing reads market_id yet: this migration changes no behavior.
--
--   Discovery stays distance-based. market_id groups records (leaderboards,
--   communities, analytics) and gates launches. NULL = outside every market.
-- ============================================================================

-- 1. Enums -------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'market_status_enum') THEN
    CREATE TYPE public.market_status_enum AS ENUM ('waitlist', 'beta', 'live');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'distance_unit_enum') THEN
    CREATE TYPE public.distance_unit_enum AS ENUM ('km', 'mi');
  END IF;
END $$;

-- 2. Table ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.market (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  slug           TEXT NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  name           TEXT NOT NULL,
  country        public.country_enum NOT NULL,
  timezone       TEXT NOT NULL,
  currency       TEXT NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
  default_locale public.locale_enum NOT NULL,
  distance_unit  public.distance_unit_enum NOT NULL,
  status         public.market_status_enum NOT NULL DEFAULT 'waitlist',
  center         extensions.geography(Point, 4326) NOT NULL,
  boundary       extensions.geography(MultiPolygon, 4326) NOT NULL,
  launched_at    TIMESTAMPTZ,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_market_boundary ON public.market USING gist (boundary);

COMMENT ON TABLE public.market IS
  'A city Rallia operates in or prepares. Source of truth for per-city time zone, currency, distance unit, default locale, map center and boundary.';
COMMENT ON COLUMN public.market.boundary IS
  'Area whose players, facilities and games belong to this market. Boundaries must not overlap; derive_market_id breaks ties by distance to center.';
COMMENT ON COLUMN public.market.status IS
  'waitlist = signups collected, app not open; beta = open to invited players; live = open to all.';

-- Validate IANA names at write time (CHECK cannot read the catalog).
CREATE OR REPLACE FUNCTION public.market_validate()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public, pg_catalog
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = NEW.timezone) THEN
    RAISE EXCEPTION 'Unknown time zone: %', NEW.timezone USING ERRCODE = 'check_violation';
  END IF;
  IF TG_OP = 'UPDATE' THEN
    NEW.updated_at := now();
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS market_validate ON public.market;
CREATE TRIGGER market_validate
  BEFORE INSERT OR UPDATE ON public.market
  FOR EACH ROW EXECUTE FUNCTION public.market_validate();

-- 3. Grants + RLS (public reference data, written only server-side) ------------
REVOKE ALL ON public.market FROM anon, authenticated;
GRANT SELECT ON public.market TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.market TO service_role;

ALTER TABLE public.market ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Anyone can view markets" ON public.market;
CREATE POLICY "Anyone can view markets" ON public.market
  FOR SELECT TO anon, authenticated
  USING (true);

-- 4. Seed ----------------------------------------------------------------------
-- Montreal: the GMA zones (montreal_borough) widened by 15 km so the outer
-- suburbs count. SF: the Bay Area core (SF, Marin to Novato, East Bay to
-- Vallejo and Antioch, Peninsula, South Bay). SD: the county's urban area
-- from Oceanside to the border, east to Alpine. Outlines are generous on
-- purpose: matching uses each player's travel distance, not the market.
INSERT INTO public.market
  (slug, name, country, timezone, currency, default_locale, distance_unit,
   status, center, boundary)
SELECT
  'montreal', 'Montréal', 'Canada', 'America/Toronto', 'CAD', 'fr-CA', 'km',
  'live',
  extensions.ST_SetSRID(extensions.ST_MakePoint(-73.5673, 45.5017), 4326)::extensions.geography,
  extensions.ST_Multi(
    extensions.ST_Buffer(extensions.ST_Union(b.geom)::extensions.geography, 15000)::extensions.geometry
  )::extensions.geography
FROM public.montreal_borough b
HAVING count(*) > 0
ON CONFLICT (slug) DO NOTHING;

INSERT INTO public.market
  (slug, name, country, timezone, currency, default_locale, distance_unit,
   status, center, boundary)
VALUES
  ('san-francisco', 'San Francisco', 'United States', 'America/Los_Angeles', 'USD', 'en-US', 'mi',
   'waitlist',
   extensions.ST_SetSRID(extensions.ST_MakePoint(-122.4194, 37.7749), 4326)::extensions.geography,
   extensions.ST_GeomFromText(
     'MULTIPOLYGON(((-122.62 38.15, -122.15 38.15, -121.70 38.05, -121.70 37.20, -122.05 37.20, '
     || '-122.30 37.35, -122.45 37.40, -122.55 37.55, -122.58 37.78, -122.70 37.95, -122.62 38.15)))', 4326
   )::extensions.geography),
  ('san-diego', 'San Diego', 'United States', 'America/Los_Angeles', 'USD', 'en-US', 'mi',
   'waitlist',
   extensions.ST_SetSRID(extensions.ST_MakePoint(-117.1611, 32.7157), 4326)::extensions.geography,
   extensions.ST_GeomFromText(
     'MULTIPOLYGON(((-117.45 33.30, -117.05 33.30, -116.70 33.05, -116.70 32.70, -116.95 32.57, '
     || '-117.13 32.535, -117.30 32.65, -117.32 32.90, -117.45 33.15, -117.45 33.30)))', 4326
   )::extensions.geography)
ON CONFLICT (slug) DO NOTHING;

-- 5. Derivation ----------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.derive_market_id(p_location extensions.geography)
RETURNS UUID
LANGUAGE sql
STABLE
SET search_path = public, extensions, pg_catalog
AS $$
  SELECT m.id
  FROM public.market m
  WHERE p_location IS NOT NULL
    AND extensions.ST_Covers(m.boundary, p_location)
  ORDER BY extensions.ST_Distance(m.center, p_location)
  LIMIT 1;
$$;

COMMENT ON FUNCTION public.derive_market_id(extensions.geography) IS
  'The market whose boundary covers the location, nearest center first; NULL when outside every market.';

GRANT EXECUTE ON FUNCTION public.derive_market_id(extensions.geography) TO anon, authenticated, service_role;

-- 6. Columns -------------------------------------------------------------------
ALTER TABLE public.player      ADD COLUMN IF NOT EXISTS market_id UUID REFERENCES public.market(id) ON DELETE SET NULL;
ALTER TABLE public.facility    ADD COLUMN IF NOT EXISTS market_id UUID REFERENCES public.market(id) ON DELETE SET NULL;
ALTER TABLE public.match       ADD COLUMN IF NOT EXISTS market_id UUID REFERENCES public.market(id) ON DELETE SET NULL;
ALTER TABLE public.network     ADD COLUMN IF NOT EXISTS market_id UUID REFERENCES public.market(id) ON DELETE SET NULL;
ALTER TABLE public.tournaments ADD COLUMN IF NOT EXISTS market_id UUID REFERENCES public.market(id) ON DELETE SET NULL;
ALTER TABLE public.leagues     ADD COLUMN IF NOT EXISTS market_id UUID REFERENCES public.market(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_player_market_id ON public.player (market_id);
CREATE INDEX IF NOT EXISTS idx_match_market_id  ON public.match (market_id);

COMMENT ON COLUMN public.player.market_id IS 'Derived from location by trigger; NULL outside every market.';
COMMENT ON COLUMN public.facility.market_id IS 'Derived from location by trigger; NULL outside every market.';
COMMENT ON COLUMN public.match.market_id IS 'Facility market, else the game location, else the host''s market; fixed when the host moves.';
COMMENT ON COLUMN public.network.market_id IS 'Montreal when the network has a GMA zone, else the creator''s market at creation.';
COMMENT ON COLUMN public.tournaments.market_id IS 'Facility market, else the venue coordinates, else the organizer''s market.';
COMMENT ON COLUMN public.leagues.market_id IS 'Facility market, else the organizer''s market.';

-- 7. Sync triggers -------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_market_id_from_location()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
BEGIN
  NEW.market_id := public.derive_market_id(NEW.location);
  RETURN NEW;
END;
$$;

-- player.location and match.location are generated columns, still NULL in a
-- BEFORE trigger: read the coordinates they are generated from instead.
CREATE OR REPLACE FUNCTION public.player_set_market_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
BEGIN
  NEW.market_id := CASE WHEN NEW.latitude IS NOT NULL AND NEW.longitude IS NOT NULL THEN
    public.derive_market_id(
      extensions.ST_SetSRID(extensions.ST_MakePoint(NEW.longitude::float8, NEW.latitude::float8), 4326)::extensions.geography)
  END;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS player_set_market_id ON public.player;
CREATE TRIGGER player_set_market_id
  BEFORE INSERT OR UPDATE OF latitude, longitude ON public.player
  FOR EACH ROW EXECUTE FUNCTION public.player_set_market_id();

DROP TRIGGER IF EXISTS facility_set_market_id ON public.facility;
CREATE TRIGGER facility_set_market_id
  BEFORE INSERT OR UPDATE OF location ON public.facility
  FOR EACH ROW EXECUTE FUNCTION public.set_market_id_from_location();

CREATE OR REPLACE FUNCTION public.match_set_market_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
BEGIN
  NEW.market_id := COALESCE(
    (SELECT f.market_id FROM public.facility f WHERE f.id = NEW.facility_id),
    CASE WHEN NEW.custom_latitude IS NOT NULL AND NEW.custom_longitude IS NOT NULL THEN
      public.derive_market_id(
        extensions.ST_SetSRID(extensions.ST_MakePoint(NEW.custom_longitude::float8, NEW.custom_latitude::float8), 4326)::extensions.geography)
    END,
    (SELECT p.market_id FROM public.player p WHERE p.id = NEW.created_by)
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS match_set_market_id ON public.match;
CREATE TRIGGER match_set_market_id
  BEFORE INSERT OR UPDATE OF facility_id, custom_latitude, custom_longitude ON public.match
  FOR EACH ROW EXECUTE FUNCTION public.match_set_market_id();

CREATE OR REPLACE FUNCTION public.network_set_market_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
BEGIN
  IF NEW.market_id IS NULL THEN
    NEW.market_id := CASE
      WHEN NEW.zone IS NOT NULL THEN (SELECT id FROM public.market WHERE slug = 'montreal')
      ELSE (SELECT p.market_id FROM public.player p WHERE p.id = NEW.created_by)
    END;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS network_set_market_id ON public.network;
CREATE TRIGGER network_set_market_id
  BEFORE INSERT ON public.network
  FOR EACH ROW EXECUTE FUNCTION public.network_set_market_id();

CREATE OR REPLACE FUNCTION public.tournaments_set_market_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
BEGIN
  NEW.market_id := COALESCE(
    (SELECT f.market_id FROM public.facility f WHERE f.id = NEW.facility_id),
    CASE WHEN NEW.latitude IS NOT NULL AND NEW.longitude IS NOT NULL THEN
      public.derive_market_id(
        extensions.ST_SetSRID(extensions.ST_MakePoint(NEW.longitude, NEW.latitude), 4326)::extensions.geography)
    END,
    (SELECT p.market_id FROM public.player p WHERE p.id = NEW.organizer_id)
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tournaments_set_market_id ON public.tournaments;
CREATE TRIGGER tournaments_set_market_id
  BEFORE INSERT OR UPDATE OF facility_id, latitude, longitude ON public.tournaments
  FOR EACH ROW EXECUTE FUNCTION public.tournaments_set_market_id();

CREATE OR REPLACE FUNCTION public.leagues_set_market_id()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_catalog
AS $$
BEGIN
  NEW.market_id := COALESCE(
    (SELECT f.market_id FROM public.facility f WHERE f.id = NEW.facility_id),
    (SELECT p.market_id FROM public.player p WHERE p.id = NEW.organizer_id)
  );
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS leagues_set_market_id ON public.leagues;
CREATE TRIGGER leagues_set_market_id
  BEFORE INSERT OR UPDATE OF facility_id ON public.leagues
  FOR EACH ROW EXECUTE FUNCTION public.leagues_set_market_id();

-- 8. Backfill ------------------------------------------------------------------
-- updated_at triggers paused so the backfill does not mark every row as edited.
ALTER TABLE public.player      DISABLE TRIGGER update_player_updated_at;
ALTER TABLE public.match       DISABLE TRIGGER update_match_updated_at;
ALTER TABLE public.tournaments DISABLE TRIGGER update_tournaments_updated_at;
ALTER TABLE public.leagues     DISABLE TRIGGER update_leagues_updated_at;

UPDATE public.player   SET market_id = public.derive_market_id(location) WHERE location IS NOT NULL;
UPDATE public.facility SET market_id = public.derive_market_id(location) WHERE location IS NOT NULL;

UPDATE public.match m
SET market_id = COALESCE(
  (SELECT f.market_id FROM public.facility f WHERE f.id = m.facility_id),
  public.derive_market_id(m.location),
  (SELECT p.market_id FROM public.player p WHERE p.id = m.created_by)
);

UPDATE public.network n
SET market_id = CASE
  WHEN n.zone IS NOT NULL THEN (SELECT id FROM public.market WHERE slug = 'montreal')
  ELSE (SELECT p.market_id FROM public.player p WHERE p.id = n.created_by)
END;

UPDATE public.tournaments t
SET market_id = COALESCE(
  (SELECT f.market_id FROM public.facility f WHERE f.id = t.facility_id),
  CASE WHEN t.latitude IS NOT NULL AND t.longitude IS NOT NULL THEN
    public.derive_market_id(
      extensions.ST_SetSRID(extensions.ST_MakePoint(t.longitude, t.latitude), 4326)::extensions.geography)
  END,
  (SELECT p.market_id FROM public.player p WHERE p.id = t.organizer_id)
);

UPDATE public.leagues l
SET market_id = COALESCE(
  (SELECT f.market_id FROM public.facility f WHERE f.id = l.facility_id),
  (SELECT p.market_id FROM public.player p WHERE p.id = l.organizer_id)
);

ALTER TABLE public.player      ENABLE TRIGGER update_player_updated_at;
ALTER TABLE public.match       ENABLE TRIGGER update_match_updated_at;
ALTER TABLE public.tournaments ENABLE TRIGGER update_tournaments_updated_at;
ALTER TABLE public.leagues     ENABLE TRIGGER update_leagues_updated_at;
