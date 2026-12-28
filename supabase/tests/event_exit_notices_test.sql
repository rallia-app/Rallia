-- ============================================
-- Notices sent when somebody leaves an event against their will
-- (event_exit_notices migration)
--
--   1. A refused tournament request says it was refused, not "removed".
--   2. A removal names the refund, and only when there is one.
--   3. A cancelled season sends each player one notice, not one per week.
--   4. A cancelled week still reaches everyone who had not declined.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/event_exit_notices_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 7) x;
UPDATE profile SET preferred_locale = 'en-US' WHERE id = ANY ((SELECT p FROM ctx)::uuid[]);

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub', u, 'role', 'authenticated')::text END, true);
$$;

CREATE FUNCTION pg_temp.err(p_user uuid, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.act_as(p_user);
    EXECUTE p_sql;
    RETURN NULL;
EXCEPTION WHEN raise_exception THEN RETURN SQLERRM;
END $$;

-- Organizer p1, co-organizer p2, players p3 to p7.
CREATE FUNCTION pg_temp.new_tournament(p_status text, p_type text DEFAULT 'single_elimination') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility, bracket_type,
        max_participants, start_date, end_date, registration_opens_at, registration_closes_at)
    VALUES ('[TEST-NOTICE]', c.sport, c.p[1], p_status::tournament_status, 'singles', 'approval', 'private', p_type::bracket_type, 4,
        now(), now() + interval '7 days', now() - interval '9 days', now() - interval '1 day') RETURNING id INTO v;
    INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (v, c.p[2], c.p[1]);
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.enter(p_t uuid, p_user uuid, p_status text DEFAULT 'registered') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournament_registrations (tournament_id, user_id, status)
    VALUES (p_t, p_user, p_status::registration_status) RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

-- The only notice of this type a player has for this event.
CREATE FUNCTION pg_temp.notice(p_user uuid, p_target uuid, p_type text) RETURNS notification LANGUAGE plpgsql AS $$
DECLARE v notification; v_n int;
BEGIN
    SELECT count(*) INTO v_n FROM notification WHERE user_id = p_user AND target_id = p_target AND type::text = p_type;
    ASSERT v_n = 1, format('one %s expected, got %s', p_type, v_n);
    SELECT * INTO v FROM notification WHERE user_id = p_user AND target_id = p_target AND type::text = p_type;
    RETURN v;
END $$;

-- ------------------------------------------------------------ 1 and 2. tournament
DO $$
DECLARE c ctx%ROWTYPE; v_t uuid; v_r uuid; v_n notification;
BEGIN
    SELECT * INTO c FROM ctx;
    UPDATE profile SET preferred_locale = 'fr-CA' WHERE id = c.p[4];
    v_t := pg_temp.new_tournament('registration_open');
    PERFORM pg_temp.act_as(c.p[1]);

    v_r := pg_temp.enter(v_t, c.p[3], 'pending');
    UPDATE tournament_registrations SET status = 'disqualified' WHERE id = v_r;
    v_n := pg_temp.notice(c.p[3], v_t, 'tournament_registration_removed');
    ASSERT v_n.title = 'Request declined' AND v_n.body !~* 'removed', format('refused request: %s / %s', v_n.title, v_n.body);

    v_r := pg_temp.enter(v_t, c.p[4], 'pending');
    UPDATE tournament_registrations SET status = 'disqualified' WHERE id = v_r;
    v_n := pg_temp.notice(c.p[4], v_t, 'tournament_registration_removed');
    ASSERT v_n.title = 'Demande refusée' AND v_n.body ~ 'pas été retenue', format('refused in French: %s / %s', v_n.title, v_n.body);

    v_r := pg_temp.enter(v_t, c.p[5]);
    UPDATE tournament_registrations SET status = 'disqualified' WHERE id = v_r;
    v_n := pg_temp.notice(c.p[5], v_t, 'tournament_registration_removed');
    ASSERT v_n.title = 'Removed from tournament' AND v_n.body !~* 'refund', format('free entry: %s / %s', v_n.title, v_n.body);

    v_r := pg_temp.enter(v_t, c.p[6]);
    SET LOCAL session_replication_role = replica;
    INSERT INTO lt_registration_payment (tournament_registration_id, payer_user_id, organizer_id, entry_cents, service_fee_cents,
        fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents, payout_timing, status, stripe_payment_intent_id)
    VALUES (v_r, c.p[6], c.p[1], 1500, 75, 11, 'player_pays', 1586, 1500, 'hold_until_event_end', 'succeeded', 'pi_notice_' || v_r);
    SET LOCAL session_replication_role = DEFAULT;
    UPDATE tournament_registrations SET status = 'disqualified' WHERE id = v_r;
    v_n := pg_temp.notice(c.p[6], v_t, 'tournament_registration_removed');
    ASSERT v_n.body ~ 'Refund: .*15[.,]00', format('paid entry: %s', v_n.body);
    ASSERT (SELECT q.entry_cents FROM lt_cancel_refund_candidates() q JOIN lt_registration_payment p ON p.id = q.payment_id
             WHERE p.tournament_registration_id = v_r) = 1500, 'and that refund is the one that will be made';

    -- An approval still says so.
    v_r := pg_temp.enter(v_t, c.p[7], 'pending');
    UPDATE tournament_registrations SET status = 'registered' WHERE id = v_r;
    PERFORM pg_temp.notice(c.p[7], v_t, 'tournament_registration_approved');
END $$;

-- ------------------------------------------------------------ 3 and 4. league
DO $$
DECLARE c ctx%ROWTYPE; v_l uuid; v_s uuid; v_week uuid; v_n int; v_who uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-NOTICE]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO seasons (league_id, name, status, start_date, end_date) VALUES (v_l, 's', 'open', current_date, current_date + 60) RETURNING id INTO v_s;
    INSERT INTO season_rankings (season_id, user_id) SELECT v_s, u FROM unnest(c.p[1:4]) u;
    INSERT INTO sessions (season_id, name, scheduled_at, timezone, status)
    SELECT v_s, 'week ' || i, now() + make_interval(days => i), 'America/Toronto', 'published' FROM generate_series(1, 4) i;
    -- p5 plays as a guest: on the weeks, not in the standings.
    INSERT INTO session_presence (session_id, user_id, status)
    SELECT s.id, u, (CASE WHEN u = c.p[4] THEN 'declined' ELSE 'confirmed' END)::session_presence_status
      FROM sessions s CROSS JOIN unnest(c.p[1:5]) u WHERE s.season_id = v_s;
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM pg_temp.act_as(c.p[1]);

    SELECT id INTO v_week FROM sessions WHERE season_id = v_s AND name = 'week 1';
    UPDATE sessions SET status = 'cancelled' WHERE id = v_week;
    ASSERT (SELECT array_agg(user_id ORDER BY user_id) FROM notification WHERE target_id = v_week AND type = 'session_cancelled')
           = ARRAY[c.p[2], c.p[3], c.p[5]], 'one cancelled week: everyone who had not declined';

    PERFORM season_cancel(v_s, NULL, 1);
    FOREACH v_who IN ARRAY c.p[2:4] LOOP
        SELECT count(*) INTO v_n FROM notification
         WHERE user_id = v_who AND ((type = 'season_cancelled' AND target_id = v_s)
            OR (type = 'session_cancelled' AND target_id IN (SELECT id FROM sessions WHERE season_id = v_s AND id <> v_week)));
        ASSERT v_n = 1, format('cancelled season: one notice, got %s', v_n);
    END LOOP;
    SELECT count(*) INTO v_n FROM notification WHERE user_id = c.p[5] AND type = 'session_cancelled'
       AND target_id IN (SELECT id FROM sessions WHERE season_id = v_s AND id <> v_week);
    ASSERT v_n = 3, format('a guest gets no season notice, so still hears about each week, got %s', v_n);
END $$;

ROLLBACK;
