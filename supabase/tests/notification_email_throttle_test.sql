-- ============================================
-- claim_notification_email_slot: one fallback email per scope per interval
-- ============================================
-- send-notification emails players without push about chat messages, capped
-- per conversation. The claim must be atomic, scoped per (user, scope) and
-- closed to clients.
--
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/notification_email_throttle_test.sql
--
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

DO $$
DECLARE
    v_user  uuid;
    v_other uuid;
    v_ok    boolean;
BEGIN
    SELECT id INTO v_user FROM auth.users ORDER BY id LIMIT 1;
    SELECT id INTO v_other FROM auth.users WHERE id <> v_user ORDER BY id LIMIT 1;
    IF v_user IS NULL OR v_other IS NULL THEN
        RAISE EXCEPTION 'needs two auth.users fixtures';
    END IF;

    -- First claim wins, an immediate second loses.
    v_ok := claim_notification_email_slot(v_user, 'chat:a', interval '3 hours');
    IF NOT v_ok THEN RAISE EXCEPTION 'first claim should succeed'; END IF;
    v_ok := claim_notification_email_slot(v_user, 'chat:a', interval '3 hours');
    IF v_ok THEN RAISE EXCEPTION 'second claim inside the interval should fail'; END IF;

    -- Other scopes and other users are independent.
    IF NOT claim_notification_email_slot(v_user, 'chat:b', interval '3 hours') THEN
        RAISE EXCEPTION 'another scope should be claimable';
    END IF;
    IF NOT claim_notification_email_slot(v_other, 'chat:a', interval '3 hours') THEN
        RAISE EXCEPTION 'another user should be claimable';
    END IF;

    -- Once the interval has passed, the slot opens again.
    UPDATE notification_email_throttle
       SET last_sent_at = now() - interval '3 hours 1 minute'
     WHERE user_id = v_user AND scope_key = 'chat:a';
    IF NOT claim_notification_email_slot(v_user, 'chat:a', interval '3 hours') THEN
        RAISE EXCEPTION 'claim after the interval should succeed';
    END IF;

    RAISE NOTICE 'OK claim semantics';
END $$;

-- Clients can neither call the function nor read the table.
DO $$
DECLARE
    r text;
BEGIN
    FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
        IF has_function_privilege(r, 'public.claim_notification_email_slot(uuid, text, interval)', 'EXECUTE') THEN
            RAISE EXCEPTION '% can execute claim_notification_email_slot', r;
        END IF;
        IF has_table_privilege(r, 'public.notification_email_throttle', 'SELECT') THEN
            RAISE EXCEPTION '% can read notification_email_throttle', r;
        END IF;
    END LOOP;
    IF NOT has_function_privilege('service_role', 'public.claim_notification_email_slot(uuid, text, interval)', 'EXECUTE') THEN
        RAISE EXCEPTION 'service_role must execute claim_notification_email_slot';
    END IF;
    RAISE NOTICE 'OK grants';
END $$;

ROLLBACK;
