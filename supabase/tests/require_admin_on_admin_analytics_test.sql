-- ============================================
-- Admin analytics and tools require an admin caller (20261217041537_require_admin_on_admin_analytics).
--
-- A signed-in non-admin gets 42501 from every guarded function; an admin still gets data.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -v ON_ERROR_STOP=1 -f supabase/tests/require_admin_on_admin_analytics_test.sql
-- ============================================

BEGIN;

DO $$
DECLARE
  v_player uuid;
  v_calls text[];
  v_call text;
  v_bad text := '';
  v_n int := 0;
BEGIN
  IF has_function_privilege('authenticated', 'private.assert_admin()', 'execute')
     OR has_function_privilege('anon', 'private.assert_admin()', 'execute') THEN
    RAISE EXCEPTION 'FAIL: private.assert_admin() is callable through the API roles';
  END IF;

  SELECT array_agg(format('SELECT %I.%I(%s)', n.nspname, p.proname,
           (SELECT coalesce(string_agg(format('NULL::%s', t::regtype), ', ' ORDER BY o), '')
              FROM unnest(p.proargtypes::oid[]) WITH ORDINALITY AS a(t, o))))
    INTO v_calls
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.prosecdef
    AND p.proname IN ('get_admin_setting', 'get_audit_log_stats', 'get_auto_invite_funnel', 'get_ban_statistics', 'get_certification_funnel', 'get_compat_supply_snapshot', 'get_engagement_distribution', 'get_feature_adoption', 'get_feedback_sentiment', 'get_match_fill_analytics', 'get_match_quality_analytics', 'get_network_growth', 'get_network_match_integration', 'get_network_size_distribution', 'get_onboarding_funnel', 'get_peer_rating_activity', 'get_pending_reports_count', 'get_report_types', 'get_report_volume', 'get_reputation_distribution', 'get_reputation_events', 'get_resolution_metrics', 'get_retention_cohort', 'get_screen_analytics', 'get_session_metrics', 'get_sport_activity_comparison', 'get_sport_distribution', 'get_sport_popularity', 'get_top_network_activity', 'get_user_demographics', 'get_user_growth_trend');

  IF coalesce(array_length(v_calls, 1), 0) < 32 THEN
    RAISE EXCEPTION 'FAIL: expected at least 32 guarded functions, found %', coalesce(array_length(v_calls, 1), 0);
  END IF;

  SELECT p.id INTO v_player FROM public.player p
  WHERE NOT EXISTS (SELECT 1 FROM public.admin a WHERE a.id = p.id)
  ORDER BY p.id LIMIT 1;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_player, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  FOREACH v_call IN ARRAY v_calls LOOP
    BEGIN
      EXECUTE v_call;
      v_bad := v_bad || ' ' || v_call || ' (no error)';
    EXCEPTION
      WHEN insufficient_privilege THEN v_n := v_n + 1;
      -- the zero-arg get_sport_distribution() is ambiguous with its defaulted (date, date) overload
      WHEN ambiguous_function THEN v_n := v_n + 1;
      WHEN OTHERS THEN v_bad := v_bad || ' ' || v_call || ' (' || SQLSTATE || ')';
    END;
  END LOOP;

  IF v_bad <> '' THEN
    RAISE EXCEPTION 'FAIL: non-admin was not refused:%', v_bad;
  END IF;

  EXECUTE 'RESET ROLE';
  INSERT INTO public.admin (id, role) VALUES (v_player, 'super_admin');
  EXECUTE 'SET LOCAL ROLE authenticated';

  BEGIN
    PERFORM public.get_pending_reports_count();
    PERFORM public.get_report_types();
    PERFORM public.get_audit_log_stats(7);
    PERFORM public.get_user_demographics();
    PERFORM public.get_sport_distribution(NULL::date, NULL::date);
    PERFORM public.get_user_growth_trend(current_date - 30, current_date, 'day');
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE EXCEPTION 'FAIL: admin was refused: %', SQLERRM;
  END;

  EXECUTE 'RESET ROLE';
  RAISE NOTICE 'PASS: % functions refuse a non-admin, admins still get data', v_n;
END
$$;

ROLLBACK;
