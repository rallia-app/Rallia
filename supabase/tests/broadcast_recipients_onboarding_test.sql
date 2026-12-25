-- ============================================
-- get_broadcast_recipients onboarding filter test
-- ============================================
-- Admin email segments can target players who never finished onboarding,
-- but only those who confirmed their email; the default stays "completed".
--
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/broadcast_recipients_onboarding_test.sql
--
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

DO $$
DECLARE
    v_confirmed   uuid := gen_random_uuid();
    v_unconfirmed uuid := gen_random_uuid();
    v_done        uuid;
    v_state       text;
BEGIN
    INSERT INTO auth.users (id, instance_id, aud, role, email, email_confirmed_at, created_at, updated_at)
    VALUES
        (v_confirmed,   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
         'onb-confirmed@rallia.invalid', now(), now(), now()),
        (v_unconfirmed, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
         'onb-unconfirmed@rallia.invalid', NULL, now(), now());

    UPDATE profile
       SET email = CASE id WHEN v_confirmed THEN 'onb-confirmed@rallia.invalid'
                           ELSE 'onb-unconfirmed@rallia.invalid' END,
           email_status = 'ok', onboarding_completed = false, is_demo = false, account_status = 'active'
     WHERE id IN (v_confirmed, v_unconfirmed);
    ASSERT (SELECT count(*) FROM profile WHERE id IN (v_confirmed, v_unconfirmed)) = 2,
        'handle_new_user did not create both profiles';

    SELECT p.id INTO v_done FROM profile p
     WHERE p.onboarding_completed AND p.email IS NOT NULL AND p.email_status = 'ok'
       AND (p.account_status IS NULL OR p.account_status = 'active') AND NOT p.is_demo
       AND NOT EXISTS (SELECT 1 FROM notification_preference np
                        WHERE np.user_id = p.id AND np.notification_type = 'admin_broadcast'
                          AND np.channel = 'email' AND np.enabled = false)
     LIMIT 1;
    ASSERT v_done IS NOT NULL, 'need a seeded onboarded profile';

    -- Default keeps the old audience
    ASSERT EXISTS (SELECT 1 FROM get_broadcast_recipients() WHERE user_id = v_done), 'default lost an onboarded player';
    ASSERT NOT EXISTS (SELECT 1 FROM get_broadcast_recipients() WHERE user_id = v_confirmed), 'default reached an unfinished signup';

    -- incomplete: confirmed unfinished signups only
    ASSERT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'incomplete') WHERE user_id = v_confirmed),
        'incomplete missed a confirmed unfinished signup';
    ASSERT NOT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'incomplete') WHERE user_id = v_unconfirmed),
        'incomplete reached an unconfirmed email';
    ASSERT NOT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'incomplete') WHERE user_id = v_done),
        'incomplete reached an onboarded player';

    -- any: both kinds, still no unconfirmed email
    ASSERT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'any') WHERE user_id = v_confirmed), 'any missed unfinished';
    ASSERT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'any') WHERE user_id = v_done), 'any missed onboarded';
    ASSERT NOT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'any') WHERE user_id = v_unconfirmed),
        'any reached an unconfirmed email';

    -- The opt-out still applies to unfinished signups
    INSERT INTO notification_preference (user_id, notification_type, channel, enabled)
    VALUES (v_confirmed, 'admin_broadcast', 'email', false)
    ON CONFLICT (user_id, notification_type, channel) DO UPDATE SET enabled = false;
    ASSERT NOT EXISTS (SELECT 1 FROM get_broadcast_recipients(p_onboarding => 'incomplete') WHERE user_id = v_confirmed),
        'opted-out unfinished signup still reached';

    BEGIN
        PERFORM get_broadcast_recipients(p_onboarding => 'bogus');
        v_state := '00000';
    EXCEPTION WHEN OTHERS THEN v_state := SQLSTATE; END;
    ASSERT v_state = '22023', format('bogus p_onboarding gave %s', v_state);

    -- Non-admins stay refused
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_confirmed, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM get_broadcast_recipients(p_onboarding => 'any');
        v_state := '00000';
    EXCEPTION WHEN OTHERS THEN v_state := SQLSTATE; END;
    RESET ROLE;
    PERFORM set_config('request.jwt.claims', '', true);
    ASSERT v_state = '42501', format('non-admin gave %s', v_state);

    RAISE NOTICE 'broadcast_recipients_onboarding_test: all assertions passed';
END $$;

ROLLBACK;
