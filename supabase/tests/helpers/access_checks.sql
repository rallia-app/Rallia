-- Shared by the *_rights_test.sql files, included inside their transaction.
-- Each check runs a statement with a real client role, looks at the result as
-- the server, then undoes it. finish() lists everything that went wrong.
CREATE TEMP TABLE access_result (ord serial, ok boolean, line text);
CREATE TEMP TABLE person (name text PRIMARY KEY, id uuid NOT NULL);

CREATE FUNCTION pg_temp.person(p_name text) RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT id FROM person WHERE name = p_name $$;

-- A finished, active, non-admin account.
CREATE FUNCTION pg_temp.add_person(p_name text, p_gender text DEFAULT 'male') RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE v_id uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users (id, instance_id, aud, role, email, email_confirmed_at, created_at, updated_at,
                          raw_app_meta_data, raw_user_meta_data)
  VALUES (v_id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_name || '.' || v_id || '@example.test', now(), now(), now(), '{}', '{}');
  INSERT INTO public.profile (id, email, first_name, last_name, birth_date)
  VALUES (v_id, p_name || '.' || v_id || '@example.test', p_name, 'Test', '1990-01-01')
  ON CONFLICT (id) DO UPDATE SET first_name = EXCLUDED.first_name, birth_date = EXCLUDED.birth_date;
  INSERT INTO public.player (id, gender) VALUES (v_id, p_gender::public.gender_enum)
  ON CONFLICT (id) DO UPDATE SET gender = EXCLUDED.gender;
  INSERT INTO person VALUES (p_name, v_id);
  RETURN v_id;
END $$;

-- p_as: a person's name (signed in), 'guest' or 'server'.
CREATE FUNCTION pg_temp.act_as(p_as text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_as = 'guest' THEN
    PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
    SET LOCAL ROLE anon;
  ELSIF p_as = 'server' THEN
    PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
    SET LOCAL ROLE service_role;
  ELSE
    PERFORM set_config('request.jwt.claims',
      json_build_object('sub', (SELECT id FROM person WHERE name = p_as), 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
  END IF;
END $$;

CREATE FUNCTION pg_temp.run_check(p_must_hold boolean, p_name text, p_as text, p_sql text, p_state text, p_setup text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  v_err text;
  v_state boolean;
  v_msg text;
BEGIN
  BEGIN
    IF p_setup IS NOT NULL THEN EXECUTE p_setup; END IF;
    PERFORM pg_temp.act_as(p_as);
    BEGIN
      EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
      v_err := SQLERRM;
      -- A typo in the test must not look like a refusal.
      IF left(SQLSTATE, 2) = '22' OR SQLSTATE IN ('42601', '42703', '42P01', '42883', '23502', '23503') THEN
        v_msg := 'unrelated error: ' || SQLERRM;
      END IF;
    END;
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', '', true);
    EXECUTE 'SELECT (' || p_state || ')::boolean' INTO v_state;
    RAISE EXCEPTION USING ERRCODE = 'ZZ001';
  EXCEPTION
    WHEN SQLSTATE 'ZZ001' THEN NULL;
    WHEN OTHERS THEN v_msg := 'test setup broke: ' || SQLERRM;
  END;
  INSERT INTO access_result (ok, line)
  VALUES (
    v_msg IS NULL AND (COALESCE(v_state, false) = p_must_hold) AND (NOT p_must_hold OR v_err IS NULL),
    format('%s | %s%s', CASE WHEN p_must_hold THEN 'must work' ELSE 'must be refused' END, p_name,
           CASE WHEN COALESCE(v_msg, v_err) IS NULL THEN '' ELSE ' [' || COALESCE(v_msg, v_err) || ']' END)
  );
END $$;

-- p_state describes what must NOT be true after the attempt.
CREATE FUNCTION pg_temp.refused(p_name text, p_as text, p_sql text, p_state text, p_setup text DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$ SELECT pg_temp.run_check(false, p_name, p_as, p_sql, p_state, p_setup) $$;

-- p_state describes what must be true after the attempt.
CREATE FUNCTION pg_temp.works(p_name text, p_as text, p_sql text, p_state text, p_setup text DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$ SELECT pg_temp.run_check(true, p_name, p_as, p_sql, p_state, p_setup) $$;

-- What a person gets back from a read: exactly p_rows rows, 0 meaning nothing at all.
CREATE FUNCTION pg_temp.reads(p_name text, p_as text, p_query text, p_rows int, p_setup text DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.run_check(p_rows > 0, p_name, p_as,
    format('SELECT set_config(''test.rows'', (SELECT count(*) FROM (%s) q)::text, true)', p_query),
    CASE WHEN p_rows > 0 THEN format('current_setting(''test.rows'', true) = %L', p_rows::text)
         ELSE 'COALESCE(NULLIF(current_setting(''test.rows'', true), ''''), ''0'')::int > 0' END, p_setup) $$;

CREATE FUNCTION pg_temp.finish() RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; v_bad int; v_all int;
BEGIN
  FOR r IN SELECT * FROM access_result ORDER BY ord LOOP
    RAISE NOTICE '% %', CASE WHEN r.ok THEN 'ok  ' ELSE 'FAIL' END, r.line;
  END LOOP;
  SELECT count(*) FILTER (WHERE NOT ok), count(*) INTO v_bad, v_all FROM access_result;
  IF v_bad > 0 OR v_all = 0 THEN
    RAISE EXCEPTION 'ASSERT: % of % access checks failed', v_bad, v_all;
  END IF;
END $$;

GRANT SELECT ON person TO anon, authenticated, service_role;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO anon, authenticated, service_role;
