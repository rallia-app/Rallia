-- The court search answers about the favourite courts of the person who asks, never of someone else.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['fan','curious']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set court d2000000-0000-4000-8000-000000000021
INSERT INTO organization (id, owner_id, name, nature, slug, email) VALUES (:'court', NULL, 'City', 'public', 'favourite-city', 'c@example.test');
INSERT INTO facility (id, organization_id, name, slug, address, city, latitude, longitude, is_active)
VALUES (:'court', :'court', 'Favourite Park', 'favourite-park', '1 rue Test', 'Montreal', 10, 10, true);
INSERT INTO facility_sport (facility_id, sport_id) VALUES (:'court', :'sport') ON CONFLICT DO NOTHING;
INSERT INTO player_favorite_facility (player_id, facility_id, sport_id, display_order) VALUES (pg_temp.person('fan'), :'court', :'sport', 1);

CREATE FUNCTION pg_temp.search(p_about text, p_where text, p_only boolean DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT 1 FROM search_facilities_nearby(p_sport_ids => ARRAY[%L]::uuid[], p_latitude => 10, p_longitude => 10, p_search_query => ''Favourite Park'', p_player_id => %L, p_favorites_only => %L) r WHERE %s',
                (SELECT id FROM sport WHERE name = 'tennis'), (SELECT id FROM person WHERE name = p_about), p_only, p_where) $$;
SELECT pg_temp.reads(who || ' lists only the favourite courts of someone', who, pg_temp.search('fan', 'true', true), 0) FROM unnest(ARRAY['guest','curious']) who;
SELECT pg_temp.reads(who || ' sees which courts are favourites of someone', who, pg_temp.search('fan', 'r.is_favorite'), 0) FROM unnest(ARRAY['guest','curious']) who;
SELECT pg_temp.reads(who || ' still finds the court', who, pg_temp.search(about, 'NOT r.is_favorite'), 1) FROM (VALUES ('guest', NULL), ('guest', 'fan'), ('curious', 'curious'), ('curious', 'fan'), ('fan', NULL)) x(who, about);
SELECT pg_temp.reads(who || ' reads the favourite courts of the player', who, pg_temp.search('fan', 'r.is_favorite', only_fav), 1) FROM unnest(ARRAY['fan','server']) who, unnest(ARRAY[true, NULL]) only_fav;

SELECT pg_temp.finish();
ROLLBACK;
