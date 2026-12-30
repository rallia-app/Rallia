-- Apps before 1.3.0 must update, and demo requests are erased after 12 months.
BEGIN;
DO $$
DECLARE
  v_job text;
  v_left text;
BEGIN
  ASSERT (SELECT count(*) FROM public.app_min_version
           WHERE platform IN ('ios', 'android') AND string_to_array(min_supported_version, '.')::int[] >= ARRAY[1, 3, 0]) = 2,
    'both stores ask for 1.3.0 or later';

  SET LOCAL ROLE anon;
  ASSERT (SELECT count(*) FROM public.app_min_version) = 2, 'an app reads the minimum before sign-in';
  RESET ROLE;

  INSERT INTO public.organizer_demo_request (full_name, email, organizer_type, contact_consent, created_at)
  VALUES ('Old', 'old@example.test', 'club', true, now() - interval '12 months 1 day'),
         ('Recent', 'recent@example.test', 'club', true, now() - interval '11 months'),
         ('New', 'new@example.test', 'club', true, now());

  SELECT command INTO STRICT v_job FROM cron.job WHERE jobname = 'erase-old-demo-requests' AND active;
  EXECUTE v_job;
  SELECT string_agg(full_name, ', ' ORDER BY created_at) INTO v_left
    FROM public.organizer_demo_request WHERE email LIKE '%@example.test';
  ASSERT v_left = 'Recent, New', 'only requests older than 12 months are erased, left: ' || COALESCE(v_left, 'none');
END $$;
SELECT 'minimum app version and demo requests: OK';
ROLLBACK;
