-- ============================================
-- Removing an invited player who has not paid, in a paid season
-- (remove_unpaid_season_invite migration)
--
--   1. The organizer can remove them. The notice never mentions a refund.
--   2. Only the organizer can, and it is no way in: they cannot join afterwards.
--   3. The payment guard still refuses every unpaid place.
--   4. While they are paying, removal is refused. Paid, then removed: refunded.
--   5. A payment that lands after a removal is given back whole.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/season_unpaid_invite_removal_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 4) x;
UPDATE profile SET preferred_locale = 'en-US' WHERE id = ANY ((SELECT p FROM ctx)::uuid[]);
UPDATE profile SET preferred_locale = 'fr-CA' WHERE id = (SELECT p[3] FROM ctx);
INSERT INTO player_stripe_account (player_id, stripe_account_id, charges_enabled)
SELECT p[1], 'acct_unpaid_invite', true FROM ctx ON CONFLICT (player_id) DO UPDATE SET charges_enabled = true;

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
$$;

CREATE FUNCTION pg_temp.err(p_user uuid, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_temp.act_as(p_user);
    EXECUTE p_sql;
    RETURN NULL;
EXCEPTION WHEN raise_exception THEN RETURN SQLERRM;
END $$;

-- Organizer p1, members p2 to p4, an open season at 15 $.
CREATE FUNCTION pg_temp.new_season() RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_l uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('Ligue Test', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE WHEN u = c.p[1] THEN 'organizer' ELSE 'member' END)::league_role, 'active' FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 'Printemps', 'open', current_date, current_date + 60, 1500, 'CAD') RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

-- Through the guard on purpose: an unpaid invitation is allowed.
CREATE FUNCTION pg_temp.invite(p_s uuid, p_user uuid) RETURNS uuid LANGUAGE sql AS $$
    INSERT INTO season_members (season_id, user_id, status, invited_by)
    SELECT p_s, p_user, 'pending', c.p[1] FROM ctx c RETURNING id;
$$;

CREATE FUNCTION pg_temp.remove_sql(p_m uuid) RETURNS text LANGUAGE sql AS $$
    SELECT format('SELECT season_remove_member(%L, %s)', id, version) FROM season_members WHERE id = p_m;
$$;

CREATE FUNCTION pg_temp.state(p_m uuid) RETURNS text LANGUAGE sql AS $$
    SELECT status::text FROM season_members WHERE id = p_m;
$$;

-- ------------------------------------------------------------ 1 and 2. removal
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_en uuid; v_fr uuid; v_err text; v_body text; v_n int;
BEGIN
    SELECT * INTO c FROM ctx;
    v_s := pg_temp.new_season();
    v_en := pg_temp.invite(v_s, c.p[2]);
    v_fr := pg_temp.invite(v_s, c.p[3]);

    v_err := pg_temp.err(c.p[2], pg_temp.remove_sql(v_en));
    ASSERT v_err = 'NOT_ORGANIZER', format('the invited player cannot do it: %s', v_err);
    v_err := pg_temp.err(c.p[4], pg_temp.remove_sql(v_en));
    ASSERT v_err = 'NOT_ORGANIZER', format('nor another member: %s', v_err);
    ASSERT pg_temp.state(v_en) = 'pending', 'still invited';

    v_err := pg_temp.err(c.p[1], pg_temp.remove_sql(v_en));
    ASSERT v_err IS NULL AND pg_temp.state(v_en) = 'disqualified', format('the organizer can: %s', v_err);
    v_err := pg_temp.err(c.p[1], pg_temp.remove_sql(v_fr));
    ASSERT v_err IS NULL AND pg_temp.state(v_fr) = 'disqualified', format('the organizer can: %s', v_err);

    SELECT count(*), min(body) INTO v_n, v_body FROM notification
     WHERE user_id = c.p[2] AND type = 'season_member_removed' AND payload ->> 'seasonId' = v_s::text;
    ASSERT v_n = 1 AND v_body = 'An organizer removed you from Printemps (Ligue Test).', format('one notice, no refund: %s, %s', v_n, v_body);
    SELECT count(*), min(body) INTO v_n, v_body FROM notification
     WHERE user_id = c.p[3] AND type = 'season_member_removed' AND payload ->> 'seasonId' = v_s::text;
    ASSERT v_n = 1 AND v_body = 'Un organisateur t''a retiré de Printemps (Ligue Test).', format('same in French: %s, %s', v_n, v_body);

    v_err := pg_temp.err(c.p[2], format('SELECT season_begin_paid_enrollment(%L)', v_s));
    ASSERT v_err = 'ENROLLMENT_REMOVED', format('removed, so no buying a place: %s', v_err);
END $$;

-- ------------------------------------------------------------ 3. the guard holds
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_m uuid; v_out uuid; v_err text; v_sql text;
BEGIN
    SELECT * INTO c FROM ctx;
    v_s := pg_temp.new_season();
    v_m := pg_temp.invite(v_s, c.p[2]);
    v_out := pg_temp.invite(v_s, c.p[3]);
    PERFORM pg_temp.act_as(c.p[1]);
    UPDATE season_members SET status = 'withdrawn' WHERE id = v_out;

    FOREACH v_sql IN ARRAY ARRAY[
        format('UPDATE season_members SET status = ''enrolled'' WHERE id = %L', v_m),
        format('UPDATE season_members SET invited_by = NULL WHERE id = %L', v_m),
        format('UPDATE season_members SET status = ''enrolled'' WHERE id = %L', v_out),
        format('UPDATE season_members SET status = ''disqualified'' WHERE id = %L', v_out),
        format('INSERT INTO season_members (season_id, user_id, status) VALUES (%L, %L, ''enrolled'')', v_s, c.p[4]),
        format('INSERT INTO season_members (season_id, user_id, status) VALUES (%L, %L, ''pending'')', v_s, c.p[4]),
        format('INSERT INTO season_members (season_id, user_id, status) VALUES (%L, %L, ''disqualified'')', v_s, c.p[4])
    ] LOOP
        v_err := pg_temp.err(c.p[1], v_sql);
        ASSERT v_err = 'PAYMENT_REQUIRED', format('unpaid, still refused: %s gave %s', v_sql, v_err);
    END LOOP;

    -- Removed is a dead end, not a step towards a place.
    v_err := pg_temp.err(c.p[1], pg_temp.remove_sql(v_m));
    ASSERT v_err IS NULL, format('removed: %s', v_err);
    v_err := pg_temp.err(c.p[1], format('UPDATE season_members SET status = ''enrolled'' WHERE id = %L', v_m));
    ASSERT v_err = 'PAYMENT_REQUIRED', format('removed then registered: %s', v_err);
    v_err := pg_temp.err(c.p[2], format('SELECT season_enroll(%L)', v_s));
    ASSERT v_err IS NOT NULL AND pg_temp.state(v_m) = 'disqualified', 'joining as if it were free is refused';
END $$;

-- A player has no direct way to the table.
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_m uuid; v_n int := 0;
BEGIN
    SELECT * INTO c FROM ctx;
    v_s := pg_temp.new_season();
    v_m := pg_temp.invite(v_s, c.p[2]);
    PERFORM pg_temp.act_as(c.p[2]);
    BEGIN
        SET LOCAL ROLE authenticated;
        UPDATE season_members SET status = 'disqualified' WHERE id = v_m;
        GET DIAGNOSTICS v_n = ROW_COUNT;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    RESET ROLE;
    ASSERT v_n = 0 AND pg_temp.state(v_m) = 'pending', 'no direct write for players';
END $$;

-- ------------------------------------------------------------ 4 and 5. a payment in progress
DO $$
DECLARE c ctx%ROWTYPE; v_s uuid; v_m uuid; v_pay uuid; v_err text; v_body text; v_p lt_registration_payment;
BEGIN
    SELECT * INTO c FROM ctx;
    v_s := pg_temp.new_season();
    v_m := pg_temp.invite(v_s, c.p[2]);
    PERFORM pg_temp.act_as(c.p[2]);
    SELECT payment_id INTO v_pay FROM season_begin_paid_enrollment(v_s);
    ASSERT pg_temp.state(v_m) = 'payment_pending', 'paying';

    v_err := pg_temp.err(c.p[1], pg_temp.remove_sql(v_m));
    ASSERT v_err = 'NOT_REMOVABLE', format('not while they pay: %s', v_err);
    ASSERT (SELECT status = 'pending' FROM lt_registration_payment WHERE id = v_pay), 'their payment is untouched';

    PERFORM lt_finalize_paid_registration(v_pay);
    ASSERT pg_temp.state(v_m) = 'enrolled', 'paid, so they have their place';
    v_err := pg_temp.err(c.p[1], pg_temp.remove_sql(v_m));
    ASSERT v_err IS NULL, format('removed once paid: %s', v_err);
    ASSERT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() WHERE payment_id = v_pay), 'and refunded';
    SELECT body INTO v_body FROM notification WHERE user_id = c.p[2] AND type = 'season_member_removed' AND payload ->> 'seasonId' = v_s::text;
    ASSERT v_body ~ '^Refund: ', format('and told so: %s', v_body);

    -- Should never happen: an open payment behind an invitation. It lands after the removal.
    v_s := pg_temp.new_season();
    v_m := pg_temp.invite(v_s, c.p[2]);
    PERFORM pg_temp.act_as(c.p[2]);
    SELECT payment_id INTO v_pay FROM season_begin_paid_enrollment(v_s);
    UPDATE season_members SET status = 'pending', invited_by = c.p[1] WHERE id = v_m;
    v_err := pg_temp.err(c.p[1], pg_temp.remove_sql(v_m));
    ASSERT v_err IS NULL, format('removed: %s', v_err);
    PERFORM lt_finalize_paid_registration(v_pay);
    SELECT * INTO v_p FROM lt_registration_payment WHERE id = v_pay;
    ASSERT v_p.status = 'cancelled' AND v_p.refund_due_at IS NOT NULL AND v_p.amount_charged_cents > 0,
        format('the whole payment goes back: %s', v_p.status);
    ASSERT pg_temp.state(v_m) = 'disqualified', 'and they have no place';
END $$;

ROLLBACK;
