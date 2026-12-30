-- ============================================
-- Leaving a league or a season, or being put out of one.
--
--   * the yes given to coming weeks goes away on every way out, the waitlist
--     moves up, and weeks already played are left alone
--   * a game already on the sheet: the opponent and the organizer are told once
--   * removed from the league: the paid season entry is refunded
--   * a free season can be left without ever saying yes to a week
--
--   psql "$(npx supabase status -o json | jq -r .DB_URL)" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/league_leaving_test.sql
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.as_player(p uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', json_build_object('sub', p::text)::text, true);
$$;

-- An open season, players[2..8] in the league, one published week.
CREATE OR REPLACE FUNCTION pg_temp.mk(
    p_name text, p_fee int DEFAULT 0, p_capacity int DEFAULT NULL,
    OUT o_l uuid, OUT o_s uuid, OUT o_w uuid, OUT o_p uuid[]
) LANGUAGE plpgsql AS $$
DECLARE v_sport uuid; v_l leagues; v_s seasons; v_w sessions; i int;
BEGIN
    SELECT id INTO v_sport FROM sport WHERE name = 'tennis';
    SELECT array_agg(player_id) INTO o_p FROM (
        SELECT player_id FROM player_sport
         WHERE sport_id = v_sport AND is_active AND NOT public.is_admin(player_id)
         ORDER BY player_id LIMIT 8) s;
    ASSERT array_length(o_p, 1) = 8, 'need 8 active tennis players';
    PERFORM pg_temp.as_player(o_p[1]);
    INSERT INTO admin (id, role) VALUES (o_p[1], 'support');
    SELECT * INTO v_l FROM league_create(p_name => p_name, p_sport_id => v_sport, p_join_mode => 'open', p_visibility => 'public');
    DELETE FROM admin WHERE id = o_p[1];
    FOR i IN 2..8 LOOP
        PERFORM pg_temp.as_player(o_p[i]);
        PERFORM league_join(v_l.id);
    END LOOP;
    PERFORM pg_temp.as_player(o_p[1]);
    SELECT * INTO v_s FROM season_create(v_l.id, 'S', current_date, current_date + 90);
    UPDATE seasons SET entry_fee_cents = p_fee, currency = 'CAD', fee_payer = 'player_pays',
                       refund_policy_kind = CASE WHEN p_fee > 0 THEN 'full' ELSE refund_policy_kind END
     WHERE id = v_s.id;
    INSERT INTO player_stripe_account (player_id, stripe_account_id, charges_enabled)
    VALUES (o_p[1], 'acct_test_leaving', true)
    ON CONFLICT (player_id) DO UPDATE SET charges_enabled = true;
    SELECT * INTO v_s FROM season_open(v_s.id, (SELECT version FROM seasons WHERE id = v_s.id));
    SELECT * INTO v_w FROM session_create(v_s.id, 'Week 1', now() + interval '3 days');
    UPDATE sessions SET capacity = p_capacity WHERE id = v_w.id;
    SELECT * INTO v_w FROM session_publish(v_w.id, NULL, (SELECT version FROM sessions WHERE id = v_w.id));
    o_l := v_l.id; o_s := v_s.id; o_w := v_w.id;
END $$;

CREATE OR REPLACE FUNCTION pg_temp.yes(p_week uuid, p uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.as_player(p);
    PERFORM session_confirm_presence(p_week, 'confirmed');
END $$;

CREATE OR REPLACE FUNCTION pg_temp.pay(p_season uuid, p uuid) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v_pay uuid;
BEGIN
    PERFORM pg_temp.as_player(p);
    SELECT payment_id INTO v_pay FROM season_begin_paid_enrollment(p_season);
    UPDATE lt_registration_payment SET stripe_payment_intent_id = 'pi_' || v_pay WHERE id = v_pay;
    PERFORM lt_finalize_paid_registration(v_pay);
    RETURN v_pay;
END $$;

CREATE OR REPLACE FUNCTION pg_temp.answer(p_week uuid, p uuid) RETURNS text LANGUAGE sql AS $$
    SELECT status::text FROM session_presence WHERE session_id = p_week AND user_id = p;
$$;
CREATE OR REPLACE FUNCTION pg_temp.lm(p_league uuid, p uuid) RETURNS league_members LANGUAGE sql AS $$
    SELECT * FROM league_members WHERE league_id = p_league AND user_id = p;
$$;
CREATE OR REPLACE FUNCTION pg_temp.told(p_week uuid, p uuid, p_gone uuid) RETURNS int LANGUAGE sql AS $$
    SELECT count(*)::int FROM notification
     WHERE target_id = p_week AND user_id = p AND payload ->> 'leftUserId' = p_gone::text;
$$;
CREATE OR REPLACE FUNCTION pg_temp.sheet(p_week uuid, p_org uuid, p_publish boolean DEFAULT true)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.as_player(p_org);
    PERFORM session_generate_sheet(p_week, (SELECT version FROM sessions WHERE id = p_week));
    IF p_publish THEN
        PERFORM session_publish_sheet(p_week, (SELECT version FROM sessions WHERE id = p_week));
    END IF;
END $$;

-- 1. Every way out of a league cancels the yes, and nobody is paired with them.
DO $$
DECLARE f record; i int;
BEGIN
    f := pg_temp.mk('leaving 1');
    FOR i IN 2..7 LOOP PERFORM pg_temp.yes(f.o_w, f.o_p[i]); END LOOP;

    PERFORM pg_temp.as_player(f.o_p[2]); PERFORM league_leave(f.o_l);
    PERFORM pg_temp.as_player(f.o_p[3]); PERFORM season_withdraw(f.o_s);
    PERFORM pg_temp.as_player(f.o_p[1]);
    PERFORM league_remove_member((pg_temp.lm(f.o_l, f.o_p[4])).id, (pg_temp.lm(f.o_l, f.o_p[4])).version);
    PERFORM league_suspend_member((pg_temp.lm(f.o_l, f.o_p[5])).id, (pg_temp.lm(f.o_l, f.o_p[5])).version);

    ASSERT pg_temp.answer(f.o_w, f.o_p[2]) = 'declined', 'left the league: the yes must go';
    ASSERT pg_temp.answer(f.o_w, f.o_p[3]) = 'declined', 'left the season: the yes must go';
    ASSERT pg_temp.answer(f.o_w, f.o_p[4]) = 'declined', 'removed: the yes must go';
    ASSERT pg_temp.answer(f.o_w, f.o_p[5]) = 'declined', 'suspended: the yes must go';
    ASSERT pg_temp.answer(f.o_w, f.o_p[6]) = 'confirmed', 'the others keep theirs';
    ASSERT pg_temp.answer(f.o_w, f.o_p[8]) = 'pending', 'someone who has not answered is untouched';

    PERFORM pg_temp.sheet(f.o_w, f.o_p[1]);
    ASSERT (SELECT array_agg(u ORDER BY u) = ARRAY[f.o_p[6], f.o_p[7]]
              FROM (SELECT DISTINCT unnest(team_a_user_ids || team_b_user_ids) u
                      FROM session_matches WHERE session_id = f.o_w) x),
        'only players still in may be paired';

    -- Back in: they can answer again.
    PERFORM pg_temp.as_player(f.o_p[1]);
    PERFORM league_reinstate_member((pg_temp.lm(f.o_l, f.o_p[5])).id, (pg_temp.lm(f.o_l, f.o_p[5])).version);
    PERFORM pg_temp.yes(f.o_w, f.o_p[5]);
    ASSERT pg_temp.answer(f.o_w, f.o_p[5]) = 'confirmed', 'a reinstated player can say yes again';
    RAISE NOTICE 'ok 1 every exit cancels the yes';
END $$;

-- 2. A full week: the place goes to the next in line, never to someone who left.
DO $$
DECLARE f record; i int;
BEGIN
    f := pg_temp.mk('leaving 2', 0, 2);
    FOR i IN 2..5 LOOP PERFORM pg_temp.yes(f.o_w, f.o_p[i]); END LOOP;
    ASSERT pg_temp.answer(f.o_w, f.o_p[4]) = 'waitlisted' AND pg_temp.answer(f.o_w, f.o_p[5]) = 'waitlisted', 'two queued';
    PERFORM pg_temp.as_player(f.o_p[4]); PERFORM league_leave(f.o_l);
    PERFORM pg_temp.as_player(f.o_p[2]); PERFORM league_leave(f.o_l);
    ASSERT pg_temp.answer(f.o_w, f.o_p[4]) = 'declined', 'left while queued';
    ASSERT pg_temp.answer(f.o_w, f.o_p[5]) = 'confirmed', 'the next one still here moves up';
    RAISE NOTICE 'ok 2 the waitlist moves';
END $$;

-- 3. Already on the sheet: opponent and organizer told once; a played week stays.
DO $$
DECLARE f record; m session_matches; v_w2 sessions; v_gone uuid; v_opp uuid;
BEGIN
    f := pg_temp.mk('leaving 3');
    PERFORM pg_temp.yes(f.o_w, f.o_p[2]); PERFORM pg_temp.yes(f.o_w, f.o_p[3]);
    PERFORM pg_temp.sheet(f.o_w, f.o_p[1]);
    SELECT * INTO m FROM session_matches WHERE session_id = f.o_w;
    PERFORM session_record_score(m.id, 'a', '6-0 6-0', 'completed', m.version);
    ASSERT (SELECT status FROM sessions WHERE id = f.o_w) = 'completed', 'week 1 is over';

    PERFORM pg_temp.as_player(f.o_p[1]);
    SELECT * INTO v_w2 FROM session_create(f.o_s, 'Week 2', now() + interval '10 days');
    SELECT * INTO v_w2 FROM session_publish(v_w2.id, NULL, v_w2.version);
    PERFORM pg_temp.yes(v_w2.id, f.o_p[2]); PERFORM pg_temp.yes(v_w2.id, f.o_p[3]);
    PERFORM pg_temp.sheet(v_w2.id, f.o_p[1]);
    v_gone := f.o_p[2]; v_opp := f.o_p[3];

    PERFORM pg_temp.as_player(v_gone);
    PERFORM season_withdraw(f.o_s);
    PERFORM league_leave(f.o_l);
    ASSERT pg_temp.told(v_w2.id, v_opp, v_gone) = 1, 'the opponent is told once';
    ASSERT pg_temp.told(v_w2.id, f.o_p[1], v_gone) = 1, 'the organizer is told once';
    ASSERT pg_temp.told(v_w2.id, v_gone, v_gone) = 0, 'not the one who left';
    ASSERT pg_temp.told(f.o_w, v_opp, v_gone) = 0, 'nothing about a week already played';
    ASSERT pg_temp.answer(f.o_w, v_gone) = 'confirmed', 'a played week keeps its record';

    -- The organizer can still put someone else in.
    PERFORM pg_temp.yes(v_w2.id, f.o_p[4]);
    PERFORM pg_temp.as_player(f.o_p[1]);
    PERFORM session_swap_player(v_w2.id, (SELECT id FROM session_matches WHERE session_id = v_w2.id),
                                v_gone, f.o_p[4], (SELECT version FROM sessions WHERE id = v_w2.id));
    RAISE NOTICE 'ok 3 opponent and organizer told';
END $$;

-- 4. A sheet still in preparation: the organizer only.
DO $$
DECLARE f record;
BEGIN
    f := pg_temp.mk('leaving 4');
    PERFORM pg_temp.yes(f.o_w, f.o_p[2]); PERFORM pg_temp.yes(f.o_w, f.o_p[3]);
    PERFORM pg_temp.sheet(f.o_w, f.o_p[1], false);
    PERFORM pg_temp.as_player(f.o_p[2]); PERFORM league_leave(f.o_l);
    ASSERT pg_temp.told(f.o_w, f.o_p[1], f.o_p[2]) = 1, 'the organizer is told';
    ASSERT pg_temp.told(f.o_w, f.o_p[3], f.o_p[2]) = 0, 'the opponent has not seen the sheet';
    RAISE NOTICE 'ok 4 unpublished sheet';
END $$;

-- 5. Removed from the league after paying the season: the entry is refunded.
DO $$
DECLARE f record; v_removed uuid; v_left uuid; v_susp uuid; v_open uuid; v_stay uuid;
BEGIN
    f := pg_temp.mk('leaving 5', 5000);
    v_removed := pg_temp.pay(f.o_s, f.o_p[2]);
    v_left    := pg_temp.pay(f.o_s, f.o_p[3]);
    v_susp    := pg_temp.pay(f.o_s, f.o_p[4]);
    v_stay    := pg_temp.pay(f.o_s, f.o_p[5]);
    PERFORM pg_temp.as_player(f.o_p[6]);
    SELECT payment_id INTO v_open FROM season_begin_paid_enrollment(f.o_s);
    PERFORM pg_temp.yes(f.o_w, f.o_p[2]);

    PERFORM pg_temp.as_player(f.o_p[3]); PERFORM league_leave(f.o_l);
    PERFORM pg_temp.as_player(f.o_p[1]);
    PERFORM league_suspend_member((pg_temp.lm(f.o_l, f.o_p[4])).id, (pg_temp.lm(f.o_l, f.o_p[4])).version);
    PERFORM league_remove_member((pg_temp.lm(f.o_l, f.o_p[2])).id, (pg_temp.lm(f.o_l, f.o_p[2])).version);
    PERFORM league_remove_member((pg_temp.lm(f.o_l, f.o_p[6])).id, (pg_temp.lm(f.o_l, f.o_p[6])).version);

    ASSERT (SELECT array_agg(payment_id) = ARRAY[v_removed] FROM lt_cancel_refund_candidates()
             WHERE payment_id IN (v_removed, v_left, v_susp, v_stay)), 'only the removed player is refunded';
    ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = f.o_p[2] AND target_id = f.o_l
              AND type = 'league_member_rejected' AND payload ->> 'seasonId' = f.o_s::text), 'and told';
    ASSERT pg_temp.answer(f.o_w, f.o_p[2]) = 'declined', 'and out of the coming week';

    -- Removed while the payment sheet was open: a late payment buys nothing.
    PERFORM lt_finalize_paid_registration(v_open);
    ASSERT (SELECT status FROM season_members WHERE season_id = f.o_s AND user_id = f.o_p[6]) = 'withdrawn', 'no place';
    ASSERT (SELECT refund_due_at IS NOT NULL FROM lt_registration_payment WHERE id = v_open), 'all of it goes back';

    -- Suspended, then removed: refunded too.
    PERFORM pg_temp.as_player(f.o_p[1]);
    PERFORM league_remove_member((pg_temp.lm(f.o_l, f.o_p[4])).id, (pg_temp.lm(f.o_l, f.o_p[4])).version);
    ASSERT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() WHERE payment_id = v_susp), 'suspended then removed';

    -- Left the league first: the server still gives back what the rule allows.
    PERFORM pg_temp.as_player(f.o_p[3]);
    ASSERT (SELECT refundable_entry_cents FROM season_members sm, season_request_refund(sm.id, sm.version)
             WHERE sm.season_id = f.o_s AND sm.user_id = f.o_p[3]) = 5000, 'refund after leaving';
    RAISE NOTICE 'ok 5 removed players get their money back';
END $$;

-- 6. A closed season is not touched by a later removal.
DO $$
DECLARE f record; v_pay uuid;
BEGIN
    f := pg_temp.mk('leaving 6', 5000);
    v_pay := pg_temp.pay(f.o_s, f.o_p[2]);
    UPDATE seasons SET status = 'closed' WHERE id = f.o_s;
    PERFORM pg_temp.as_player(f.o_p[1]);
    PERFORM league_remove_member((pg_temp.lm(f.o_l, f.o_p[2])).id, (pg_temp.lm(f.o_l, f.o_p[2])).version);
    ASSERT NOT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() WHERE payment_id = v_pay), 'the season was played';
    RAISE NOTICE 'ok 6 closed season untouched';
END $$;

-- 7. A free season can be left before any yes, and joined again.
DO $$
DECLARE f record; r season_members;
BEGIN
    f := pg_temp.mk('leaving 7');
    PERFORM pg_temp.as_player(f.o_p[2]);
    ASSERT NOT EXISTS (SELECT 1 FROM season_members WHERE season_id = f.o_s AND user_id = f.o_p[2]), 'no row yet';
    SELECT * INTO r FROM season_withdraw(f.o_s);
    ASSERT r.status = 'withdrawn', 'out of the season';
    ASSERT NOT EXISTS (SELECT 1 FROM season_ranking_roster(f.o_s) x WHERE x.user_id = f.o_p[2]), 'off the list';
    ASSERT (pg_temp.lm(f.o_l, f.o_p[2])).status = 'active', 'still in the league';
    ASSERT pg_temp.answer(f.o_w, f.o_p[2]) = 'declined', 'no longer asked about the week';
    BEGIN
        PERFORM season_withdraw(f.o_s);
        RAISE EXCEPTION 'second withdrawal must be refused';
    EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'NOT_ENROLLED', SQLERRM; END;
    ASSERT (SELECT status FROM season_enroll(f.o_s)) = 'enrolled', 'and back in';

    -- Not a member: nothing to leave.
    PERFORM pg_temp.as_player(f.o_p[3]); PERFORM league_leave(f.o_l);
    BEGIN
        PERFORM season_withdraw(f.o_s);
        RAISE EXCEPTION 'a non-member must be refused';
    EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'NOT_ENROLLED', SQLERRM; END;

    -- Paid season nobody bought: same.
    f := pg_temp.mk('leaving 7b', 5000);
    PERFORM pg_temp.as_player(f.o_p[2]);
    BEGIN
        PERFORM season_withdraw(f.o_s);
        RAISE EXCEPTION 'not enrolled in a paid season';
    EXCEPTION WHEN OTHERS THEN ASSERT SQLERRM = 'NOT_ENROLLED', SQLERRM; END;
    RAISE NOTICE 'ok 7 free season';
END $$;

ROLLBACK;
