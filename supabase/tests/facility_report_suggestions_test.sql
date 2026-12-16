-- ============================================
-- Facility reports: suggested values and one-step staff resolution
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/facility_report_suggestions_test.sql
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

CREATE TEMP TABLE t_ids (k text PRIMARY KEY, v uuid);
GRANT ALL ON t_ids TO authenticated;

DO $$
DECLARE
    v_player uuid;
    v_admin  uuid;
    v_fac    uuid;
BEGIN
    SELECT id INTO v_player FROM player WHERE NOT public.is_admin(id) ORDER BY id LIMIT 1;
    SELECT id INTO v_admin  FROM player WHERE NOT public.is_admin(id) ORDER BY id OFFSET 1 LIMIT 1;
    INSERT INTO public.admin (id, role) VALUES (v_admin, 'super_admin');
    SELECT id INTO v_fac FROM facility
     WHERE is_active AND is_first_come_first_serve IS NOT TRUE AND membership_required IS NOT TRUE
     ORDER BY id LIMIT 1;
    ASSERT v_player IS NOT NULL AND v_fac IS NOT NULL, 'need a player and a bookable facility';
    INSERT INTO t_ids VALUES ('player', v_player), ('admin', v_admin), ('fac', v_fac);
END $$;

-- A player files a booking-rules report with the corrected values.
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_player uuid := (SELECT v FROM t_ids WHERE k = 'player');
    v_id uuid;
BEGIN
    PERFORM set_config('request.jwt.claims',
        json_build_object('sub', v_player::text, 'role', 'authenticated')::text, true);
    INSERT INTO public.facility_report (reporter_id, facility_id, reason, description, suggested_value)
    VALUES (v_player, (SELECT v FROM t_ids WHERE k = 'fac'), 'booking_rules', 'walk-in only',
            '{"first_come": true, "membership_required": null}')
    RETURNING id INTO v_id;
    INSERT INTO t_ids VALUES ('booking', v_id);

    INSERT INTO public.facility_report (reporter_id, facility_id, reason, suggested_value)
    VALUES (v_player, (SELECT v FROM t_ids WHERE k = 'fac'), 'wrong_court_count', '{"court_count": 6}')
    RETURNING id INTO v_id;
    INSERT INTO t_ids VALUES ('courts', v_id);

    BEGIN
        INSERT INTO public.facility_report (reporter_id, facility_id, reason, suggested_value)
        VALUES (v_player, (SELECT v FROM t_ids WHERE k = 'fac'), 'other', '"text"');
        RAISE EXCEPTION 'non-object suggested_value was accepted';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        PERFORM public.resolve_facility_report(v_id, 'dismiss', v_player, NULL);
        RAISE EXCEPTION 'players must not resolve reports';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RAISE NOTICE 'OK player side';
END $$;
RESET ROLE;

-- Staff apply the booking rules, and the facility changes.
DO $$
DECLARE
    v_fac uuid := (SELECT v FROM t_ids WHERE k = 'fac');
    v_r public.facility_report;
BEGIN
    v_r := public.resolve_facility_report((SELECT v FROM t_ids WHERE k = 'booking'), 'apply',
                                          (SELECT v FROM t_ids WHERE k = 'admin'), 'confirmed on city site');
    ASSERT v_r.status = 'action_taken' AND v_r.reviewed_at IS NOT NULL, 'report marked handled';
    ASSERT (SELECT is_first_come_first_serve FROM facility WHERE id = v_fac), 'first come applied';
    ASSERT (SELECT membership_required IS NOT TRUE FROM facility WHERE id = v_fac), 'null answer left membership alone';

    BEGIN
        PERFORM public.resolve_facility_report((SELECT v FROM t_ids WHERE k = 'booking'), 'dismiss',
                                               (SELECT v FROM t_ids WHERE k = 'admin'), NULL);
        RAISE EXCEPTION 'resolved twice';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    BEGIN
        PERFORM public.resolve_facility_report((SELECT v FROM t_ids WHERE k = 'courts'), 'apply',
                                               (SELECT v FROM t_ids WHERE k = 'admin'), NULL);
        RAISE EXCEPTION 'court count should need a manual edit';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    v_r := public.resolve_facility_report((SELECT v FROM t_ids WHERE k = 'courts'), 'resolve',
                                          (SELECT v FROM t_ids WHERE k = 'admin'), NULL);
    ASSERT v_r.status = 'action_taken', 'manual fix marked handled';
    RAISE NOTICE 'OK staff side';
END $$;

ROLLBACK;
