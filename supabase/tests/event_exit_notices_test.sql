-- ============================================
-- Notices sent when somebody leaves an event against their will
-- (event_exit_notices migration)
--
--   1. A refused tournament request says it was refused, not "removed".
--   2. A removal names the refund, and only when there is one.
--   3. A cancelled season sends each player one notice, not one per week.
--   4. A cancelled week still reaches everyone who had not declined.
--   5. A player removed from a season is told once, with the refund really made.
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
    ASSERT v_n.body = 'Refund: $15.00 (service fee not included). An organizer removed you from [TEST-NOTICE].', format('paid entry: %s', v_n.body);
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

-- ------------------------------------------------------------ 5. removed from a season
DO $$
DECLARE c ctx%ROWTYPE; v_l uuid; v_s uuid; v_free uuid; v_n notification; v_owed int; v_id uuid; v_v int;
BEGIN
    SELECT * INTO c FROM ctx;
    UPDATE profile SET preferred_locale = 'fr-CA' WHERE id = c.p[4];
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('Ligue Test', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE WHEN u = c.p[1] THEN 'organizer' ELSE 'member' END)::league_role, 'active' FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 'Printemps', 'open', current_date, current_date + 60, 1500, 'CAD') RETURNING id INTO v_s;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents)
    VALUES (v_l, 'Gratuite', 'draft', current_date, current_date + 60, 0) RETURNING id INTO v_free;
    INSERT INTO season_members (season_id, user_id, status)
    SELECT CASE WHEN u IN (c.p[1], c.p[3]) THEN v_free ELSE v_s END, u, 'enrolled' FROM unnest(c.p) u;
    -- p1 and p3 are in the free season. p4 pays by card, p5 partly in credit, p6 was paid out
    -- to the organizer already, p7 is in a bank dispute.
    INSERT INTO lt_registration_payment (season_user_id, season_id, payer_user_id, organizer_id, entry_cents, credit_applied_cents,
        service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents, payout_timing, status,
        stripe_payout_id, dispute_status, stripe_payment_intent_id)
    SELECT sm.id, v_s, sm.user_id, c.p[1], 1500, CASE WHEN sm.user_id = c.p[5] THEN 500 ELSE 0 END,
           75, 11, 'player_pays', CASE WHEN sm.user_id = c.p[5] THEN 1086 ELSE 1586 END, 1500, 'hold_until_event_end', 'succeeded',
           CASE WHEN sm.user_id = c.p[6] THEN 'po_notice' END, CASE WHEN sm.user_id = c.p[7] THEN 'open' END, 'pi_notice_' || sm.id
      FROM season_members sm WHERE sm.season_id = v_s AND sm.user_id = ANY (c.p[4:7]);
    SET LOCAL session_replication_role = DEFAULT;

    PERFORM pg_temp.act_as(c.p[1]);
    FOREACH v_id IN ARRAY ARRAY(SELECT id FROM season_members WHERE season_id IN (v_s, v_free) AND user_id <> c.p[2]) LOOP
        PERFORM season_remove_member(v_id, (SELECT version FROM season_members WHERE id = v_id));
    END LOOP;

    v_n := pg_temp.notice(c.p[3], v_l, 'season_member_removed');
    ASSERT v_n.title = 'You''re no longer in the season' AND v_n.body = 'An organizer removed you from Gratuite (Ligue Test).',
        format('free entry: %s / %s', v_n.title, v_n.body);
    ASSERT v_n.payload ->> 'leagueId' = v_l::text AND v_n.payload ->> 'seasonId' = v_free::text, 'the notice opens the league';

    v_n := pg_temp.notice(c.p[4], v_l, 'season_member_removed');
    ASSERT v_n.title = 'Tu ne fais plus partie de la saison' AND v_n.body ~ '^Remboursement : 15,00.*\(sans les frais de service\)\. Un organisateur t''a retiré de Printemps \(Ligue Test\)\.$',
        format('paid by card, in French: %s / %s', v_n.title, v_n.body);
    SELECT q.entry_cents INTO v_owed FROM lt_cancel_refund_candidates() q JOIN lt_registration_payment p ON p.id = q.payment_id
     WHERE p.season_id = v_s AND p.payer_user_id = c.p[4];
    ASSERT v_owed = 1500, format('and that refund is the one that will be made, got %s', v_owed);

    v_n := pg_temp.notice(c.p[5], v_l, 'season_member_removed');
    ASSERT v_n.body ~ '^Refund: .10\.00, plus .5\.00 in credit .*\. An organizer removed you', format('card and credit: %s', v_n.body);
    v_n := pg_temp.notice(c.p[6], v_l, 'season_member_removed');
    ASSERT v_n.body !~* 'refund', format('already paid out, nothing goes back: %s', v_n.body);
    v_n := pg_temp.notice(c.p[7], v_l, 'season_member_removed');
    ASSERT v_n.body !~* 'refund', format('the bank decides, nothing is promised: %s', v_n.body);

    ASSERT NOT EXISTS (SELECT 1 FROM notification WHERE type = 'season_member_removed' AND user_id = c.p[1] AND target_id = v_l),
        'an organizer who takes their own name off is not told about it';

    -- Out of the league afterwards: they already know about the season.
    SELECT id, version INTO v_id, v_v FROM league_members WHERE league_id = v_l AND user_id = c.p[4];
    PERFORM league_remove_member(v_id, v_v);
    ASSERT (SELECT count(*) FROM notification WHERE user_id = c.p[4] AND target_id = v_l) = 1, 'one notice in all';

    -- Out of the league with a paid season still running: one notice, about the league.
    UPDATE profile SET preferred_locale = 'en-US' WHERE id = c.p[2];
    SET LOCAL session_replication_role = replica;
    INSERT INTO lt_registration_payment (season_user_id, season_id, payer_user_id, organizer_id, entry_cents, service_fee_cents,
        fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents, payout_timing, status, stripe_payment_intent_id)
    SELECT id, v_s, user_id, c.p[1], 1500, 75, 11, 'player_pays', 1586, 1500, 'hold_until_event_end', 'succeeded', 'pi_notice_' || id
      FROM season_members WHERE season_id = v_s AND user_id = c.p[2];
    SET LOCAL session_replication_role = DEFAULT;
    SELECT id, version INTO v_id, v_v FROM league_members WHERE league_id = v_l AND user_id = c.p[2];
    PERFORM league_remove_member(v_id, v_v);
    PERFORM pg_temp.notice(c.p[2], v_l, 'league_member_rejected');
    ASSERT (SELECT count(*) FROM notification WHERE user_id = c.p[2] AND target_id = v_l) = 1, 'not a second one about the season';
END $$;

ROLLBACK;
