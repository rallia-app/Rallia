-- A club opens hours for its own places only: the court and the place named must go together.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['owner','clubadmin','manager','staff','rival','player']) n;
INSERT INTO organization (id, owner_id, name, nature, slug, email)
VALUES ('d1000000-0000-4000-8000-000000000001', pg_temp.person('owner'), 'Club A', 'private', 'hours-club-a', 'a@example.test'),
       ('d1000000-0000-4000-8000-000000000002', pg_temp.person('rival'), 'Club B', 'private', 'hours-club-b', 'b@example.test'),
       ('d1000000-0000-4000-8000-000000000003', NULL, 'City', 'public', 'hours-city', 'c@example.test');
INSERT INTO organization_member (organization_id, user_id, role)
SELECT v.org::uuid, pg_temp.person(v.who), v.r::member_role
  FROM (VALUES ('d1000000-0000-4000-8000-000000000001','owner','owner'), ('d1000000-0000-4000-8000-000000000001','clubadmin','admin'),
               ('d1000000-0000-4000-8000-000000000001','manager','manager'), ('d1000000-0000-4000-8000-000000000001','staff','staff'),
               ('d1000000-0000-4000-8000-000000000002','rival','owner')) v(org, who, r)
ON CONFLICT DO NOTHING;
-- Places: a and a2 of club A, b of club B, a city park. Courts have the same letter.
CREATE TEMP TABLE place (name text, facility uuid, court uuid);
GRANT SELECT ON place TO anon, authenticated;
INSERT INTO place SELECT n, ('d2000000-0000-4000-8000-00000000000' || i)::uuid, ('d3000000-0000-4000-8000-00000000000' || i)::uuid FROM unnest(ARRAY['a','a2','b','park']) WITH ORDINALITY u(n, i);
INSERT INTO facility (id, organization_id, name, slug, address, city)
SELECT p.facility, ('d1000000-0000-4000-8000-00000000000' || CASE p.name WHEN 'b' THEN 2 WHEN 'park' THEN 3 ELSE 1 END)::uuid, 'Place ' || p.name, 'hours-place-' || p.name, '1 rue Test', 'Montreal' FROM place p;
INSERT INTO court (id, facility_id, name, court_number) SELECT court, facility, 'Court', 1 FROM place;
INSERT INTO court_slot (id, court_id, facility_id, day_of_week, start_time, end_time)
SELECT 'd4000000-0000-4000-8000-000000000001', court, facility, 'monday', '08:00', '09:00' FROM place WHERE name = 'a';
INSERT INTO court_one_time_availability (id, court_id, facility_id, availability_date, start_time, end_time)
SELECT 'd5000000-0000-4000-8000-000000000001', court, facility, '2031-01-01', '08:00', '09:00' FROM place WHERE name = 'a';

CREATE FUNCTION pg_temp.hours(p_court text, p_place text, p_once boolean DEFAULT false) RETURNS text LANGUAGE sql AS $$
  SELECT format(CASE WHEN p_once THEN 'INSERT INTO court_one_time_availability (court_id, facility_id, availability_date, start_time, end_time) VALUES (%L, %L, ''2031-02-02'', ''10:00'', ''11:00'')'
                     ELSE 'INSERT INTO court_slot (court_id, facility_id, day_of_week, start_time, end_time) VALUES (%L, %L, ''tuesday'', ''10:00'', ''11:00'')' END,
                (SELECT court FROM place WHERE name = p_court), (SELECT facility FROM place WHERE name = p_place)) $$;
CREATE FUNCTION pg_temp.opened(p_court text, p_place text, p_once boolean DEFAULT false) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM %s WHERE start_time = ''10:00'' AND court_id IS NOT DISTINCT FROM %L AND facility_id IS NOT DISTINCT FROM %L)', CASE WHEN p_once THEN 'court_one_time_availability' ELSE 'court_slot' END,
                (SELECT court FROM place WHERE name = p_court), (SELECT facility FROM place WHERE name = p_place)) $$;
CREATE FUNCTION pg_temp.move(p_table text, p_set text) RETURNS text LANGUAGE sql AS $$ SELECT format('UPDATE %s SET start_time = ''10:00'', end_time = ''11:00'', %s WHERE id::text LIKE ''d_000000%%''', p_table, p_set) $$;
CREATE FUNCTION pg_temp.to_place(p text) RETURNS text LANGUAGE sql AS $$ SELECT format('facility_id = %L', facility) FROM place WHERE name = p $$;
CREATE FUNCTION pg_temp.to_court(p text) RETURNS text LANGUAGE sql AS $$ SELECT format('court_id = %L', court) FROM place WHERE name = p $$;

-- Weekly hours
SELECT pg_temp.refused(who || ' of club A opens weekly hours at place ' || pl || ' with a court of club A', who, pg_temp.hours('a', pl), pg_temp.opened('a', pl))
  FROM unnest(ARRAY['owner','clubadmin','staff']) who, unnest(ARRAY['b','park','a2']) pl;
SELECT pg_temp.refused('club A moves its weekly hours to place ' || pl, 'owner', pg_temp.move('court_slot', pg_temp.to_place(pl)), pg_temp.opened('a', pl)) FROM unnest(ARRAY['b','park']) pl;
SELECT pg_temp.refused('club A moves its weekly hours to a court of club B', 'owner', pg_temp.move('court_slot', pg_temp.to_court('b')), pg_temp.opened('b', 'a'));
SELECT pg_temp.refused(who || ' opens weekly hours at club A', who, pg_temp.hours('a', 'a'), pg_temp.opened('a', 'a')) FROM unnest(ARRAY['rival','player','guest']) who;
SELECT pg_temp.works(who || ' opens weekly hours at their own place', who, pg_temp.hours('a', 'a'), pg_temp.opened('a', 'a')) FROM unnest(ARRAY['owner','clubadmin','manager','staff']) who;
SELECT pg_temp.works('weekly hours without a place named', 'owner', pg_temp.hours('a', NULL), pg_temp.opened('a', NULL));
SELECT pg_temp.works('club A changes its weekly hours', who, pg_temp.move('court_slot', 'is_available = false'), pg_temp.opened('a', 'a')) FROM unnest(ARRAY['owner','staff']) who;
SELECT pg_temp.works('club A moves its hours to its other place', 'owner', pg_temp.move('court_slot', pg_temp.to_place('a2') || ', ' || pg_temp.to_court('a2')), pg_temp.opened('a2', 'a2'));

-- One-time openings
SELECT pg_temp.refused('club A opens a day at place ' || pl || ' with the court of ' || c, 'owner', pg_temp.hours(c, pl, true), pg_temp.opened(c, pl, true)) FROM (VALUES ('a','b'),('a','park'),('b','a'),('park','a'),('a2','a')) v(c, pl);
SELECT pg_temp.refused('club A moves its opening to a court of club B', 'owner', pg_temp.move('court_one_time_availability', pg_temp.to_court('b')), pg_temp.opened('b', 'a', true));
SELECT pg_temp.refused(who || ' opens a day at club A', who, pg_temp.hours('a', 'a', true), pg_temp.opened('a', 'a', true)) FROM unnest(ARRAY['rival','player','guest']) who;
SELECT pg_temp.works(who || ' opens a day at their own place', who, pg_temp.hours('a', 'a', true), pg_temp.opened('a', 'a', true)) FROM unnest(ARRAY['owner','clubadmin']) who;
SELECT pg_temp.works('club A opens a day for a whole place', 'owner', pg_temp.hours(NULL, 'a', true), pg_temp.opened(NULL, 'a', true));
SELECT pg_temp.works('club A changes a one-time opening', 'owner', pg_temp.move('court_one_time_availability', 'price_cents = 5'), pg_temp.opened('a', 'a', true));

SELECT pg_temp.finish();
ROLLBACK;
