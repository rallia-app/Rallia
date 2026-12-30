-- ============================================
-- Account deletion during an active event: leaving, handing over, cancelling
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion_events_test.sql
--
-- One transaction, ROLLBACK at the end: nothing is sent, no payment is touched.
-- ============================================

BEGIN;

CREATE TEMP TABLE ev (k text PRIMARY KEY, id uuid) ON COMMIT DROP;
CREATE FUNCTION pg_temp.e(p_k text) RETURNS uuid LANGUAGE sql AS $$ SELECT id FROM ev WHERE k = p_k $$;

CREATE FUNCTION pg_temp.person(p_name text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users (id, email, instance_id, aud, role)
  VALUES (v, 'events-' || v || '@example.test', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
  INSERT INTO player (id) VALUES (v) ON CONFLICT DO NOTHING;
  UPDATE profile SET first_name = p_name, account_status = 'active' WHERE id = v;
  RETURN v;
END $$;

CREATE FUNCTION pg_temp.tour(p_k text, p_org uuid, p_status text, p_policy text DEFAULT 'full', p_bps int DEFAULT NULL,
                             p_cutoff timestamptz DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
  INSERT INTO tournaments (name, sport_id, max_participants, start_date, end_date, organizer_id, status, entry_fee_cents,
                           refund_policy_kind, refund_partial_bps, refund_cutoff_at, organizer_display_name)
  VALUES ('[DEL] ' || p_k, (SELECT id FROM sport ORDER BY name LIMIT 1), 8, now() + interval '6 days', now() + interval '9 days', p_org,
          p_status::tournament_status, 5000, p_policy::refund_policy_kind_enum, p_bps, p_cutoff, 'Zoltan')
  RETURNING id INTO v;
  INSERT INTO ev VALUES (p_k, v);
  RETURN v;
END $$;

CREATE FUNCTION pg_temp.payment(p_reg uuid, p_member uuid, p_payer uuid, p_org uuid, p_status text, p_season uuid DEFAULT NULL)
RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO lt_registration_payment (tournament_registration_id, season_user_id, season_id, payer_user_id, organizer_id, entry_cents,
      service_fee_cents, fee_payer, amount_charged_cents, organizer_amount_cents, payout_timing, status, stripe_payment_intent_id, expires_at)
  VALUES (p_reg, p_member, p_season, p_payer, p_org, 5000, 250, 'player_pays', 5250, 5000, 'hold_until_event_end',
          p_status::lt_payment_status_enum, 'pi_del_' || gen_random_uuid(), now() + interval '15 minutes')
  RETURNING id $$;

-- A paid entry, seated.
CREATE FUNCTION pg_temp.entry(p_t uuid, p_player uuid, p_partner uuid DEFAULT NULL) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
  INSERT INTO tournament_registrations (tournament_id, user_id, partner_user_id, status)
  VALUES (p_t, p_player, p_partner, 'payment_pending') RETURNING id INTO v;
  PERFORM pg_temp.payment(v, NULL, p_player, (SELECT organizer_id FROM tournaments WHERE id = p_t), 'succeeded');
  UPDATE tournament_registrations SET status = 'registered' WHERE id = v;
  RETURN v;
END $$;

CREATE FUNCTION pg_temp.league(p_k text, p_org uuid, OUT lid uuid, OUT sid uuid) LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO leagues (name, sport_id, organizer_id, status) VALUES ('[DEL] ' || p_k, (SELECT id FROM sport ORDER BY name LIMIT 1), p_org, 'active')
  RETURNING id INTO lid;
  INSERT INTO league_members (league_id, user_id, role, status) VALUES (lid, p_org, 'organizer', 'active');
  INSERT INTO seasons (league_id, name, start_date, end_date, status, entry_fee_cents, refund_policy_kind, refund_partial_bps)
  VALUES (lid, 'S1', current_date, current_date + 60, 'open', 5000, 'partial', 5000) RETURNING id INTO sid;
END $$;

CREATE FUNCTION pg_temp.enrol(p_l uuid, p_s uuid, p_player uuid, p_member_status text DEFAULT 'active') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v uuid;
BEGIN
  INSERT INTO league_members (league_id, user_id, status) VALUES (p_l, p_player, p_member_status::league_member_status);
  INSERT INTO season_members (season_id, user_id, status) VALUES (p_s, p_player, 'payment_pending') RETURNING id INTO v;
  PERFORM pg_temp.payment(NULL, v, p_player, (SELECT organizer_id FROM leagues WHERE id = p_l), 'succeeded', p_s);
  UPDATE season_members SET status = 'enrolled' WHERE id = v;
  RETURN v;
END $$;

CREATE FUNCTION pg_temp.item(p_plan jsonb, p_action text, p_id uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT x FROM jsonb_array_elements(p_plan -> 'events') x WHERE x ->> 'action' = p_action AND x ->> 'id' = p_id::text $$;
CREATE FUNCTION pg_temp.gone(p uuid) RETURNS boolean LANGUAGE sql AS $$
  SELECT account_status = 'deleted' FROM profile WHERE id = p $$;

-- ---------------------------------------------------------------- 8. a player
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); a uuid := pg_temp.person('Ana'); b uuid := pg_temp.person('Bob');
  t_full uuid; t_part uuid; t_late uuid; t_closed uuid; r_full uuid; r_part uuid; r_late uuid; r_closed uuid;
  lg record; v_member uuid; v_plan jsonb; v_res jsonb; v_before jsonb; v_pay lt_registration_payment;
BEGIN
  t_full   := pg_temp.tour('full', org, 'registration_open');
  t_part   := pg_temp.tour('part', org, 'registration_open', 'partial', 4000);
  t_late   := pg_temp.tour('late', org, 'registration_open', 'full', NULL, now() - interval '1 hour');
  t_closed := pg_temp.tour('closed', org, 'registration_open');
  r_full := pg_temp.entry(t_full, a);
  r_part := pg_temp.entry(t_part, a);
  r_late := pg_temp.entry(t_late, a);
  r_closed := pg_temp.entry(t_closed, a);
  UPDATE tournaments SET status = 'registration_closed' WHERE id = t_closed;
  -- Suspended from a running league, with a paid season.
  lg := pg_temp.league('susp', org);
  v_member := pg_temp.enrol(lg.lid, lg.sid, a, 'suspended');

  SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) INTO v_before FROM tournament_registrations x WHERE a = x.user_id;
  v_plan := account_deletion_plan(a);
  ASSERT (SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) = v_before FROM tournament_registrations x WHERE a = x.user_id), 'looking changes nothing';
  ASSERT NOT EXISTS (SELECT 1 FROM leagues_tournaments_audit WHERE actor_id = a), 'not even the history';
  ASSERT v_plan = account_deletion_plan(a), 'the same answer twice, so the same token';
  ASSERT jsonb_array_length(v_plan -> 'events') = 5, v_plan::text;
  ASSERT pg_temp.item(v_plan, 'leave', t_full) @> '{"card_cents": 5000, "kept_cents": 0}', v_plan::text;
  ASSERT pg_temp.item(v_plan, 'leave', t_part) @> '{"card_cents": 2000, "kept_cents": 3000}', v_plan::text;
  ASSERT pg_temp.item(v_plan, 'leave', t_late) @> '{"card_cents": 0, "kept_cents": 5000}', 'after the refund deadline';
  ASSERT pg_temp.item(v_plan, 'leave', t_closed) @> '{"card_cents": 0, "kept_cents": 5000}', 'after entries close';
  ASSERT pg_temp.item(v_plan, 'leave', lg.lid) @> '{"card_cents": 2500, "kept_cents": 2500, "kind": "league"}', v_plan::text;

  -- An app that never showed it, or showed something else, deletes nothing.
  ASSERT request_account_deletion(a) ->> 'result' = 'confirm', 'without a token';
  ASSERT request_account_deletion(a, 'other') -> 'plan' = v_plan, 'with an old token: the right answer comes back';
  ASSERT NOT pg_temp.gone(a) AND NOT EXISTS (SELECT 1 FROM private.account_deletion_request), 'nothing was started';

  v_res := request_account_deletion(a, v_plan ->> 'token');
  ASSERT v_res ->> 'result' = 'deleted' AND pg_temp.gone(a), v_res::text;
  ASSERT (SELECT count(*) = 4 FROM tournament_registrations WHERE user_id = a AND status = 'withdrawn'), 'out of the four tournaments';
  ASSERT (SELECT status = 'withdrawn' FROM season_members WHERE id = v_member)
     AND (SELECT status = 'inactive' FROM league_members WHERE league_id = lg.lid AND user_id = a), 'out of the league, suspended or not';
  ASSERT NOT EXISTS (SELECT 1 FROM private.account_deletion_request), 'nothing left to do';
  ASSERT request_account_deletion(a) ->> 'result' = 'deleted', 'asking again changes nothing';

  -- The refunds are sent by the hourly job, with the amounts shown, even after the cutoff.
  UPDATE tournaments SET refund_cutoff_at = now() - interval '1 minute' WHERE id = t_part;
  ASSERT NOT EXISTS (SELECT 1 FROM lt_withdraw_refund_candidates()), 'not while a request can still be talking to Stripe';
  UPDATE tournament_registrations SET withdrawn_at = now() - interval '11 minutes' WHERE user_id = a;
  UPDATE season_members SET withdrawn_at = now() - interval '11 minutes' WHERE user_id = a;
  ASSERT (SELECT jsonb_agg(jsonb_build_array(c.entry_cents, c.full_refund) ORDER BY c.entry_cents) = '[[2000,false],[2500,false],[5000,true]]'
            FROM lt_withdraw_refund_candidates() c JOIN lt_registration_payment p ON p.id = c.payment_id WHERE p.payer_user_id = a), 'what is owed back';
  ASSERT NOT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() c JOIN lt_registration_payment p ON p.id = c.payment_id WHERE p.payer_user_id = a), 'in one list only';
  SELECT p.* INTO v_pay FROM lt_registration_payment p WHERE p.tournament_registration_id = r_part;
  ASSERT lt_claim_payment(v_pay.id, 'cancel_refund'), 'the job can take it';
  ASSERT NOT lt_claim_payment(v_pay.id, 'cancel_refund'), 'once';

  -- The event ends before the refund went through: the organizer is not paid for it.
  UPDATE tournaments SET status = 'completed', start_date = now() - interval '9 days', end_date = now() - interval '6 days',
         completed_at = now() - interval '5 days' WHERE id IN (t_part, t_late);
  ASSERT NOT EXISTS (SELECT 1 FROM lt_release_candidates() WHERE payment_id = v_pay.id), 'refund still on its way';
  ASSERT EXISTS (SELECT 1 FROM lt_release_candidates() c JOIN lt_registration_payment p ON p.id = c.payment_id
                  WHERE p.tournament_registration_id = r_late), 'an entry kept by the event is paid';
  UPDATE lt_registration_payment SET status = 'partially_refunded', refund_amount_cents = 2000 WHERE id = v_pay.id;
  ASSERT NOT EXISTS (SELECT 1 FROM lt_withdraw_refund_candidates() WHERE payment_id = v_pay.id), 'refunded once';
  ASSERT (SELECT organizer_amount_cents = 3000 FROM lt_release_candidates() WHERE payment_id = v_pay.id), 'then the rest goes to the organizer';

  -- Someone who left by themselves, whose refund never went out, is picked up too.
  ASSERT pg_temp.gone(b) IS FALSE;
  UPDATE tournaments SET status = 'cancelled', cancelled_at = now() WHERE id = t_full;
  ASSERT (SELECT c.entry_cents = 5000 FROM lt_cancel_refund_candidates() c JOIN lt_registration_payment p ON p.id = c.payment_id WHERE p.tournament_registration_id = r_full)
     AND NOT EXISTS (SELECT 1 FROM lt_withdraw_refund_candidates() c JOIN lt_registration_payment p ON p.id = c.payment_id WHERE p.tournament_registration_id = r_full),
     'the event is cancelled meanwhile: refunded once, whole';
END $$;

-- Whatever the entry, the event and the payment say, one job at most owes the refund.
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); a uuid := pg_temp.person('Ana');
  t uuid; r uuid; lg record; m uuid; c record; v_left int; v_removed int; v_seen_left int := 0; v_seen_removed int := 0;
BEGIN
  t := pg_temp.tour('both jobs', org, 'registration_open', 'partial', 5000);
  r := pg_temp.entry(t, a);
  lg := pg_temp.league('both jobs', org);
  m := pg_temp.enrol(lg.lid, lg.sid, a);
  INSERT INTO leagues_tournaments_audit (actor_id, scope, entity_id, action, payload_after, occurred_at)
  SELECT a, CASE WHEN p.season_user_id IS NULL THEN 'registration' ELSE 'membership' END::audit_scope, COALESCE(p.tournament_registration_id, p.season_user_id),
         'withdraw_refund', jsonb_build_object('payment_id', p.id, 'refundable_entry_cents', 2500), now()
    FROM lt_registration_payment p WHERE p.payer_user_id = a;

  SET LOCAL session_replication_role = replica;
  FOR c IN
    SELECT 'tournament' AS kind, e.x::text AS event, s.x::text AS entry, p.x AS pay, f.x AS forfeited
      FROM unnest(enum_range(NULL::tournament_status)) e(x), unnest(enum_range(NULL::registration_status)) s(x),
           unnest(enum_range(NULL::lt_payment_status_enum)) p(x), unnest(ARRAY[false, true]) f(x)
    UNION ALL
    SELECT 'season', e.x::text, s.x::text, p.x, false
      FROM unnest(enum_range(NULL::season_status)) e(x), unnest(enum_range(NULL::season_member_status)) s(x),
           unnest(enum_range(NULL::lt_payment_status_enum)) p(x)
  LOOP
    IF c.kind = 'tournament' THEN
      UPDATE tournaments SET status = c.event::tournament_status WHERE id = t;
      UPDATE tournament_registrations SET status = c.entry::registration_status, withdrawn_at = now() - interval '1 hour',
             forfeited_at = CASE WHEN c.forfeited THEN now() END WHERE id = r;
    ELSE
      UPDATE seasons SET status = c.event::season_status WHERE id = lg.sid;
      UPDATE season_members SET status = c.entry::season_member_status, withdrawn_at = now() - interval '1 hour' WHERE id = m;
    END IF;
    UPDATE lt_registration_payment SET status = c.pay WHERE COALESCE(tournament_registration_id, season_user_id) = CASE c.kind WHEN 'season' THEN m ELSE r END;
    SELECT count(*) INTO v_left FROM lt_withdraw_refund_candidates() x JOIN lt_registration_payment p ON p.id = x.payment_id
     WHERE COALESCE(p.tournament_registration_id, p.season_user_id) = CASE c.kind WHEN 'season' THEN m ELSE r END;
    SELECT count(*) INTO v_removed FROM lt_cancel_refund_candidates() x JOIN lt_registration_payment p ON p.id = x.payment_id
     WHERE COALESCE(p.tournament_registration_id, p.season_user_id) = CASE c.kind WHEN 'season' THEN m ELSE r END;
    ASSERT v_left + v_removed <= 1, 'owed twice: ' || c::text;
    ASSERT c.pay IN ('succeeded', 'partially_refunded') OR v_left + v_removed = 0, 'nothing left to give back: ' || c::text;
    v_seen_left := v_seen_left + v_left; v_seen_removed := v_seen_removed + v_removed;
  END LOOP;
  SET LOCAL session_replication_role = origin;
  ASSERT v_seen_left > 0 AND v_seen_removed > 0, format('both jobs were tried: %s, %s', v_seen_left, v_seen_removed);
END $$;

-- Draw already out: walkover now, no refund, and the event goes on.
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); a uuid := pg_temp.person('Ana'); b uuid := pg_temp.person('Bob'); c uuid := pg_temp.person('Cam');
  t uuid; ra uuid; rb uuid; rc uuid; m_final uuid; m1 uuid; v_plan jsonb;
BEGIN
  t := pg_temp.tour('draw', org, 'registration_open');
  ra := pg_temp.entry(t, a); rb := pg_temp.entry(t, b); rc := pg_temp.entry(t, c);
  UPDATE tournaments SET status = 'registration_closed' WHERE id = t;
  UPDATE tournaments SET status = 'in_progress' WHERE id = t;
  INSERT INTO tournament_matches (tournament_id, round_number, match_position, bracket_side, status)
  VALUES (t, 2, 1, 'main', 'pending') RETURNING id INTO m_final;
  INSERT INTO tournament_matches (tournament_id, round_number, match_position, bracket_side, status, player1_registration_id, player2_registration_id, next_match_id, next_match_slot)
  VALUES (t, 1, 1, 'main', 'pending', ra, rb, m_final, 1) RETURNING id INTO m1;

  v_plan := account_deletion_plan(a);
  ASSERT pg_temp.item(v_plan, 'leave', t) @> '{"card_cents": 0, "kept_cents": 5000}', v_plan::text;
  ASSERT (SELECT status = 'pending' FROM tournament_matches WHERE id = m1), 'looking gives no walkover';
  ASSERT request_account_deletion(a, v_plan ->> 'token') ->> 'result' = 'deleted';
  ASSERT (SELECT status = 'walkover' AND winner_registration_id = rb FROM tournament_matches WHERE id = m1), 'the opponent wins by walkover';
  ASSERT (SELECT player1_registration_id = rb FROM tournament_matches WHERE id = m_final), 'and moves on';
  ASSERT (SELECT body ~ 'left the tournament|a quitté le tournoi' AND body !~ 'deadline|échéance' FROM notification
           WHERE user_id = b AND target_id = t AND type = 'tournament_match_walkover'), 'and is told why';
  ASSERT (SELECT status = 'in_progress' FROM tournaments WHERE id = t), 'the tournament goes on';
  ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = org AND target_id = t AND type = 'tournament_updated'), 'the organizer is told';
  ASSERT NOT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() x JOIN lt_registration_payment p ON p.id = x.payment_id WHERE p.tournament_registration_id = ra), 'no refund';

  -- Waiting for an opponent: no match to give yet, but the person can go.
  ASSERT request_account_deletion(b, account_deletion_plan(b) ->> 'token') ->> 'result' = 'deleted', 'no opponent yet';
END $$;

-- Doubles: the entry is the captain's, so is the refund.
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); cap uuid := pg_temp.person('Cap'); mate uuid := pg_temp.person('Mate');
  t uuid; r uuid; v_plan jsonb;
BEGIN
  t := pg_temp.tour('pair', org, 'registration_open', 'partial', 5000);
  r := pg_temp.entry(t, cap, mate);
  v_plan := account_deletion_plan(mate);
  ASSERT pg_temp.item(v_plan, 'leave', t) @> '{"card_cents": 2500, "to_partner": true}', v_plan::text;
  ASSERT request_account_deletion(mate, v_plan ->> 'token') ->> 'result' = 'deleted';
  ASSERT (SELECT status = 'withdrawn' FROM tournament_registrations WHERE id = r), 'the team is out';
  ASSERT (SELECT body ~ '25' FROM notification WHERE user_id = cap AND target_id = t AND type = 'tournament_partner_withdrew'), 'the captain is told, with the amount';
  ASSERT NOT pg_temp.gone(cap);
END $$;

-- A payment under way: waited for, then the result follows the rules.
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); a uuid := pg_temp.person('Ana'); b uuid := pg_temp.person('Bob');
  t uuid; ra uuid; rb uuid; pa uuid; pb uuid; v_plan jsonb; v_err text;
BEGIN
  t := pg_temp.tour('paying', org, 'registration_open');
  INSERT INTO tournament_registrations (tournament_id, user_id, status) VALUES (t, a, 'payment_pending') RETURNING id INTO ra;
  INSERT INTO tournament_registrations (tournament_id, user_id, status) VALUES (t, b, 'payment_pending') RETURNING id INTO rb;
  pa := pg_temp.payment(ra, NULL, a, org, 'pending');
  pb := pg_temp.payment(rb, NULL, b, org, 'pending');

  ASSERT request_account_deletion(a) ->> 'result' = 'confirm', 'an app that does not know this case is refused';
  FOR i IN 1..2 LOOP
    v_plan := account_deletion_plan(CASE i WHEN 1 THEN a ELSE b END);
    ASSERT (v_plan ->> 'payment_in_progress')::boolean, v_plan::text;
    ASSERT request_account_deletion(CASE i WHEN 1 THEN a ELSE b END, v_plan ->> 'token') ->> 'result' = 'pending';
  END LOOP;
  ASSERT NOT pg_temp.gone(a) AND (SELECT status = 'payment_pending' FROM tournament_registrations WHERE id = ra), 'nothing moves before the payment ends';
  ASSERT (SELECT expires_at <= now() FROM lt_registration_payment WHERE id = pa), 'Stripe is asked at the next run, not in fifteen minutes';

  -- The app is closed for them meanwhile.
  PERFORM set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  BEGIN
    PERFORM refuse_suspended_accounts(); v_err := NULL;
  EXCEPTION WHEN SQLSTATE 'PGRST' THEN v_err := SQLERRM; END;
  PERFORM set_config('request.jwt.claims', '', true);
  ASSERT v_err LIKE '%ACCOUNT_DELETED%', 'no access while it waits';

  -- One card is charged after all, the other one is dropped.
  UPDATE lt_registration_payment SET status = 'succeeded' WHERE id = pa;
  UPDATE tournament_registrations SET status = 'registered' WHERE id = ra;
  PERFORM lt_release_unpaid_slot(pb);
  PERFORM private.finish_account_deletions();
  ASSERT pg_temp.gone(a) AND pg_temp.gone(b), 'both are closed at the next run';
  ASSERT private.lt_refund_granted_cents((SELECT p FROM lt_registration_payment p WHERE p.id = pa)) = 5000, 'the charge is given back under the rules';
  ASSERT private.lt_refund_granted_cents((SELECT p FROM lt_registration_payment p WHERE p.id = pb)) = 0, 'nothing was charged, nothing is given';
END $$;

-- Something breaks half way: nothing is half done, it is tried again, the team hears about it.
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); a uuid := pg_temp.person('Ana'); t uuid; r uuid; lg record; v_plan jsonb;
BEGIN
  t := pg_temp.tour('broken', org, 'registration_open');
  r := pg_temp.entry(t, a);
  lg := pg_temp.league('broken', org);
  PERFORM pg_temp.enrol(lg.lid, lg.sid, a);
  v_plan := account_deletion_plan(a);
  -- The last step fails, once everything before it worked.
  CREATE FUNCTION pg_temp.boom() RETURNS trigger LANGUAGE plpgsql AS $f$ BEGIN RAISE EXCEPTION 'boom'; END $f$;
  CREATE TRIGGER boom BEFORE INSERT ON private.account_cleanup FOR EACH ROW EXECUTE FUNCTION pg_temp.boom();
  ASSERT request_account_deletion(a, v_plan ->> 'token') ->> 'result' = 'pending', 'accepted';
  ASSERT (SELECT status = 'registered' FROM tournament_registrations WHERE id = r)
     AND (SELECT status = 'active' FROM league_members WHERE league_id = lg.lid AND user_id = a) AND NOT pg_temp.gone(a), 'all or nothing';
  ASSERT (SELECT attempts = 1 AND last_error = 'boom' FROM private.account_deletion_request WHERE user_id = a), 'noted';
  UPDATE private.account_deletion_request SET requested_at = now() - interval '2 hours' WHERE user_id = a;
  ASSERT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE key = 'account_deletion_waiting:' || a AND detail LIKE '%boom%'), 'the team is told';
  DROP TRIGGER boom ON private.account_cleanup;
  PERFORM private.finish_account_deletions();
  ASSERT pg_temp.gone(a) AND NOT EXISTS (SELECT 1 FROM private.account_deletion_request), 'finished by itself';
  ASSERT (SELECT count(*) = 1 FROM leagues_tournaments_audit WHERE entity_id = r AND action = 'withdraw_refund'), 'one refund granted';
END $$;

-- A season with standings: the account drops off at once, unless it already played, and ranks close up.
DO $$
DECLARE
  org uuid := pg_temp.person('Org'); a uuid := pg_temp.person('Ana'); b uuid := pg_temp.person('Bob');
  c uuid := pg_temp.person('Cleo'); d uuid := pg_temp.person('Dan'); lg record; fr record; w uuid; u uuid;
BEGIN
  lg := pg_temp.league('ranked', org);
  FOREACH u IN ARRAY ARRAY[a, b, c, d] LOOP PERFORM pg_temp.enrol(lg.lid, lg.sid, u); END LOOP;
  INSERT INTO sessions (season_id, name, scheduled_at, timezone, status)
  VALUES (lg.sid, 'week 1', now() - interval '1 day', 'America/Toronto', 'published') RETURNING id INTO w;
  INSERT INTO session_matches (session_id, team_a_user_ids, team_b_user_ids, status, winner_team, score, played_at)
  VALUES (w, ARRAY[c], ARRAY[b], 'completed', 'a', '6-1 6-1', now());
  PERFORM recalc_season_ranking(lg.sid);
  -- The same people in a free season, where being in the league is enough.
  fr := pg_temp.league('ranked free', org);
  UPDATE seasons SET entry_fee_cents = 0 WHERE id = fr.sid;
  INSERT INTO league_members (league_id, user_id, status) SELECT fr.lid, x, 'active' FROM unnest(ARRAY[a, b]) x;
  PERFORM recalc_season_ranking(fr.sid);
  ASSERT (SELECT count(*) = 4 FROM season_rankings WHERE season_id = lg.sid) AND (SELECT count(*) = 3 FROM season_rankings WHERE season_id = fr.sid), 'all listed before';

  ASSERT request_account_deletion(a, account_deletion_plan(a) ->> 'token') ->> 'result' = 'deleted' AND pg_temp.gone(a), 'deleted';
  ASSERT NOT EXISTS (SELECT 1 FROM season_rankings WHERE user_id = a), 'never played: out of both standings';
  ASSERT (SELECT array_agg(rank ORDER BY rank) = ARRAY[1, 2, 3] FROM season_rankings WHERE season_id = lg.sid), 'ranks close up';

  ASSERT request_account_deletion(b, account_deletion_plan(b) ->> 'token') ->> 'result' = 'deleted' AND pg_temp.gone(b), 'deleted';
  ASSERT EXISTS (SELECT 1 FROM season_rankings WHERE season_id = lg.sid AND user_id = b), 'a game already played keeps them listed';
  ASSERT (SELECT wins = 1 AND rank = 1 FROM season_rankings WHERE season_id = lg.sid AND user_id = c), 'and the opponent keeps the win';
  ASSERT (SELECT array_agg(user_id) = ARRAY[org] FROM season_rankings WHERE season_id = fr.sid), 'free season: only the organizer is left';
END $$;

-- ---------------------------------------------------------------- 9. an organizer
DO $$
DECLARE
  a uuid := pg_temp.person('Ana'); co1 uuid := pg_temp.person('Un'); co2 uuid := pg_temp.person('Deux'); p1 uuid := pg_temp.person('P1'); p2 uuid := pg_temp.person('P2');
  t uuid; t_alone uuid; r1 uuid; lg record; lg2 record; v_plan jsonb; v_pay uuid;
BEGIN
  t := pg_temp.tour('shared', a, 'registration_open');
  t_alone := pg_temp.tour('alone', a, 'registration_open', 'none');
  INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by, added_at) VALUES (t, co1, a, now() - interval '2 days'), (t, co2, a, now() - interval '1 day');
  r1 := pg_temp.entry(t, p1);
  PERFORM pg_temp.entry(t, a);   -- the organizer plays too
  PERFORM pg_temp.entry(t_alone, p1); PERFORM pg_temp.entry(t_alone, p2);
  lg := pg_temp.league('shared', a);
  INSERT INTO league_members (league_id, user_id, role, status) VALUES (lg.lid, co1, 'co_organizer', 'active');
  lg2 := pg_temp.league('alone', a);
  PERFORM pg_temp.enrol(lg2.lid, lg2.sid, p1);

  v_plan := account_deletion_plan(a);
  ASSERT pg_temp.item(v_plan, 'hand_over', t) ->> 'to_name' = 'Un', v_plan::text;
  ASSERT pg_temp.item(v_plan, 'leave', t) @> '{"card_cents": 5000}', 'and their own entry is refunded';
  ASSERT pg_temp.item(v_plan, 'hand_over', lg.lid) ->> 'to_name' = 'Un', v_plan::text;
  ASSERT pg_temp.item(v_plan, 'cancel', t_alone) @> '{"players": 2, "entries_refunded": 2, "card_cents": 10000}', v_plan::text;
  ASSERT pg_temp.item(v_plan, 'cancel', lg2.lid) @> '{"players": 1, "entries_refunded": 1, "card_cents": 5000}', v_plan::text;

  -- One more player enters before the person confirms: the screen has to be shown again.
  PERFORM pg_temp.entry(t_alone, co2);
  ASSERT request_account_deletion(a, v_plan ->> 'token') ->> 'result' = 'confirm', 'the amounts changed';
  v_plan := account_deletion_plan(a);
  ASSERT pg_temp.item(v_plan, 'cancel', t_alone) @> '{"players": 3, "card_cents": 15000}', v_plan::text;

  -- The first co-organizer deletes their own account in between.
  ASSERT request_account_deletion(co1, account_deletion_plan(co1) ->> 'token') ->> 'result' = 'deleted', 'the co-organizer goes first';
  ASSERT request_account_deletion(a, v_plan ->> 'token') ->> 'result' = 'confirm', 'who takes over changed';
  v_plan := account_deletion_plan(a);
  ASSERT pg_temp.item(v_plan, 'hand_over', t) ->> 'to_name' = 'Deux', v_plan::text;
  ASSERT pg_temp.item(v_plan, 'cancel', lg.lid) IS NOT NULL, 'the league has nobody left';

  ASSERT request_account_deletion(a, v_plan ->> 'token') ->> 'result' = 'deleted';
  ASSERT (SELECT organizer_id = co2 AND status = 'registration_open' AND organizer_display_name IS NULL FROM tournaments WHERE id = t), 'handed over';
  ASSERT NOT EXISTS (SELECT 1 FROM tournament_co_organizers WHERE tournament_id = t), 'no longer a co-organizer of their own event';
  ASSERT (SELECT count(*) = 1 FROM notification WHERE user_id = co2 AND target_id = t AND body ~ 'pay(ement|out)'), 'told, and that payouts are to be set up';
  ASSERT (SELECT status = 'cancelled' FROM tournaments WHERE id = t_alone) AND (SELECT status = 'cancelled' FROM seasons WHERE id = lg2.sid)
     AND (SELECT count(*) = 2 FROM leagues WHERE id IN (lg.lid, lg2.lid) AND status = 'closed'), 'the others are cancelled';
  ASSERT (SELECT count(*) = 4 AND sum(c.entry_cents) = 20000 FROM lt_cancel_refund_candidates() c JOIN lt_registration_payment p ON p.id = c.payment_id
           WHERE p.organizer_id = a), 'everyone is refunded in full, whatever the policy, organizer gone or not';
  ASSERT (SELECT bool_and(body ~ 'Rallia') AND count(*) = 3 FROM notification WHERE target_id = t_alone AND type = 'tournament_cancelled'), 'and told why';

  -- The person who took over goes too: nobody is left, so it is cancelled and refunded.
  v_plan := account_deletion_plan(co2);
  -- One player left, and the refund of the first organizer's own entry has not gone out yet.
  ASSERT pg_temp.item(v_plan, 'cancel', t) @> '{"players": 1, "entries_refunded": 2, "card_cents": 10000}', v_plan::text;
  ASSERT request_account_deletion(co2, v_plan ->> 'token') ->> 'result' = 'deleted';
  SELECT id INTO v_pay FROM lt_registration_payment WHERE tournament_registration_id = r1;
  ASSERT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() WHERE payment_id = v_pay), 'refunded even if it was paid to the first organizer';

  -- A refund Stripe refuses stays in the list for the next hour.
  ASSERT lt_claim_payment(v_pay, 'cancel_refund');
  ASSERT EXISTS (SELECT 1 FROM lt_cancel_refund_candidates() WHERE payment_id = v_pay), 'still owed';
  UPDATE lt_registration_payment SET settling_until = now() - interval '1 second' WHERE id = v_pay;
  ASSERT lt_claim_payment(v_pay, 'cancel_refund'), 'and tried again';
END $$;

-- A suspended co-organizer, or one whose own deletion waits, does not take over.
DO $$
DECLARE
  a uuid := pg_temp.person('Ana'); s uuid := pg_temp.person('Susp'); w uuid := pg_temp.person('Wait'); t uuid; v_admin uuid := (SELECT id FROM admin LIMIT 1);
BEGIN
  t := pg_temp.tour('noone', a, 'registration_open');
  INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (t, s, a), (t, w, a);
  IF v_admin IS NULL THEN
    v_admin := pg_temp.person('Admin');
    INSERT INTO admin (id, role) VALUES (v_admin, 'super_admin');
  END IF;
  INSERT INTO player_ban (player_id, banned_by_admin_id, reason, ban_type, enforced) VALUES (s, v_admin, 'test', 'permanent', true);
  INSERT INTO private.account_deletion_request (user_id) VALUES (w);
  ASSERT pg_temp.item(account_deletion_plan(a), 'cancel', t) IS NOT NULL, account_deletion_plan(a)::text;
END $$;

-- ---------------------------------------------------------------- 10 and 11. money owed, unused credit
DO $$
DECLARE
  a uuid := pg_temp.person('Ana'); p uuid := pg_temp.person('P'); t uuid; r uuid; v_plan jsonb; v_pay uuid;
BEGIN
  t := pg_temp.tour('owed', a, 'registration_open');
  r := pg_temp.entry(t, p);
  UPDATE tournaments SET status = 'completed', start_date = now() - interval '9 days', end_date = now() - interval '6 days', completed_at = now() - interval '5 days' WHERE id = t;
  SELECT id INTO v_pay FROM lt_registration_payment WHERE tournament_registration_id = r;
  INSERT INTO player_stripe_account (player_id, stripe_account_id, onboarding_completed) VALUES (a, 'acct_owed_test', false);
  INSERT INTO player_credit (player_id, amount_cents, source) VALUES (a, 1000, 'referral_grant');

  v_plan := account_deletion_plan(a);
  ASSERT v_plan @> '{"events": [], "credit_cents": 1000, "payout_ready": false, "owed": [{"cents": 5000, "currency": "CAD"}]}', v_plan::text;
  ASSERT NOT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE kind = 'owed_to_deleted_organizer'), 'not before they leave';
  ASSERT request_account_deletion(a, v_plan ->> 'token') ->> 'result' = 'deleted', 'warned, never held back';
  ASSERT (SELECT lt_unpaid_share_cents(x) = 5000 AND organizer_id = a FROM lt_registration_payment x WHERE id = v_pay), 'still recorded as owed';
  ASSERT (SELECT stripe_account_id = 'acct_owed_test' FROM player_stripe_account WHERE player_id = a), 'with the account it belongs to';
  ASSERT (SELECT count(*) = 1 AND bool_and(detail LIKE '50.00 CAD for 1 entries%acct_owed_test%' AND remind) FROM lt_money_watchlist() WHERE detail LIKE '%' || a || '%'),
    'the team sees it, once: ' || (SELECT string_agg(title || detail, ' | ') FROM lt_money_watchlist() WHERE detail LIKE '%' || a || '%');
  -- Set up after all, from the link Stripe sent: paid like anyone.
  UPDATE player_stripe_account SET onboarding_completed = true, charges_enabled = true, payouts_enabled = true, details_submitted = true WHERE player_id = a;
  ASSERT EXISTS (SELECT 1 FROM lt_release_candidates() WHERE payment_id = v_pay AND organizer_onboarded)
     AND NOT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE kind = 'owed_to_deleted_organizer' AND detail LIKE '%' || a || '%'), 'then the alert goes';
END $$;

-- An account with nothing to say: the installed apps delete as before.
DO $$
DECLARE a uuid := pg_temp.person('Ana');
BEGIN
  ASSERT account_deletion_plan(a) @> '{"events": [], "credit_cents": 0, "owed": [], "payment_in_progress": false}';
  ASSERT request_account_deletion(a) ->> 'result' = 'deleted';
END $$;

-- ---------------------------------------------------------------- rights
DO $$
DECLARE a uuid := pg_temp.person('Ana'); b uuid := pg_temp.person('Bob'); f text; v_err text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.request_account_deletion(uuid, text)', 'public.lt_withdraw_refund_candidates()', 'public.deleted_account_videos(uuid)'] LOOP
    ASSERT has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE')
       AND NOT has_function_privilege('anon', f, 'EXECUTE'), f || ' is for the server only';
  END LOOP;
  ASSERT NOT has_function_privilege('anon', 'public.account_deletion_plan(uuid)', 'EXECUTE');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  ASSERT account_deletion_plan() ->> 'token' IS NOT NULL, 'the app reads its own';
  BEGIN
    PERFORM account_deletion_plan(b); v_err := NULL;
  EXCEPTION WHEN insufficient_privilege THEN v_err := SQLERRM; END;
  RESET ROLE;
  ASSERT v_err = 'FORBIDDEN', 'never someone else''s';
  ASSERT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'finish-account-deletions'), 'tried again every five minutes';
END $$;

ROLLBACK;
