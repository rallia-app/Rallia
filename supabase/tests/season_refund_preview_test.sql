-- ============================================
-- The refund an organizer is shown matches the refund that is made
-- (season_removal_refund_preview migration)
--
-- Cancelling a season and removing a player both give the whole entry back,
-- whatever the refund policy. Card, Rallia credit, lost disputes, entries
-- already paid out, free seasons and access are covered.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/season_refund_preview_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 5) x;

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub', u, 'role', 'authenticated')::text END, true);
$$;

CREATE FUNCTION pg_temp.new_season(p_policy text DEFAULT 'none') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_l uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-REFUND]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE WHEN u = c.p[1] THEN 'organizer' ELSE 'member' END)::league_role, 'active' FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency, refund_policy_kind, refund_partial_bps)
    VALUES (v_l, 's', 'open', current_date, current_date + 60, 1500, 'CAD', p_policy::refund_policy_kind_enum,
        CASE WHEN p_policy = 'partial' THEN 5000 END) RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

-- A paid entry in the given state.
CREATE FUNCTION pg_temp.entry(p_ev uuid, p_user uuid, p_slot text, p_pay text DEFAULT 'succeeded', p_refunded int DEFAULT 0)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_season boolean; v_slot uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    v_season := EXISTS (SELECT 1 FROM seasons WHERE id = p_ev);
    SET LOCAL session_replication_role = replica;
    IF v_season THEN
        INSERT INTO season_members (season_id, user_id, status) VALUES (p_ev, p_user, p_slot::season_member_status) RETURNING id INTO v_slot;
    ELSE
        INSERT INTO tournament_registrations (tournament_id, user_id, status)
        VALUES (p_ev, p_user, p_slot::registration_status) RETURNING id INTO v_slot;
    END IF;
    INSERT INTO lt_registration_payment (tournament_registration_id, season_user_id, season_id, payer_user_id, organizer_id,
        entry_cents, service_fee_cents, fee_tax_cents, fee_payer, amount_charged_cents, organizer_amount_cents,
        payout_timing, status, refund_amount_cents, stripe_payment_intent_id)
    VALUES (CASE WHEN NOT v_season THEN v_slot END, CASE WHEN v_season THEN v_slot END, CASE WHEN v_season THEN p_ev END,
        p_user, c.p[1], 1500, 75, 11, 'player_pays', 1586, 1500, 'hold_until_event_end', p_pay::lt_payment_status_enum,
        p_refunded, 'pi_rules_' || gen_random_uuid()) RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.owed(p_pay uuid) RETURNS int LANGUAGE sql AS $$
    SELECT entry_cents FROM lt_cancel_refund_candidates() WHERE payment_id = p_pay;
$$;

CREATE FUNCTION pg_temp.shown(p_season uuid, p_user uuid) RETURNS bigint LANGUAGE sql AS $$
    SELECT card_cents FROM season_removal_refund_preview(p_season, p_user);
$$;

-- ------------------------------------------------------------ remove from the season
DO $$
DECLARE c ctx%ROWTYPE; v_policy text; v_s uuid; v_pay uuid; v_sm season_members; v_shown bigint;
BEGIN
    SELECT * INTO c FROM ctx;
    FOREACH v_policy IN ARRAY ARRAY['none', 'partial', 'full'] LOOP
        PERFORM pg_temp.act_as(NULL);
        v_s := pg_temp.new_season(v_policy);
        v_pay := pg_temp.entry(v_s, c.p[2], 'enrolled');
        PERFORM pg_temp.act_as(c.p[1]);
        v_shown := pg_temp.shown(v_s, c.p[2]);
        ASSERT v_shown = 1500, format('policy %s: %s cents shown', v_policy, v_shown);
        SELECT * INTO v_sm FROM season_members WHERE season_id = v_s AND user_id = c.p[2];
        PERFORM season_remove_member(v_sm.id, v_sm.version);
        ASSERT pg_temp.owed(v_pay) = v_shown, format('policy %s: what is refunded is what was shown', v_policy);
        ASSERT pg_temp.shown(v_s, c.p[2]) = 0, 'already removed: nothing more to announce';
    END LOOP;
END $$;

-- ------------------------------------------------------------ remove from the league
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_pay uuid; v_lm league_members; v_shown bigint;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    v_pay := pg_temp.entry(v_s, c.p[2], 'enrolled');
    PERFORM pg_temp.act_as(c.p[1]);
    v_shown := pg_temp.shown(v_s, c.p[2]);
    SELECT lm.* INTO v_lm FROM league_members lm JOIN seasons s ON s.league_id = lm.league_id
     WHERE s.id = v_s AND lm.user_id = c.p[2];
    PERFORM league_remove_member(v_lm.id, v_lm.version);
    ASSERT v_shown = 1500 AND pg_temp.owed(v_pay) = v_shown, 'leaving the league refunds what was shown';
END $$;

-- ------------------------------------------------------------ cancel the season
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_a uuid; v_b uuid; v_pv record;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    v_a := pg_temp.entry(v_s, c.p[2], 'enrolled');
    v_b := pg_temp.entry(v_s, c.p[3], 'enrolled');
    PERFORM pg_temp.act_as(c.p[1]);
    SELECT * INTO v_pv FROM season_close_preview(v_s);
    PERFORM season_cancel(v_s, NULL, 1);
    ASSERT v_pv.paid_count = 2 AND v_pv.card_cents = pg_temp.owed(v_a) + pg_temp.owed(v_b),
        format('cancelling refunds what the dialog showed: %s', v_pv);
END $$;

-- ------------------------------------------------------------ cancel just after a removal
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_stay uuid; v_gone uuid; v_out uuid; v_pv record; v_se seasons;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    v_gone := pg_temp.entry(v_s, c.p[2], 'enrolled');
    v_stay := pg_temp.entry(v_s, c.p[3], 'enrolled');
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM season_remove_member(id, version) FROM season_members WHERE season_id = v_s AND user_id = c.p[2];
    SELECT * INTO v_pv FROM season_close_preview(v_s);
    ASSERT v_pv.will_refund AND v_pv.paid_count = 1 AND v_pv.card_cents = 1500, format('only who is still in: %s', v_pv);
    PERFORM season_cancel(v_s, NULL, 1);
    ASSERT pg_temp.owed(v_gone) = 1500 AND pg_temp.owed(v_stay) = 1500, 'both still get their money';

    -- Entry already paid out to the organizer: a removal gives nothing back, cancelling does.
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    v_out := pg_temp.entry(v_s, c.p[2], 'disqualified');
    UPDATE lt_registration_payment SET stripe_payout_id = 'po_small', released_at = now() WHERE id = v_out;
    PERFORM pg_temp.act_as(c.p[1]);
    SELECT * INTO v_pv FROM season_close_preview(v_s);
    ASSERT v_pv.paid_count = 1 AND v_pv.card_cents = 1500, format('refunded by the cancellation only: %s', v_pv);

    -- Only removed players had paid: the season just closes, their refund goes on.
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    v_gone := pg_temp.entry(v_s, c.p[2], 'enrolled');
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM season_remove_member(id, version) FROM season_members WHERE season_id = v_s AND user_id = c.p[2];
    SELECT * INTO v_pv FROM season_close_preview(v_s);
    ASSERT NOT v_pv.will_refund AND v_pv.paid_count = 0 AND v_pv.card_cents = 0, format('nobody else to refund: %s', v_pv);
    v_se := season_close(v_s, 1);
    ASSERT v_se.status = 'closed' AND pg_temp.owed(v_gone) = 1500, 'closed, and the removed player is still refunded';
END $$;

DO $$
DECLARE c ctx%ROWTYPE; v_t uuid; v_stay uuid; v_gone uuid; v_pv record;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility,
        max_participants, start_date, end_date, registration_opens_at, registration_closes_at, entry_fee_cents, currency, refund_policy_kind)
    VALUES ('[TEST-REFUND]', c.sport, c.p[1], 'registration_open', 'singles', 'open', 'private', 4, now() + interval '9 days',
        now() + interval '10 days', now() - interval '1 day', now() + interval '8 days', 1500, 'CAD', 'none')
    RETURNING id INTO v_t;
    SET LOCAL session_replication_role = DEFAULT;
    v_gone := pg_temp.entry(v_t, c.p[2], 'registered');
    v_stay := pg_temp.entry(v_t, c.p[3], 'registered');
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM tournament_remove_registration(id, version) FROM tournament_registrations WHERE tournament_id = v_t AND user_id = c.p[2];
    SELECT * INTO v_pv FROM lt_cancel_refund_preview(v_t);
    ASSERT v_pv.paid_count = 1 AND v_pv.card_cents = 1500, format('tournament, only who is still in: %s', v_pv);

    -- Out mid-pool: nothing back for the removal, the cancellation refunds them.
    UPDATE tournament_registrations SET forfeited_at = now() WHERE tournament_id = v_t AND user_id = c.p[2];
    SELECT * INTO v_pv FROM lt_cancel_refund_preview(v_t);
    ASSERT v_pv.paid_count = 2 AND v_pv.card_cents = 3000, format('tournament, out mid-pool: %s', v_pv);
END $$;

-- ------------------------------------------------------------ credit, lost dispute, paid out, free, left
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_pay uuid; v_pv record;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    v_pay := pg_temp.entry(v_s, c.p[2], 'enrolled');
    UPDATE lt_registration_payment SET credit_applied_cents = 500, amount_charged_cents = 1086 WHERE id = v_pay;
    PERFORM pg_temp.act_as(c.p[1]);
    SELECT * INTO v_pv FROM season_removal_refund_preview(v_s, c.p[2]);
    ASSERT v_pv.card_cents = 1000 AND v_pv.credit_cents = 500 AND v_pv.currency = 'CAD', format('credit: %s', v_pv);

    UPDATE lt_registration_payment SET credit_applied_cents = 0, dispute_status = 'lost' WHERE id = v_pay;
    ASSERT pg_temp.shown(v_s, c.p[2]) = 0, 'the bank already took it back';

    UPDATE lt_registration_payment SET dispute_status = NULL WHERE id = v_pay;
    UPDATE season_members SET status = 'withdrawn' WHERE season_id = v_s AND user_id = c.p[2];
    ASSERT pg_temp.shown(v_s, c.p[2]) = 0, 'a player who left cannot be removed';
    ASSERT pg_temp.shown(v_s, c.p[3]) = 0, 'a player who never paid';
END $$;

-- ------------------------------------------------------------ access
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_err text;
BEGIN
    SELECT * INTO c FROM ctx;
    PERFORM pg_temp.act_as(NULL);
    v_s := pg_temp.new_season('none');
    PERFORM pg_temp.entry(v_s, c.p[2], 'enrolled');
    PERFORM pg_temp.act_as(c.p[3]);
    BEGIN
        PERFORM pg_temp.shown(v_s, c.p[2]);
    EXCEPTION WHEN OTHERS THEN v_err := SQLERRM;
    END;
    ASSERT v_err = 'NOT_ORGANIZER', format('another player reads the amounts: %s', v_err);
    ASSERT NOT has_function_privilege('anon', 'public.season_removal_refund_preview(uuid, uuid)', 'EXECUTE'), 'no guests';
    ASSERT has_function_privilege('authenticated', 'public.season_removal_refund_preview(uuid, uuid)', 'EXECUTE'), 'signed-in';
END $$;

ROLLBACK;
