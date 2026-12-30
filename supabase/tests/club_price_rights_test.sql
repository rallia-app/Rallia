-- A club sets prices and closed times for its own courts only, and nobody is put on a program's waiting list by someone else.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['owner','clubadmin','manager','staff','rival','player']) n;
INSERT INTO organization (id, owner_id, name, nature, slug, email)
VALUES ('d1000000-0000-4000-8000-000000000001', pg_temp.person('owner'), 'Club A', 'private', 'price-club-a', 'a@example.test'),
       ('d1000000-0000-4000-8000-000000000002', pg_temp.person('rival'), 'Club B', 'private', 'price-club-b', 'b@example.test'),
       ('d1000000-0000-4000-8000-000000000003', NULL, 'City', 'public', 'price-city', 'c@example.test');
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
SELECT p.facility, ('d1000000-0000-4000-8000-00000000000' || CASE p.name WHEN 'b' THEN 2 WHEN 'park' THEN 3 ELSE 1 END)::uuid, 'Place ' || p.name, 'price-place-' || p.name, '1 rue Test', 'Montreal' FROM place p;
INSERT INTO court (id, facility_id, name, court_number) SELECT court, facility, 'Court', 1 FROM place;
CREATE FUNCTION pg_temp.org(p_club text) RETURNS uuid LANGUAGE sql AS $$ SELECT ('d1000000-0000-4000-8000-00000000000' || CASE p_club WHEN 'A' THEN 1 ELSE 2 END)::uuid $$;
CREATE FUNCTION pg_temp.c(p text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT court FROM place WHERE name = p $$;
CREATE FUNCTION pg_temp.f(p text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT facility FROM place WHERE name = p $$;
INSERT INTO pricing_rule (id, organization_id, facility_id, court_id, name, days_of_week, start_time, end_time, price_cents)
VALUES ('d6000000-0000-4000-8000-000000000001', pg_temp.org('A'), pg_temp.f('a'), pg_temp.c('a'), 'old', '{1}', '08:00', '09:00', 100);
INSERT INTO availability_block (id, facility_id, court_id, block_date) VALUES ('d7000000-0000-4000-8000-000000000001', pg_temp.f('a'), pg_temp.c('a'), '2031-01-01');

CREATE FUNCTION pg_temp.price(p_club text, p_place text, p_court text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO pricing_rule (organization_id, facility_id, court_id, name, days_of_week, start_time, end_time, price_cents) VALUES (%L, %L, %L, ''new'', ''{1}'', ''10:00'', ''11:00'', 0)', pg_temp.org(p_club), pg_temp.f(p_place), pg_temp.c(p_court)) $$;
CREATE FUNCTION pg_temp.block(p_place text, p_court text) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO availability_block (facility_id, court_id, block_date) VALUES (%L, %L, ''2031-02-02'')', pg_temp.f(p_place), pg_temp.c(p_court)) $$;
CREATE FUNCTION pg_temp.has(p_table text, p_place text, p_court text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM %I WHERE %s AND facility_id IS NOT DISTINCT FROM %L AND court_id IS NOT DISTINCT FROM %L)', p_table,
    CASE p_table WHEN 'pricing_rule' THEN 'price_cents = 0' ELSE 'block_date = ''2031-02-02''' END, pg_temp.f(p_place), pg_temp.c(p_court)) $$;
CREATE FUNCTION pg_temp.edit(p_table text, p_set text) RETURNS text LANGUAGE sql AS $$
  SELECT format('UPDATE %I SET %s, %s WHERE id::text LIKE ''d_000000%%''', p_table, CASE p_table WHEN 'pricing_rule' THEN 'price_cents = 0' ELSE 'block_date = ''2031-02-02''' END, p_set) $$;

-- Prices
SELECT pg_temp.refused(format('%s of club A sets a price %s', who, label), who, pg_temp.price('A', pl, ct), pg_temp.has('pricing_rule', pl, ct))
  FROM unnest(ARRAY['owner','clubadmin']) who, (VALUES ('on a court of club B', NULL, 'b'), ('at a place of club B', 'b', NULL), ('at a city park', 'park', NULL), ('on a court of club B at its own place', 'a', 'b'), ('on a court of its other place', 'a2', 'a')) x(label, pl, ct);
SELECT pg_temp.refused(format('club A moves its price to %s', label), 'owner', pg_temp.edit('pricing_rule', format('facility_id = %L, court_id = %L', pg_temp.f(pl), pg_temp.c(ct))), pg_temp.has('pricing_rule', pl, ct))
  FROM (VALUES ('a court of club B', 'a', 'b'), ('a court of club B alone', NULL, 'b'), ('a place of club B', 'b', NULL)) x(label, pl, ct);
SELECT pg_temp.refused('club A gives its price to club B', 'owner', pg_temp.edit('pricing_rule', format('organization_id = %L', pg_temp.org('B'))), format('EXISTS (SELECT 1 FROM pricing_rule WHERE organization_id = %L)', pg_temp.org('B')));
SELECT pg_temp.refused(who || ' sets a price at club A', who, pg_temp.price('A', 'a', 'a'), pg_temp.has('pricing_rule', 'a', 'a')) FROM unnest(ARRAY['manager','staff','rival','player','guest']) who;
SELECT pg_temp.works(format('%s sets a price %s', who, label), who, pg_temp.price('A', pl, ct), pg_temp.has('pricing_rule', pl, ct))
  FROM unnest(ARRAY['owner','clubadmin']) who, (VALUES ('on a court', 'a', 'a'), ('on a court without naming the place', NULL, 'a'), ('for a whole place', 'a2', NULL), ('for the whole club', NULL, NULL)) x(label, pl, ct);
SELECT pg_temp.works('club A moves its price to its other place', 'owner', pg_temp.edit('pricing_rule', format('facility_id = %L, court_id = %L', pg_temp.f('a2'), pg_temp.c('a2'))), pg_temp.has('pricing_rule', 'a2', 'a2'));
SELECT pg_temp.works('club A changes, then removes its price', 'owner', pg_temp.edit('pricing_rule', 'is_active = false') || '; DELETE FROM pricing_rule', 'NOT EXISTS (SELECT 1 FROM pricing_rule WHERE name = ''old'')');

-- Closed times
SELECT pg_temp.refused(format('%s of club A closes a court of %s', who, label), who, pg_temp.block('a', ct), pg_temp.has('availability_block', 'a', ct))
  FROM unnest(ARRAY['owner','clubadmin']) who, (VALUES ('club B', 'b'), ('a city park', 'park'), ('its other place', 'a2')) x(label, ct);
SELECT pg_temp.refused('club A closes a place of club B', 'owner', pg_temp.block('b', ct), pg_temp.has('availability_block', 'b', ct)) FROM (VALUES ('b'), (NULL)) x(ct);
SELECT pg_temp.refused(format('club A moves its closed time to %s', label), 'owner', pg_temp.edit('availability_block', format('facility_id = %L, court_id = %L', pg_temp.f(pl), pg_temp.c(ct))), pg_temp.has('availability_block', pl, ct))
  FROM (VALUES ('a court of club B', 'a', 'b'), ('a place of club B', 'b', NULL)) x(label, pl, ct);
SELECT pg_temp.refused(who || ' closes a court of club A', who, pg_temp.block('a', 'a'), pg_temp.has('availability_block', 'a', 'a')) FROM unnest(ARRAY['rival','player','guest']) who;
SELECT pg_temp.works(format('%s closes %s', who, label), who, pg_temp.block('a', ct), pg_temp.has('availability_block', 'a', ct)) FROM unnest(ARRAY['owner','clubadmin']) who, (VALUES ('a court', 'a'), ('a whole place', NULL)) x(label, ct);
SELECT pg_temp.works('club A changes, then removes a closed time', 'owner', pg_temp.edit('availability_block', 'reason = ''rain''') || '; DELETE FROM availability_block', 'NOT EXISTS (SELECT 1 FROM availability_block)');

-- Waiting list of a program
SET LOCAL session_replication_role = replica;
INSERT INTO program (id, organization_id, name, type, start_date, price_cents) VALUES ('d8000000-0000-4000-8000-000000000001', pg_temp.org('A'), 'Clinic', 'program', '2031-01-01', 1000);
SET LOCAL session_replication_role = origin;
SELECT pg_temp.refused(format('%s puts a player on the waiting list of a program', who), who,
  format('INSERT INTO program_waitlist (program_id, player_id, added_by, position) VALUES (%L, %L, %L, 1)', 'd8000000-0000-4000-8000-000000000001', pg_temp.person('player'), pg_temp.person(who)),
  'EXISTS (SELECT 1 FROM program_waitlist)') FROM unnest(ARRAY['rival','staff']) who;

SELECT pg_temp.finish();
ROLLBACK;
