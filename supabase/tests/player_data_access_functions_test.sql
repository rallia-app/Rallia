-- Covers *_player_data_access_functions: who gets what from each entry point.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/player_data_access_functions_test.sql
--
-- One transaction, ROLLBACK at the end.

BEGIN;
UPDATE feature_switch SET enabled = true WHERE key = 'club_booking';

DO $$
DECLARE
  v_p uuid[]; v_org uuid; v_fac uuid; v_court uuid; v_n int; v_d1 float8; v_d2 float8; v_fn text;
BEGIN
  SELECT array_agg(id) INTO v_p FROM (
    SELECT p.id FROM player p JOIN profile pr ON pr.id = p.id
     WHERE NOT public.is_admin(p.id) AND NOT pr.is_demo
       AND NOT EXISTS (SELECT 1 FROM organization_member om WHERE om.user_id = p.id)
     ORDER BY p.id LIMIT 4) t;
  ASSERT array_length(v_p, 1) = 4, 'need four plain players';

  SELECT c.id, f.id, f.organization_id INTO v_court, v_fac, v_org
    FROM court c JOIN facility f ON f.id = c.facility_id
   WHERE f.organization_id IS NOT NULL ORDER BY c.id LIMIT 1;
  ASSERT v_court IS NOT NULL, 'need a court in an organization';

  -- 1 is staff, 2 a colleague, 3 booked a court, 4 has no link to the organization.
  INSERT INTO organization_member (organization_id, user_id, role)
  VALUES (v_org, v_p[1], 'staff'), (v_org, v_p[2], 'member');
  INSERT INTO booking (court_id, player_id, organization_id, booking_date, start_time, end_time, price_cents, created_by)
  VALUES (v_court, v_p[3], v_org, current_date + 400, '03:00', '04:00', 0, v_p[3]);

  -- Guests reach none of them.
  FOREACH v_fn IN ARRAY ARRAY['get_my_profile()', 'get_my_player()', 'admin_profiles()',
      'get_org_contacts(uuid,uuid[])', 'get_player_distance(uuid,double precision,double precision)'] LOOP
    ASSERT NOT has_function_privilege('anon', 'public.' || v_fn, 'EXECUTE'), v_fn || ' is open to guests';
    ASSERT has_function_privilege('authenticated', 'public.' || v_fn, 'EXECUTE'), v_fn || ' is closed to players';
  END LOOP;

  -- Staff member.
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[1], 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  ASSERT (SELECT array_agg(id) FROM get_my_profile()) = ARRAY[v_p[1]], 'get_my_profile must return the caller only';
  ASSERT (SELECT array_agg(id) FROM get_my_player()) = ARRAY[v_p[1]], 'get_my_player must return the caller only';
  ASSERT (SELECT array_agg(id ORDER BY id) FROM get_org_contacts(v_org, v_p)) = v_p[1:3],
    'staff must see their members and customers, nobody else';
  BEGIN
    PERFORM 1 FROM admin_profiles() LIMIT 1;
    ASSERT false, 'admin_profiles must refuse a player';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RESET ROLE;

  -- Player outside the organization, and a member without a staff role.
  FOREACH v_n IN ARRAY ARRAY[2, 4] LOOP
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[v_n], 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN
      PERFORM 1 FROM get_org_contacts(v_org, v_p);
      ASSERT false, 'get_org_contacts must refuse player ' || v_n;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
  END LOOP;

  -- Distance is the same from anywhere inside a grid cell.
  UPDATE player SET latitude = 45.513, longitude = -73.573 WHERE id = v_p[4];
  v_d1 := get_player_distance(v_p[4], 45.6, -73.6);
  UPDATE player SET latitude = 45.508, longitude = -73.566 WHERE id = v_p[4];
  v_d2 := get_player_distance(v_p[4], 45.6, -73.6);
  ASSERT v_d1 = v_d2 AND v_d1 BETWEEN 9000 AND 12000, format('distance %s vs %s', v_d1, v_d2);
  UPDATE player SET latitude = NULL, longitude = NULL WHERE id = v_p[4];
  ASSERT get_player_distance(v_p[4], 45.6, -73.6) IS NULL, 'no position means no distance';

  -- Admin.
  INSERT INTO admin (id, role) VALUES (v_p[4], 'super_admin');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_p[4], 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  ASSERT (SELECT count(*) FROM admin_profiles() WHERE id = ANY (v_p) AND email IS NOT NULL) = 4, 'admins list profiles';
  RESET ROLE;
END $$;

ROLLBACK;
