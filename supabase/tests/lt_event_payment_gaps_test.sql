-- ============================================
-- Event payments: late payers, retries, hand-made refunds, restricted organizers
-- (event_payment_gaps migration)
--
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_event_payment_gaps_test.sql
-- ============================================

BEGIN;

CREATE TEMP TABLE ctx (org uuid, p uuid[], sport uuid) ON COMMIT DROP;
INSERT INTO ctx SELECT v[1], v[2:9], s FROM (
    SELECT array_agg(player_id) AS v, min(sport_id::text)::uuid AS s FROM (
        SELECT player_id, sport_id FROM player_sport
         WHERE sport_id = (SELECT id FROM sport WHERE name = 'tennis') AND is_active
           AND NOT public.is_admin(player_id) ORDER BY player_id LIMIT 9) x) y;

CREATE FUNCTION pg_temp.event(p_status text DEFAULT 'registration_open', p_max int DEFAULT 4) RETURNS uuid
LANGUAGE sql AS $$
    INSERT INTO tournaments (name, sport_id, organizer_id, status, entry_format, registration_mode,
                             visibility, max_participants, start_date, end_date,
                             registration_opens_at, registration_closes_at, entry_fee_cents, currency)
    SELECT '[TEST-GAPS]', sport, org, p_status::tournament_status, 'singles', 'approval', 'private', p_max,
           now() + interval '7 days', now() + interval '8 days', now() - interval '1 day',
           now() + interval '5 days', 1500, 'CAD' FROM ctx RETURNING id
$$;
CREATE FUNCTION pg_temp.season(p_status text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v_l uuid; v_s uuid;
BEGIN
    INSERT INTO leagues (name, sport_id, organizer_id, status, join_mode, visibility)
    SELECT '[TEST-GAPS]', sport, org, 'active', 'open', 'private' FROM ctx RETURNING id INTO v_l;
    INSERT INTO seasons (league_id, name, status, start_date, end_date, entry_fee_cents, currency)
    VALUES (v_l, 's', p_status::season_status, current_date, current_date + 30, 1500, 'CAD') RETURNING id INTO v_s;
    RETURN v_s;
END $$;
-- One entry with its ledger row, written as the begin RPCs leave it.
CREATE FUNCTION pg_temp.entry(p_event uuid, p_n int, p_slot text DEFAULT 'payment_pending',
                              p_status text DEFAULT 'pending', p_invited boolean DEFAULT false,
                              p_hold interval DEFAULT '10 minutes') RETURNS uuid
LANGUAGE plpgsql AS $$
DECLARE c ctx; v_r uuid; v_m uuid; v_id uuid := gen_random_uuid(); v_season boolean;
BEGIN
    SELECT * INTO c FROM ctx;
    v_season := EXISTS (SELECT 1 FROM seasons WHERE id = p_event);
    SET LOCAL session_replication_role = replica;
    IF v_season THEN
        INSERT INTO season_members (season_id, user_id, status)
        VALUES (p_event, c.p[p_n], p_slot::season_member_status) RETURNING id INTO v_m;
    ELSE
        INSERT INTO tournament_registrations (tournament_id, user_id, status, invited_by)
        VALUES (p_event, c.p[p_n], p_slot::registration_status, CASE WHEN p_invited THEN c.org END)
        RETURNING id INTO v_r;
        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES ('registration', v_r, 'begin_paid_registration', c.p[p_n],
                jsonb_build_object('payment_id', v_id, 'invite_accept', p_invited));
    END IF;
    INSERT INTO lt_registration_payment (id, tournament_registration_id, season_id, season_user_id,
        payer_user_id, organizer_id, entry_cents, service_fee_cents, fee_tax_cents, fee_payer,
        amount_charged_cents, organizer_amount_cents, payout_timing, status, expires_at)
    VALUES (v_id, v_r, CASE WHEN v_season THEN p_event END, v_m, c.p[p_n], c.org, 1500, 75, 11,
            'player_pays', 1586, 1500, 'hold_until_event_end', p_status::lt_payment_status_enum, now() + p_hold);
    SET LOCAL session_replication_role = DEFAULT;
    RETURN v_id;
END $$;
CREATE FUNCTION pg_temp.slot(p_payment uuid) RETURNS text LANGUAGE sql AS $$
    SELECT COALESCE((SELECT r.status::text FROM tournament_registrations r WHERE r.id = p.tournament_registration_id),
                    (SELECT m.status::text FROM season_members m WHERE m.id = p.season_user_id))
      FROM lt_registration_payment p WHERE p.id = p_payment
$$;

DO $$
DECLARE c ctx; ev uuid; a uuid; b uuid; f record; p lt_registration_payment; r record; v_st text; v_n int; v_err text;
BEGIN
    SELECT * INTO c FROM ctx;

    -- Credit: leaves 50 cents or more, or covers everything.
    ASSERT credit_band_cap(1000, 1035, 0) = 985, 'credit leaves a charge Stripe refuses';
    ASSERT credit_band_cap(1000, 1500, 0) = 1000 AND credit_band_cap(2000, 1500, 0) = 1500
       AND credit_band_cap(1500, 1586, 86) = 1500 AND credit_band_cap(1580, 1586, 86) = 1500
       AND credit_band_cap(30, 40, 0) = 0, 'credit band';

    -- A payment that lands once the event cannot take the player any more.
    FOREACH v_st IN ARRAY ARRAY['in_progress', 'completed', 'cancelled', 'archived'] LOOP
        a := pg_temp.entry(pg_temp.event(v_st), 1);
        SELECT * INTO f FROM lt_finalize_paid_registration(a);
        SELECT * INTO p FROM lt_registration_payment WHERE id = a;
        ASSERT NOT f.seated AND p.status = 'cancelled' AND p.refund_due_at IS NOT NULL
           AND pg_temp.slot(a) = 'withdrawn', 'paid too late: ' || v_st;
    END LOOP;
    FOREACH v_st IN ARRAY ARRAY['closed', 'cancelled'] LOOP
        a := pg_temp.entry(pg_temp.season(v_st), 1);
        SELECT * INTO f FROM lt_finalize_paid_registration(a);
        SELECT * INTO p FROM lt_registration_payment WHERE id = a;
        ASSERT NOT f.seated AND p.refund_due_at IS NOT NULL AND pg_temp.slot(a) = 'withdrawn', 'season ' || v_st;
    END LOOP;
    -- Normal path: open, closed without a draw, open season.
    FOREACH ev IN ARRAY ARRAY[pg_temp.event(), pg_temp.event('registration_closed'), pg_temp.season('open')] LOOP
        a := pg_temp.entry(ev, 1);
        SELECT * INTO f FROM lt_finalize_paid_registration(a);
        ASSERT f.seated AND pg_temp.slot(a) IN ('registered', 'enrolled'), 'the normal path must seat';
        SELECT * INTO f FROM lt_finalize_paid_registration(a);
        ASSERT f.already_seated AND NOT f.seated, 'a repeat changes nothing';
    END LOOP;

    -- The last place: hold over and taken by someone else, or still free.
    ev := pg_temp.event('registration_open', 4);
    a := pg_temp.entry(ev, 1, 'payment_pending', 'pending', false, '-1 minute');
    PERFORM pg_temp.entry(ev, 2, 'registered', 'succeeded'), pg_temp.entry(ev, 3, 'registered', 'succeeded');
    ASSERT private.lt_places_taken(ev, (SELECT tournament_registration_id FROM lt_registration_payment WHERE id = a)) = 2, 'places taken';
    b := pg_temp.entry(ev, 4, 'pending', 'cancelled', true);
    PERFORM pg_temp.entry(ev, 5);
    SELECT * INTO f FROM lt_finalize_paid_registration(a);
    ASSERT NOT f.seated AND pg_temp.slot(a) = 'withdrawn', 'one player over the limit';

    -- A checkout that ends unpaid.
    ev := pg_temp.event();
    a := pg_temp.entry(ev, 1, 'payment_pending', 'pending', true);
    ASSERT lt_release_unpaid_slot(a) AND pg_temp.slot(a) = 'pending', 'the invitation comes back';
    SELECT * INTO p FROM lt_registration_payment WHERE id = a;
    ASSERT p.status = 'cancelled' AND p.refund_due_at IS NULL, 'nothing is owed';
    ASSERT NOT lt_release_unpaid_slot(a) AND pg_temp.slot(a) = 'pending', 'a repeat keeps the invitation';
    b := pg_temp.entry(ev, 2);
    ASSERT lt_release_unpaid_slot(b) AND pg_temp.slot(b) = 'withdrawn', 'without an invitation the place is freed';
    b := pg_temp.entry(ev, 3, 'registered', 'succeeded');
    ASSERT NOT lt_release_unpaid_slot(b) AND pg_temp.slot(b) = 'registered', 'a paid entry is never released';
    a := pg_temp.entry(ev, 4, 'payment_pending', 'cancelled');
    b := pg_temp.entry(ev, 5);
    UPDATE lt_registration_payment
       SET tournament_registration_id = (SELECT tournament_registration_id FROM lt_registration_payment WHERE id = a)
     WHERE id = b;
    ASSERT NOT lt_release_unpaid_slot(a) AND pg_temp.slot(a) = 'payment_pending', 'an old attempt never frees the new one';
    a := pg_temp.entry(pg_temp.season('open'), 1);
    ASSERT lt_release_unpaid_slot(a) AND pg_temp.slot(a) = 'withdrawn', 'season place freed';

    -- Refunds made by hand in Stripe.
    ev := pg_temp.event();
    a := pg_temp.entry(ev, 1, 'registered', 'succeeded');
    SELECT * INTO r FROM lt_record_outside_refund(a, 500);
    SELECT * INTO p FROM lt_registration_payment WHERE id = a;
    ASSERT r.status = 'partially_refunded' AND r.still_in AND p.refund_amount_cents = 500
       AND lt_unpaid_share_cents(p) = 1000, 'part given back: $5 of $15';
    SELECT count(*) INTO v_n FROM lt_record_outside_refund(a, 500);
    ASSERT v_n = 0, 'known already';
    SELECT * INTO r FROM lt_record_outside_refund(a, 1500);
    SELECT * INTO p FROM lt_registration_payment WHERE id = a;
    ASSERT r.status = 'refunded' AND NOT r.still_in AND pg_temp.slot(a) = 'withdrawn'
       AND lt_unpaid_share_cents(p) = 0, 'then the rest';
    b := pg_temp.entry(ev, 2, 'registered', 'succeeded');
    UPDATE lt_registration_payment SET settling_until = now() + interval '5 minutes' WHERE id = b;
    SELECT count(*) INTO v_n FROM lt_record_outside_refund(b, 1500);
    ASSERT v_n = 0, 'left alone while another job holds it';
    a := pg_temp.entry(pg_temp.event('in_progress'), 1, 'registered', 'succeeded');
    SELECT * INTO r FROM lt_record_outside_refund(a, 1586);
    ASSERT r.status = 'refunded' AND r.still_in AND pg_temp.slot(a) = 'registered', 'nobody is pulled out of a draw';
    a := pg_temp.entry(pg_temp.season('open'), 1, 'enrolled', 'succeeded');
    SELECT * INTO r FROM lt_record_outside_refund(a, 1500);
    ASSERT r.status = 'refunded' AND pg_temp.slot(a) = 'withdrawn', 'season entry';

    -- Restricted organizer: one alert, one notice a week.
    DELETE FROM notification WHERE user_id = c.org AND type = 'payouts_setup_required';
    ASSERT lt_report_restricted_organizer(c.org) AND lt_report_restricted_organizer(c.org), 'reported';
    SELECT count(*) INTO v_n FROM notification WHERE user_id = c.org AND type = 'payouts_setup_required';
    ASSERT v_n = 1, 'one notice';
    ASSERT EXISTS (SELECT 1 FROM lt_payment_alert WHERE key = 'organizer_restricted:' || c.org), 'team alert';
    ASSERT NOT lt_report_restricted_organizer(gen_random_uuid()), 'nothing open, nothing to say';

    -- Server only.
    SELECT count(*) INTO v_n FROM pg_proc x
     WHERE x.proname IN ('lt_release_unpaid_slot', 'lt_record_outside_refund', 'lt_report_restricted_organizer',
                         'lt_finalize_paid_registration', 'lt_places_taken')
       AND (has_function_privilege('anon', x.oid, 'EXECUTE') OR has_function_privilege('authenticated', x.oid, 'EXECUTE'));
    ASSERT v_n = 0, 'players must not call these';
    RAISE NOTICE 'lt_event_payment_gaps_test: all assertions passed';
END $$;

ROLLBACK;
