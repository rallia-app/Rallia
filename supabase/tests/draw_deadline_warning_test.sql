-- ============================================
-- What organizers and players read when a paid tournament has no draw
-- (draw_deadline_warning migration)
--
--   1. The reminder gives the date the rule will really cancel on, and only when
--      the rule applies. An old stuck tournament is warned too.
--   2. Cancellation notices start with the refund, and mention the service fee
--      only when one was paid.
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/draw_deadline_warning_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx
SELECT array_agg(player_id ORDER BY player_id), min(sport_id::text)::uuid FROM (
    SELECT ps.player_id, ps.sport_id FROM player_sport ps JOIN sport ON sport.id = ps.sport_id
     WHERE sport.name = 'tennis' AND ps.is_active AND NOT public.is_admin(ps.player_id)
     ORDER BY ps.player_id LIMIT 7) x;

CREATE FUNCTION pg_temp.act_as(u uuid) RETURNS void LANGUAGE sql AS $$
    SELECT set_config('request.jwt.claims', CASE WHEN u IS NULL THEN '' ELSE jsonb_build_object('sub', u, 'role', 'authenticated')::text END, true);
$$;

CREATE FUNCTION pg_temp.new_tournament(p_start timestamptz, p_status text, p_policy text DEFAULT 'none')
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode, visibility,
        max_participants, start_date, end_date, registration_opens_at, registration_closes_at, entry_fee_cents, currency, refund_policy_kind)
    VALUES ('[TEST-RULES]', c.sport, c.p[1], p_status::tournament_status, 'singles', 'open', 'private', 4, p_start,
        p_start + interval '1 day', p_start - interval '9 days', p_start - interval '1 day', 1500, 'CAD', p_policy::refund_policy_kind_enum)
    RETURNING id INTO v;
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.new_season(p_policy text DEFAULT 'none') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE c ctx%ROWTYPE; v_l uuid; v uuid;
BEGIN
    SELECT * INTO c FROM ctx;
    SET LOCAL session_replication_role = replica;
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    VALUES ('[TEST-RULES]', c.sport, c.p[1], 'active', 'open', 'private') RETURNING id INTO v_l;
    INSERT INTO league_members (league_id, user_id, role, status)
    SELECT v_l, u, (CASE WHEN u = c.p[1] THEN 'organizer' ELSE 'member' END)::league_role, 'active' FROM unnest(c.p) u;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency, refund_policy_kind)
    VALUES (v_l, 's', 'open', current_date, current_date + 60, 1500, 'CAD', p_policy::refund_policy_kind_enum) RETURNING id INTO v;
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

CREATE FUNCTION pg_temp.speaks(p_user uuid, p_locale text) RETURNS void LANGUAGE sql AS $$
    UPDATE profile SET preferred_locale = p_locale::locale_enum WHERE id = p_user;
$$;

-- The reminder the organizer gets now, or NULL.
CREATE FUNCTION pg_temp.reminder(p_t uuid) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
    DELETE FROM notification WHERE target_id = p_t;
    UPDATE tournaments SET draw_nudged_at = NULL WHERE id = p_t;
    PERFORM lt_nudge_tournament_gates();
    SELECT body INTO v FROM notification WHERE target_id = p_t AND type = 'tournament_action_required';
    RETURN v;
END $$;

CREATE FUNCTION pg_temp.same(p_what text, p_got text, p_want text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_got IS DISTINCT FROM p_want THEN RAISE EXCEPTION E'%\n  got  %\n  want %', p_what, p_got, p_want; END IF;
END $$;

DO $$
DECLARE c ctx%ROWTYPE; v_t uuid; v_pay uuid; v_s uuid; v_long text := 'Tournoi des neiges de la rive nord, deuxième édition du simple mixte'; v text;
BEGIN
    SELECT * INTO c FROM ctx;
    -- Whatever this database already holds must stay out of the way.
    SET LOCAL session_replication_role = replica;
    UPDATE tournaments SET status = 'archived' WHERE status = 'registration_closed';
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM pg_temp.speaks(c.p[1], 'fr-CA');
    UPDATE feature_switch SET enabled = true, updated_at = '2026-12-01 12:00Z' WHERE key = 'cancel_undrawn_tournaments';

    -- 1. The date --------------------------------------------------------------
    v_t := pg_temp.new_tournament('2027-01-03 20:05-05', 'registration_closed');
    PERFORM pg_temp.entry(v_t, c.p[2], 'registered');
    v_pay := pg_temp.entry(v_t, c.p[3], 'registered');
    PERFORM pg_temp.same('fr', pg_temp.reminder(v_t),
        '[TEST-RULES] sera annulé le 10 janvier à 20 h 05 si son tableau n''est pas dans l''app, même si tu l''as fait sur papier. Les joueurs seront remboursés (sans les frais de service).');
    PERFORM pg_temp.speaks(c.p[1], 'en-US');
    PERFORM pg_temp.same('en', pg_temp.reminder(v_t),
        '[TEST-RULES] will be cancelled on January 10 at 8:05 PM if its draw isn''t in the app, even if you did it on paper. Players will be refunded (service fee not included).');

    -- Already stuck when the rule was turned on: 7 full days from that moment.
    UPDATE feature_switch SET updated_at = '2027-02-01 05:00Z' WHERE key = 'cancel_undrawn_tournaments';
    PERFORM pg_temp.same('stuck', pg_temp.reminder(v_t),
        '[TEST-RULES] will be cancelled on February 8 at 12:00 AM if its draw isn''t in the app, even if you did it on paper. Players will be refunded (service fee not included).');
    PERFORM pg_temp.speaks(c.p[1], 'fr-CA');
    v := pg_temp.reminder(v_t);
    ASSERT v LIKE '% le 8 février à 0 h si %', v;

    -- Ended weeks ago: warned all the same, because it will be cancelled.
    UPDATE feature_switch SET updated_at = now() WHERE key = 'cancel_undrawn_tournaments';
    UPDATE tournaments SET start_date = now() - interval '60 days', end_date = now() - interval '59 days' WHERE id = v_t;
    ASSERT pg_temp.reminder(v_t) LIKE '%sera annulé le%', 'an old stuck tournament is warned';
    ASSERT (SELECT (payload->>'cancelAt')::timestamptz FROM notification WHERE target_id = v_t) = now() + interval '7 days', 'same date as the rule';

    -- The date given is the date the job acts on, to the minute.
    UPDATE feature_switch SET updated_at = now() - interval '7 days' + interval '1 minute' WHERE key = 'cancel_undrawn_tournaments';
    ASSERT lt_cancel_undrawn_tournaments() = 0, 'a minute early: nothing';

    -- Too few entries.
    UPDATE feature_switch SET updated_at = '2026-12-01 12:00Z' WHERE key = 'cancel_undrawn_tournaments';
    UPDATE tournaments SET start_date = '2027-01-03 20:05-05', end_date = '2027-01-04 20:05-05' WHERE id = v_t;
    UPDATE tournament_registrations SET status = 'withdrawn' WHERE tournament_id = v_t AND user_id = c.p[3];
    PERFORM pg_temp.same('short', pg_temp.reminder(v_t),
        '[TEST-RULES] sera annulé le 10 janvier à 20 h 05 s''il n''a toujours pas de tableau : 1 inscription, il en faut 2. Rouvre les inscriptions ou repousse les dates. Les joueurs seront remboursés (sans les frais de service).');
    UPDATE tournament_registrations SET status = 'registered' WHERE tournament_id = v_t;

    -- Pools.
    SET LOCAL session_replication_role = replica;
    UPDATE tournaments SET bracket_type = 'pool_knockout', max_participants = 8, pool_size = 4, qualifiers_per_pool = 2 WHERE id = v_t;
    PERFORM pg_temp.same('pools short', pg_temp.reminder(v_t),
        '[TEST-RULES] sera annulé le 10 janvier à 20 h 05 s''il n''a toujours pas de poules : 2 inscriptions, il en faut 6. Rouvre les inscriptions ou repousse les dates. Les joueurs seront remboursés (sans les frais de service).');
    INSERT INTO tournament_registrations (tournament_id, user_id, status) SELECT v_t, c.p[i], 'registered' FROM generate_series(4, 7) i;
    PERFORM pg_temp.same('pools', pg_temp.reminder(v_t),
        '[TEST-RULES] sera annulé le 10 janvier à 20 h 05 si ses poules ne sont pas dans l''app, même si tu les as faites sur papier. Les joueurs seront remboursés (sans les frais de service).');
    DELETE FROM tournament_registrations WHERE tournament_id = v_t AND user_id = ANY (c.p[4:7]);
    UPDATE tournaments SET bracket_type = 'single_elimination', max_participants = 4, pool_size = NULL, qualifiers_per_pool = NULL WHERE id = v_t;
    SET LOCAL session_replication_role = DEFAULT;

    -- No service fee paid: not mentioned. Nobody paid: no refund announced.
    SET LOCAL session_replication_role = replica;
    UPDATE lt_registration_payment SET service_fee_cents = 0, fee_tax_cents = 0, amount_charged_cents = 1500 WHERE organizer_id = c.p[1];
    ASSERT pg_temp.reminder(v_t) LIKE '%Les joueurs seront remboursés.', 'no service fee, no mention';
    UPDATE lt_registration_payment SET status = 'refunded', refund_amount_cents = 1500 WHERE organizer_id = c.p[1];
    ASSERT pg_temp.reminder(v_t) LIKE '%sur papier.', 'nothing to refund, nothing promised';
    UPDATE lt_registration_payment SET status = 'succeeded', refund_amount_cents = 0, service_fee_cents = 75, fee_tax_cents = 11, amount_charged_cents = 1586
     WHERE organizer_id = c.p[1];
    SET LOCAL session_replication_role = DEFAULT;

    -- The rule does not apply: the plain reminder, as before.
    UPDATE tournaments SET start_date = now() + interval '1 day', end_date = now() + interval '2 days' WHERE id = v_t;
    UPDATE feature_switch SET enabled = false WHERE key = 'cancel_undrawn_tournaments';
    PERFORM pg_temp.same('switch off', pg_temp.reminder(v_t), '[TEST-RULES] : inscriptions fermées (2). Tu peux tirer le tableau.');
    UPDATE tournaments SET start_date = now() - interval '60 days', end_date = now() - interval '59 days' WHERE id = v_t;
    ASSERT pg_temp.reminder(v_t) IS NULL, 'switch off and long over: silent, as before';
    UPDATE feature_switch SET enabled = true WHERE key = 'cancel_undrawn_tournaments';
    SET LOCAL session_replication_role = replica;
    UPDATE tournaments SET start_date = now() + interval '1 day', end_date = now() + interval '2 days', entry_fee_cents = 0 WHERE id = v_t;
    PERFORM pg_temp.same('free', pg_temp.reminder(v_t), '[TEST-RULES] : inscriptions fermées (2). Tu peux tirer le tableau.');
    UPDATE tournaments SET entry_fee_cents = 1500, status = 'registration_open' WHERE id = v_t;
    ASSERT pg_temp.reminder(v_t) IS NULL, 'sign-up still open: nothing';

    -- 2. The cancellation ---------------------------------------------------------
    UPDATE tournaments SET status = 'registration_closed', name = v_long, start_date = now() - interval '8 days', end_date = now() - interval '7 days' WHERE id = v_t;
    UPDATE lt_registration_payment SET credit_applied_cents = 500, amount_charged_cents = 1086 WHERE id = v_pay;
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM pg_temp.speaks(c.p[2], 'fr-CA');
    PERFORM pg_temp.speaks(c.p[3], 'en-US');
    ASSERT lt_cancel_undrawn_tournaments() = 1, 'cancelled';
    PERFORM pg_temp.same('organizer', (SELECT body FROM notification WHERE target_id = v_t AND user_id = c.p[1] AND type = 'tournament_cancelled'),
        'Remboursement de 2 inscriptions : 25,00' || chr(160) || '$, plus 5,00' || chr(160) || '$ en crédit (sans les frais de service). ' || v_long || ' n''avait aucun tableau 7 jours après le début prévu.');
    PERFORM pg_temp.same('player fr', (SELECT body FROM notification WHERE target_id = v_t AND user_id = c.p[2]),
        'Remboursement : 15,00' || chr(160) || '$ (sans les frais de service). ' || v_long || ' a été annulé : aucun tableau n''a été publié à temps.');
    PERFORM pg_temp.same('player en', (SELECT body FROM notification WHERE target_id = v_t AND user_id = c.p[3]),
        'Refund: $10.00, plus $5.00 in credit (service fee not included). ' || v_long || ' has been cancelled: no draw was published in time.');

    -- A season closed with nothing played, one entry.
    v_s := pg_temp.new_season();
    PERFORM pg_temp.entry(v_s, c.p[2], 'enrolled');
    PERFORM pg_temp.speaks(c.p[1], 'en-US');
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM season_close(v_s, 1);
    PERFORM pg_temp.act_as(NULL);
    PERFORM pg_temp.same('season organizer', (SELECT body FROM notification WHERE target_id = v_s AND user_id = c.p[1]),
        'Refund for 1 entry: $15.00 (service fees not included). No game was played in [TEST-RULES] · s.');
    PERFORM pg_temp.same('season player', (SELECT body FROM notification WHERE target_id = v_s AND user_id = c.p[2]),
        'Remboursement : 15,00' || chr(160) || '$ (sans les frais de service). [TEST-RULES] : s a été annulée : aucune partie n''a été jouée.');

    -- Cancelled by hand, nothing paid: no refund in front.
    v_t := pg_temp.new_tournament(now() + interval '9 days', 'registration_open');
    SET LOCAL session_replication_role = replica;
    INSERT INTO tournament_registrations (tournament_id, user_id, status) VALUES (v_t, c.p[2], 'registered');
    SET LOCAL session_replication_role = DEFAULT;
    PERFORM pg_temp.act_as(c.p[1]);
    PERFORM tournament_cancel(v_t, 'Pluie', 1);
    PERFORM pg_temp.act_as(NULL);
    PERFORM pg_temp.same('nothing paid', (SELECT body FROM notification WHERE target_id = v_t AND user_id = c.p[2]), '[TEST-RULES] a été annulé : Pluie.');
END $$;

ROLLBACK;

\echo draw_deadline_warning_test: OK
