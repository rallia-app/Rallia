-- A function created after the default-privilege change is callable only by service_role until granted.
BEGIN;

CREATE FUNCTION public.zz_default_privilege_probe() RETURNS integer LANGUAGE sql AS 'SELECT 1';
CREATE FUNCTION private.zz_default_privilege_probe() RETURNS integer LANGUAGE sql AS 'SELECT 1';

DO $$
DECLARE
  pub regprocedure := 'public.zz_default_privilege_probe()'::regprocedure;
  priv regprocedure := 'private.zz_default_privilege_probe()'::regprocedure;
BEGIN
  IF has_function_privilege('anon', pub, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: anon can execute a new public function';
  END IF;
  IF has_function_privilege('authenticated', pub, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: authenticated can execute a new public function';
  END IF;
  IF NOT has_function_privilege('service_role', pub, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: service_role lost EXECUTE on a new public function';
  END IF;
  IF has_function_privilege('authenticated', priv, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: authenticated can execute a new private function';
  END IF;

  EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', pub);
  IF NOT has_function_privilege('authenticated', pub, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: explicit GRANT did not give authenticated EXECUTE';
  END IF;
  IF has_function_privilege('anon', pub, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: granting authenticated also opened anon';
  END IF;

  RAISE NOTICE 'PASS: new functions start closed to anon and authenticated; explicit grants work';
END $$;

ROLLBACK;
