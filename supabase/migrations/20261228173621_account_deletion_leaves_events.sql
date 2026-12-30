-- Deleting an account during an active event: a player leaves under the normal
-- rules, an organizer hands the event to a co-organizer or it is cancelled and
-- everyone refunded. All of it, and the closing of the account, is one
-- transaction. Stripe is only called by the existing jobs: the reaper ends a
-- payment under way, the hourly settle job sends the refunds.

CREATE TABLE private.account_deletion_request (
  user_id         uuid PRIMARY KEY REFERENCES public.profile(id) ON DELETE CASCADE,
  requested_at    timestamptz NOT NULL DEFAULT now(),
  attempts        integer NOT NULL DEFAULT 0,
  last_attempt_at timestamptz,
  last_error      text
);
ALTER TABLE private.account_deletion_request ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.account_deletion_request FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON TABLE private.account_deletion_request IS 'Confirmed deletions waiting for a payment to end, or to be tried again.';

-- ---------------------------------------------------------------- refunds granted on leaving, still to send
-- What the refund policy gave back to the card when the player left. The amount
-- was fixed that day: trying again later, even after the cutoff, gives the same.
CREATE FUNCTION private.lt_refund_granted_cents(p public.lt_registration_payment)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT COALESCE((
    SELECT (a.payload_after ->> 'refundable_entry_cents')::integer
      FROM public.leagues_tournaments_audit a
     WHERE a.scope = CASE WHEN p.tournament_registration_id IS NULL THEN 'membership' ELSE 'registration' END::public.audit_scope
       AND a.entity_id = COALESCE(p.tournament_registration_id, p.season_user_id)
       AND a.action = 'withdraw_refund'
       AND a.payload_after ->> 'payment_id' = p.id::text
       AND p.status = 'succeeded'
       AND (EXISTS (SELECT 1 FROM public.tournament_registrations r
                     WHERE r.id = p.tournament_registration_id AND r.status = 'withdrawn' AND r.withdrawn_at <= a.occurred_at)
            OR EXISTS (SELECT 1 FROM public.season_members m
                        WHERE m.id = p.season_user_id AND m.status = 'withdrawn' AND m.withdrawn_at <= a.occurred_at))
     ORDER BY a.occurred_at DESC LIMIT 1), 0);
$function$;
REVOKE ALL ON FUNCTION private.lt_refund_granted_cents(public.lt_registration_payment) FROM PUBLIC;

-- Ten minutes: the player's own request may still be talking to Stripe.
CREATE FUNCTION public.lt_withdraw_refund_candidates()
 RETURNS TABLE(payment_id uuid, stripe_payment_intent_id text, stripe_charge_id text, entry_cents integer, currency character varying, full_refund boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT p.id, p.stripe_payment_intent_id, p.stripe_charge_id, g.cents, p.currency,
         g.cents >= public.lt_entry_paid_cents(p)
    FROM public.lt_registration_payment p
    CROSS JOIN LATERAL (SELECT private.lt_refund_granted_cents(p) AS cents) g
    LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
    LEFT JOIN public.tournaments t ON t.id = r.tournament_id
    LEFT JOIN public.season_members m ON m.id = p.season_user_id
    LEFT JOIN public.seasons s ON s.id = p.season_id
   WHERE p.status = 'succeeded'
     AND p.dispute_status IS DISTINCT FROM 'lost'
     AND p.stripe_payout_id IS NULL
     AND COALESCE(r.status::text, m.status::text) = 'withdrawn'
     AND COALESCE(r.withdrawn_at, m.withdrawn_at) < now() - interval '10 minutes'
     -- A cancelled event gives back everything, through its own list.
     AND COALESCE(t.status::text, s.status::text) <> 'cancelled'
     AND g.cents > 0;
$function$;
REVOKE ALL ON FUNCTION public.lt_withdraw_refund_candidates() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lt_withdraw_refund_candidates() TO service_role;

-- Same as 20261227210144, without the entries whose refund is still on its way.
CREATE OR REPLACE FUNCTION public.lt_release_candidates()
 RETURNS TABLE(payment_id uuid, stripe_charge_id text, organizer_id uuid, organizer_amount_cents integer, currency character varying, organizer_stripe_account_id text, organizer_onboarded boolean, stripe_payment_intent_id text, refund_amount_cents integer, event_id uuid, event_name text, due_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH finished AS (
        SELECT p.id, p.stripe_charge_id, p.organizer_id, public.lt_unpaid_share_cents(p) AS share_cents, p.currency,
               psa.stripe_account_id, COALESCE(psa.onboarding_completed, false) AS onboarded,
               p.stripe_payment_intent_id, p.refund_amount_cents, t.id AS event_id, t.name::text AS event_name,
               private.event_payout_due_at(t.end_date, private.tournament_finished_at(t)) AS due_at
          FROM lt_registration_payment p
          JOIN tournament_registrations r ON r.id = p.tournament_registration_id
          JOIN tournaments t ON t.id = r.tournament_id
          LEFT JOIN player_stripe_account psa ON psa.player_id = p.organizer_id
         WHERE public.lt_unpaid_share_cents(p) > 0
           AND private.lt_refund_granted_cents(p) = 0
           AND t.status = 'completed'
           AND (r.status <> 'disqualified' OR r.forfeited_at IS NOT NULL)
        UNION ALL
        -- Season leg: a season ends when it is closed, whatever its planned end.
        -- Removed (disqualified) members are refunded, not paid out.
        SELECT p.id, p.stripe_charge_id, p.organizer_id, public.lt_unpaid_share_cents(p), p.currency,
               psa.stripe_account_id, COALESCE(psa.onboarding_completed, false),
               p.stripe_payment_intent_id, p.refund_amount_cents, s.id, l.name || ' · ' || s.name,
               private.event_payout_due_at(NULL, s.closed_at)
          FROM lt_registration_payment p
          JOIN season_members sm ON sm.id = p.season_user_id
          JOIN seasons s ON s.id = p.season_id
          JOIN leagues l ON l.id = s.league_id
          LEFT JOIN player_stripe_account psa ON psa.player_id = p.organizer_id
         WHERE public.lt_unpaid_share_cents(p) > 0
           AND private.lt_refund_granted_cents(p) = 0
           AND s.status = 'closed'
           AND sm.status <> 'disqualified'
    )
    SELECT * FROM finished f WHERE f.due_at <= now();
$function$;

-- ---------------------------------------------------------------- why the event was cancelled
CREATE FUNCTION private.lt_organizer_left_reason() RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO ''
AS $$ SELECT 'L''organisateur a quitté Rallia. / The organizer left Rallia.'::text $$;
REVOKE ALL ON FUNCTION private.lt_organizer_left_reason() FROM PUBLIC;

CREATE OR REPLACE FUNCTION private.lt_cancel_reason_text(p_reason text, p_fr boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
    SELECT CASE p_reason
        WHEN private.lt_no_draw_reason() THEN CASE WHEN p_fr THEN 'aucun tableau n''a été publié à temps' ELSE 'no draw was published in time' END
        WHEN private.lt_no_play_reason() THEN CASE WHEN p_fr THEN 'aucune partie n''a été jouée' ELSE 'no game was played' END
        WHEN private.lt_organizer_left_reason() THEN CASE WHEN p_fr THEN 'l''organisateur a quitté Rallia' ELSE 'the organizer left Rallia' END
        ELSE nullif(btrim(p_reason), '') END;
$function$;

-- ---------------------------------------------------------------- what still holds the account
-- Same as 20261228043159, plus the suspended league member and the paid season;
-- a player already out of a running draw no longer counts.
CREATE OR REPLACE FUNCTION public.account_deletion_blockers(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH c AS (
    SELECT
      (SELECT count(*) FROM public.tournaments t
         WHERE t.organizer_id = p_user_id)                                   AS organized_tournaments,
      (SELECT count(*) FROM public.leagues l
         WHERE l.organizer_id = p_user_id)                                   AS organized_leagues,
      (SELECT count(*) FROM public.tournaments t
         WHERE t.organizer_id = p_user_id
           AND t.status IN ('registration_open', 'registration_closed', 'in_progress'))
      + (SELECT count(*) FROM public.leagues l
         WHERE l.organizer_id = p_user_id
           AND l.status IN ('active', 'paused'))                             AS active_organized_events,
      (SELECT count(*) FROM public.tournament_registrations r
         WHERE r.user_id = p_user_id OR r.partner_user_id = p_user_id)       AS tournament_registrations,
      (SELECT count(*) FROM public.tournament_registrations r
         JOIN public.tournaments t ON t.id = r.tournament_id
         WHERE (r.user_id = p_user_id OR r.partner_user_id = p_user_id)
           AND r.status IN ('registered', 'pending', 'waitlisted', 'payment_pending')
           AND r.forfeited_at IS NULL
           AND t.status IN ('registration_open', 'registration_closed', 'in_progress')) AS active_tournament_registrations,
      (SELECT count(*) FROM public.league_members m
         WHERE m.user_id = p_user_id)                                        AS league_memberships,
      (SELECT count(*) FROM public.league_members m
         JOIN public.leagues l ON l.id = m.league_id
         WHERE m.user_id = p_user_id
           AND m.status IN ('active', 'pending', 'suspended')
           AND l.status IN ('active', 'paused'))                            AS active_league_memberships,
      (SELECT count(*) FROM public.season_members s
         JOIN public.seasons x ON x.id = s.season_id
         WHERE s.user_id = p_user_id
           AND s.status IN ('enrolled', 'pending', 'payment_pending')
           AND x.status = 'open')                                            AS active_season_memberships,
      (SELECT count(*) FROM public.season_members s
         WHERE s.user_id = p_user_id)                                        AS season_memberships,
      (SELECT count(*) FROM public.session_presence s
         WHERE s.user_id = p_user_id)                                        AS session_presences,
      (SELECT count(*) FROM public.tournament_invite_links i
         WHERE i.created_by = p_user_id)
      + (SELECT count(*) FROM public.league_invite_links i
         WHERE i.created_by = p_user_id)                                     AS invite_links_created,
      (SELECT count(*) FROM public.tournament_co_organizers co
         WHERE co.added_by = p_user_id)                                      AS co_organizers_added,
      (SELECT count(*) FROM public.tournament_match_scores s
         WHERE s.submitted_by = p_user_id)
      + (SELECT count(*) FROM public.session_match_scores s
         WHERE s.submitted_by = p_user_id)                                   AS scores_submitted,
      (SELECT count(*) FROM public.leagues_tournaments_audit a
         WHERE a.actor_id = p_user_id)                                       AS audit_entries,
      (SELECT count(*) FROM public.lt_registration_payment p
         WHERE p.payer_user_id = p_user_id OR p.organizer_id = p_user_id)    AS payments
  )
  SELECT jsonb_build_object(
    'ok', (organized_tournaments + organized_leagues + tournament_registrations
           + league_memberships + season_memberships + session_presences
           + invite_links_created + co_organizers_added + scores_submitted
           + audit_entries + payments) = 0,
    'mode', CASE
      WHEN active_organized_events + active_tournament_registrations
           + active_league_memberships + active_season_memberships > 0 THEN 'blocked'
      ELSE 'anonymize'
    END,
    'organized_tournaments',           organized_tournaments,
    'organized_leagues',               organized_leagues,
    'active_organized_events',         active_organized_events,
    'tournament_registrations',        tournament_registrations,
    'active_tournament_registrations', active_tournament_registrations,
    'league_memberships',              league_memberships,
    'active_league_memberships',       active_league_memberships,
    'season_memberships',              season_memberships,
    'session_presences',               session_presences,
    'invite_links_created',            invite_links_created,
    'co_organizers_added',             co_organizers_added,
    'scores_submitted',                scores_submitted,
    'audit_entries',                   audit_entries,
    'payments',                        payments
  )
  FROM c;
$function$;

-- ---------------------------------------------------------------- leaving
-- The event functions check who calls them: they run in the name of this person.
CREATE FUNCTION private.act_as(p_user_id uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  SELECT set_config('request.jwt.claim.sub', '', true),
         set_config('request.jwt.claims',
                    CASE WHEN p_user_id IS NULL THEN ''
                         ELSE jsonb_build_object('sub', p_user_id, 'role', 'authenticated')::text END, true);
$function$;
REVOKE ALL ON FUNCTION private.act_as(uuid) FROM PUBLIC;

-- The first of these people who can still run an event.
CREATE FUNCTION private.next_organizer(p_candidates uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_id uuid;
BEGIN
  FOREACH v_id IN ARRAY p_candidates LOOP
    -- Waits for a deletion of that person going on right now.
    PERFORM 1 FROM public.profile p
     WHERE p.id = v_id AND p.account_status = 'active'
       FOR SHARE;
    IF FOUND
       AND NOT EXISTS (SELECT 1 FROM private.account_deletion_request q WHERE q.user_id = v_id)
       AND NOT EXISTS (SELECT 1 FROM public.player_ban b
                        WHERE b.player_id = v_id AND b.is_active AND b.enforced
                          AND (b.expires_at IS NULL OR b.expires_at > now())) THEN
      RETURN v_id;
    END IF;
  END LOOP;
  RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION private.next_organizer(uuid[]) FROM PUBLIC;

CREATE FUNCTION private.notify_new_organizer(p_user_id uuid, p_tournament_id uuid, p_league_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_fr   boolean := public.lt_user_is_fr(p_user_id);
  v_name text;
  v_paid boolean;
BEGIN
  IF p_tournament_id IS NOT NULL THEN
    SELECT name, entry_fee_cents > 0 INTO v_name, v_paid FROM public.tournaments WHERE id = p_tournament_id;
  ELSE
    SELECT l.name, EXISTS (SELECT 1 FROM public.seasons s
                            WHERE s.league_id = l.id AND s.status IN ('draft', 'open') AND s.entry_fee_cents > 0)
      INTO v_name, v_paid FROM public.leagues l WHERE l.id = p_league_id;
  END IF;
  v_paid := v_paid AND NOT EXISTS (SELECT 1 FROM public.player_stripe_account a
                                    WHERE a.player_id = p_user_id AND a.onboarding_completed);

  PERFORM public.insert_notifications(jsonb_build_array(jsonb_build_object(
    'user_id', p_user_id,
    'type', CASE WHEN p_league_id IS NULL THEN 'tournament_updated' ELSE 'league_member_approved' END,
    'target_id', COALESCE(p_tournament_id, p_league_id),
    'title', CASE WHEN v_fr THEN 'Tu es maintenant l''organisateur' ELSE 'You''re now the organizer' END,
    'body', CASE WHEN v_fr THEN 'L''organisateur de ' || v_name || ' a quitté Rallia. Tu prends la suite.'
                 ELSE 'The organizer of ' || v_name || ' left Rallia. You''re taking over.' END
            || CASE WHEN NOT v_paid THEN ''
                    WHEN v_fr THEN ' Configure tes paiements pour accepter de nouvelles inscriptions payantes.'
                    ELSE ' Set up your payouts to take new paid entries.' END,
    'payload', CASE WHEN p_league_id IS NULL
                    THEN jsonb_build_object('tournamentId', p_tournament_id, 'tournamentName', v_name)
                    ELSE jsonb_build_object('entityKind', 'league', 'leagueId', p_league_id) END,
    'priority', 'high')));
END;
$function$;
REVOKE ALL ON FUNCTION private.notify_new_organizer(uuid, uuid, uuid) FROM PUBLIC;

-- Tells the people left behind by a player who goes: the organizers once
-- entries are closed, and the doubles partner.
CREATE FUNCTION private.notify_player_gone(p_registration_id uuid, p_user_id uuid, p_tell_organizers boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_rows jsonb;
BEGIN
  SELECT jsonb_agg(jsonb_build_object(
    'user_id', w.uid,
    'type', CASE WHEN w.is_partner THEN 'tournament_partner_withdrew' ELSE 'tournament_updated' END,
    'target_id', w.tournament_id,
    'title', CASE WHEN w.is_partner AND w.fr THEN 'Équipe retirée'
                  WHEN w.is_partner THEN 'Team withdrawn'
                  WHEN w.fr THEN 'Un joueur a quitté le tournoi'
                  ELSE 'A player left the tournament' END,
    'body', CASE
      WHEN w.is_partner THEN w.refund
        || CASE WHEN w.fr THEN 'Ton partenaire a quitté Rallia, ton équipe est retirée de ' || w.name || '.'
                ELSE 'Your partner left Rallia, so your team is out of ' || w.name || '.' END
      WHEN w.fr THEN 'Un joueur inscrit à ' || w.name || ' a quitté Rallia. Ses parties à venir sont perdues par forfait.'
      ELSE 'A player entered in ' || w.name || ' left Rallia. Their upcoming games are lost by walkover.' END,
    'payload', jsonb_build_object('tournamentId', w.tournament_id, 'tournamentName', w.name, 'registrationId', p_registration_id),
    'priority', 'high'))
    INTO v_rows
    FROM (
      SELECT o.uid, o.is_partner, r.tournament_id, t.name, l.fr,
             CASE WHEN o.uid <> r.user_id OR g.cents = 0 THEN ''
                  WHEN l.fr THEN 'Remboursement : ' || private.lt_money_text(g.cents, g.currency, true) || '. '
                  ELSE 'Refund: ' || private.lt_money_text(g.cents, g.currency, false) || '. ' END AS refund
        FROM public.tournament_registrations r
        JOIN public.tournaments t ON t.id = r.tournament_id
        CROSS JOIN LATERAL (
          SELECT u AS uid, true AS is_partner FROM unnest(ARRAY[r.user_id, r.partner_user_id]) u
          UNION ALL
          SELECT u, false FROM (SELECT t.organizer_id AS u UNION
                                SELECT c.user_id FROM public.tournament_co_organizers c WHERE c.tournament_id = t.id) x
           WHERE p_tell_organizers AND u IS DISTINCT FROM r.user_id AND u IS DISTINCT FROM r.partner_user_id) o
        CROSS JOIN LATERAL (SELECT public.lt_user_is_fr(o.uid) AS fr) l
        LEFT JOIN LATERAL (SELECT private.lt_refund_granted_cents(p) AS cents, p.currency::text AS currency
                             FROM public.lt_registration_payment p
                            WHERE p.tournament_registration_id = r.id AND p.status = 'succeeded'
                            ORDER BY p.created_at DESC LIMIT 1) g0 ON true
        CROSS JOIN LATERAL (SELECT COALESCE(g0.cents, 0) AS cents, g0.currency) g
       WHERE r.id = p_registration_id AND o.uid IS NOT NULL AND o.uid <> p_user_id) w;
  IF v_rows IS NOT NULL THEN
    PERFORM public.insert_notifications(v_rows);
  END IF;
END;
$function$;
REVOKE ALL ON FUNCTION private.notify_player_gone(uuid, uuid, boolean) FROM PUBLIC;

-- Every payment sheet open for a place this person holds or shares.
CREATE FUNCTION private.payments_in_progress(p_user_id uuid)
 RETURNS SETOF uuid
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT p.id
    FROM public.lt_registration_payment p
    LEFT JOIN public.tournament_registrations r ON r.id = p.tournament_registration_id
   WHERE p.status = 'pending' AND p_user_id IN (p.payer_user_id, r.user_id, r.partner_user_id);
$function$;
REVOKE ALL ON FUNCTION private.payments_in_progress(uuid) FROM PUBLIC;

-- Takes the person out of every active event and says what it did, amounts
-- included. The confirmation screen shows the result of this same function.
CREATE FUNCTION private.leave_active_events(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_claims text := current_setting('request.jwt.claims', true);
  v_sub    text := current_setting('request.jwt.claim.sub', true);
  v_done   jsonb := '[]';
  v_next   uuid;
  v_paid   uuid;
  v_kept   integer;
  v_card   integer;
  v_credit integer;
  t        public.tournaments;
  l        public.leagues;
  s        public.seasons;
  r        record;
  m        record;
  b        record;
BEGIN
  -- 1. Events they run.
  FOR t IN
    SELECT * FROM public.tournaments
     WHERE organizer_id = p_user_id AND status IN ('registration_open', 'registration_closed', 'in_progress')
     ORDER BY id FOR UPDATE
  LOOP
    v_next := private.next_organizer(ARRAY(
      SELECT user_id FROM public.tournament_co_organizers
       WHERE tournament_id = t.id AND user_id <> p_user_id ORDER BY added_at, user_id));
    IF v_next IS NOT NULL THEN
      UPDATE public.tournaments
         SET organizer_id = v_next, organizer_display_name = NULL, version = version + 1, updated_at = now()
       WHERE id = t.id;
      DELETE FROM public.tournament_co_organizers WHERE tournament_id = t.id AND user_id = v_next;
      INSERT INTO public.leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
      VALUES ('tournament', t.id, 'organizer_handed_over', p_user_id, jsonb_build_object('organizer_id', v_next));
      PERFORM private.notify_new_organizer(v_next, t.id, NULL);
      v_done := v_done || jsonb_build_object('action', 'hand_over', 'kind', 'tournament', 'id', t.id, 'name', t.name,
        'players', (SELECT count(DISTINCT u) FROM public.tournament_registrations x
                      CROSS JOIN LATERAL unnest(ARRAY[x.user_id, x.partner_user_id]) u
                     WHERE x.tournament_id = t.id AND x.status = 'registered' AND u <> p_user_id),
        'to_name', (SELECT COALESCE(NULLIF(display_name, ''), first_name) FROM public.profile WHERE id = v_next));
    ELSE
      PERFORM private.act_as(p_user_id);
      SELECT * INTO b FROM public.lt_cancel_refund_preview(t.id);
      v_done := v_done || jsonb_build_object('action', 'cancel', 'kind', 'tournament', 'id', t.id, 'name', t.name,
        'players', (SELECT count(DISTINCT u) FROM public.tournament_registrations x
                      CROSS JOIN LATERAL unnest(ARRAY[x.user_id, x.partner_user_id]) u
                     WHERE x.tournament_id = t.id AND x.status = 'registered' AND u <> p_user_id),
        'entries_refunded', b.paid_count, 'card_cents', b.card_cents, 'credit_cents', b.credit_cents,
        'currency', COALESCE(b.currency, t.currency));
      PERFORM public.tournament_cancel(t.id, private.lt_organizer_left_reason(), t.version);
    END IF;
  END LOOP;

  FOR l IN
    SELECT * FROM public.leagues WHERE organizer_id = p_user_id AND status IN ('active', 'paused')
     ORDER BY id FOR UPDATE
  LOOP
    v_next := private.next_organizer(ARRAY(
      SELECT user_id FROM public.league_members
       WHERE league_id = l.id AND role = 'co_organizer' AND status = 'active' AND user_id <> p_user_id
       ORDER BY joined_at, user_id));
    IF v_next IS NOT NULL THEN
      UPDATE public.leagues SET organizer_id = v_next, version = version + 1, updated_at = now() WHERE id = l.id;
      UPDATE public.league_members
         SET role = CASE WHEN user_id = v_next THEN 'organizer' ELSE 'member' END::public.league_role,
             version = version + 1, updated_at = now()
       WHERE league_id = l.id AND user_id IN (v_next, p_user_id);
      INSERT INTO public.leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
      VALUES ('league', l.id, 'organizer_handed_over', p_user_id, jsonb_build_object('organizer_id', v_next));
      PERFORM private.notify_new_organizer(v_next, NULL, l.id);
      v_done := v_done || jsonb_build_object('action', 'hand_over', 'kind', 'league', 'id', l.id, 'name', l.name,
        'players', (SELECT count(*) FROM public.league_members x
                     WHERE x.league_id = l.id AND x.status = 'active' AND x.user_id <> p_user_id),
        'to_name', (SELECT COALESCE(NULLIF(display_name, ''), first_name) FROM public.profile WHERE id = v_next));
    ELSE
      PERFORM private.act_as(p_user_id);
      SELECT count(*) AS n, COALESCE(sum(public.lt_card_back_cents(p)), 0) AS card,
             COALESCE(sum(public.lt_credit_back_cents(p)), 0) AS credit, max(p.currency) AS cur
        INTO b
        FROM public.lt_registration_payment p
        JOIN public.seasons x ON x.id = p.season_id
       WHERE x.league_id = l.id AND x.status IN ('draft', 'open')
         AND public.lt_card_back_cents(p) + public.lt_credit_back_cents(p) > 0;
      v_done := v_done || jsonb_build_object('action', 'cancel', 'kind', 'league', 'id', l.id, 'name', l.name,
        'players', (SELECT count(*) FROM public.league_members x
                     WHERE x.league_id = l.id AND x.status = 'active' AND x.user_id <> p_user_id),
        'entries_refunded', b.n, 'card_cents', b.card, 'credit_cents', b.credit, 'currency', COALESCE(b.cur, 'CAD'));
      FOR s IN SELECT * FROM public.seasons WHERE league_id = l.id AND status IN ('draft', 'open') ORDER BY id FOR UPDATE LOOP
        PERFORM public.season_cancel(s.id, private.lt_organizer_left_reason(), s.version);
      END LOOP;
      PERFORM public.league_close(l.id, private.lt_organizer_left_reason(), l.version);
    END IF;
  END LOOP;

  -- 2. Tournaments they play in.
  FOR r IN
    SELECT x.*, y.name, y.status AS event_status, y.organizer_id, y.currency, y.bracket_type
      FROM public.tournament_registrations x
      JOIN public.tournaments y ON y.id = x.tournament_id
     WHERE p_user_id IN (x.user_id, x.partner_user_id)
       AND x.status IN ('registered', 'pending', 'waitlisted', 'payment_pending')
       AND x.forfeited_at IS NULL
       AND y.status IN ('registration_open', 'registration_closed', 'in_progress')
     ORDER BY x.id FOR UPDATE OF x, y
  LOOP
    SELECT p.id, public.lt_entry_paid_cents(p) INTO v_paid, v_kept
      FROM public.lt_registration_payment p
     WHERE p.tournament_registration_id = r.id AND p.status = 'succeeded'
     ORDER BY p.created_at DESC LIMIT 1;
    v_card := 0;
    v_credit := 0;

    IF r.status = 'payment_pending' THEN
      -- Its payment is over or never started; one under way is waited for before.
      IF NOT EXISTS (SELECT 1 FROM public.lt_registration_payment p
                      WHERE p.tournament_registration_id = r.id AND p.status = 'pending') THEN
        UPDATE public.tournament_registrations SET status = 'withdrawn', withdrawn_at = now(), version = version + 1, updated_at = now()
         WHERE id = r.id;
      END IF;
      CONTINUE;
    ELSIF r.event_status = 'registration_open' AND v_paid IS NOT NULL THEN
      -- Only the one who paid can ask, and the money goes back to them.
      PERFORM private.act_as(r.user_id);
      SELECT refundable_entry_cents INTO v_card FROM public.tournament_request_refund(r.id, r.version);
      SELECT credit_refund_cents INTO v_credit FROM public.lt_registration_payment WHERE id = v_paid;
      PERFORM private.notify_player_gone(r.id, p_user_id, false);
    ELSIF r.event_status = 'registration_open' THEN
      PERFORM private.act_as(p_user_id);
      PERFORM public.tournament_withdraw(r.id, r.version);
    ELSIF r.status = 'registered' AND r.event_status = 'in_progress' THEN
      -- The draw is out: a normal departure is a walkover, given by the organizer.
      PERFORM private.act_as(r.organizer_id);
      IF r.bracket_type = 'pool_knockout'
         AND NOT EXISTS (SELECT 1 FROM public.tournament_matches x WHERE x.tournament_id = r.tournament_id AND x.bracket_side = 'main')
         AND EXISTS (SELECT 1 FROM public.tournament_matches x WHERE x.tournament_id = r.tournament_id AND x.bracket_side = 'pool') THEN
        PERFORM public.tournament_forfeit_registration(r.id, r.version, 'account_deleted');
      ELSE
        -- First, so the notice says the opponent left.
        UPDATE public.tournament_registrations SET forfeited_at = now(), version = version + 1, updated_at = now() WHERE id = r.id;
        FOR m IN
          SELECT x.id, CASE WHEN x.player1_registration_id = r.id THEN x.player2_registration_id ELSE x.player1_registration_id END AS winner
            FROM public.tournament_matches x
           WHERE x.tournament_id = r.tournament_id AND x.status IN ('pending', 'in_progress')
             AND r.id IN (x.player1_registration_id, x.player2_registration_id)
             AND x.player1_registration_id IS NOT NULL AND x.player2_registration_id IS NOT NULL
             AND NOT x.player1_is_bye AND NOT x.player2_is_bye
        LOOP
          PERFORM public.tournament_override_score(m.id, m.winner, NULL, 'walkover');
        END LOOP;
      END IF;
      PERFORM private.notify_player_gone(r.id, p_user_id, true);
    ELSE
      -- Entries are closed: leaving now gives nothing back.
      UPDATE public.tournament_registrations SET status = 'withdrawn', withdrawn_at = now(), version = version + 1, updated_at = now()
       WHERE id = r.id;
      INSERT INTO public.leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
      VALUES ('registration', r.id, 'withdraw', p_user_id,
              jsonb_build_object('tournament_id', r.tournament_id, 'status', 'withdrawn', 'reason', 'account_deleted'));
      PERFORM private.notify_player_gone(r.id, p_user_id, r.status = 'registered');
    END IF;

    v_done := v_done || jsonb_build_object('action', 'leave', 'kind', 'tournament', 'id', r.tournament_id, 'name', r.name,
      'card_cents', v_card, 'credit_cents', v_credit,
      'kept_cents', CASE WHEN v_paid IS NULL THEN 0 ELSE v_kept - v_card END,
      'to_partner', v_paid IS NOT NULL AND r.user_id <> p_user_id, 'currency', r.currency);
  END LOOP;

  -- 3. Seasons, then leagues.
  FOR r IN
    SELECT x.id, x.status, x.version, x.season_id, y.league_id, z.name, y.currency
      FROM public.season_members x
      JOIN public.seasons y ON y.id = x.season_id
      JOIN public.leagues z ON z.id = y.league_id
     WHERE x.user_id = p_user_id AND x.status IN ('enrolled', 'pending', 'payment_pending') AND y.status = 'open'
     ORDER BY x.id FOR UPDATE OF x
  LOOP
    SELECT p.id, public.lt_entry_paid_cents(p) INTO v_paid, v_kept
      FROM public.lt_registration_payment p
     WHERE p.season_user_id = r.id AND p.status = 'succeeded' ORDER BY p.created_at DESC LIMIT 1;
    v_card := 0;
    v_credit := 0;
    IF r.status = 'payment_pending' THEN
      IF NOT EXISTS (SELECT 1 FROM public.lt_registration_payment p WHERE p.season_user_id = r.id AND p.status = 'pending') THEN
        UPDATE public.season_members SET status = 'withdrawn', withdrawn_at = now(), version = version + 1, updated_at = now() WHERE id = r.id;
      END IF;
      CONTINUE;
    END IF;
    PERFORM private.act_as(p_user_id);
    IF v_paid IS NOT NULL THEN
      SELECT refundable_entry_cents INTO v_card FROM public.season_request_refund(r.id, r.version);
      SELECT credit_refund_cents INTO v_credit FROM public.lt_registration_payment WHERE id = v_paid;
    ELSE
      PERFORM public.season_withdraw(r.season_id);
    END IF;
    v_done := v_done || jsonb_build_object('action', 'leave', 'kind', 'league', 'id', r.league_id, 'name', r.name,
      'card_cents', v_card, 'credit_cents', v_credit,
      'kept_cents', CASE WHEN v_paid IS NULL THEN 0 ELSE v_kept - v_card END,
      'to_partner', false, 'currency', r.currency);
  END LOOP;

  FOR r IN
    SELECT x.league_id, y.name FROM public.league_members x JOIN public.leagues y ON y.id = x.league_id
     WHERE x.user_id = p_user_id AND x.status IN ('active', 'pending', 'suspended') AND y.status IN ('active', 'paused')
     ORDER BY x.league_id
  LOOP
    PERFORM private.act_as(p_user_id);
    PERFORM public.league_leave(r.league_id);
    v_done := v_done || jsonb_build_object('action', 'leave', 'kind', 'league', 'id', r.league_id, 'name', r.name,
      'card_cents', 0, 'credit_cents', 0, 'kept_cents', 0, 'to_partner', false, 'currency', 'CAD');
  END LOOP;

  PERFORM set_config('request.jwt.claims', COALESCE(v_claims, ''), true), set_config('request.jwt.claim.sub', COALESCE(v_sub, ''), true);

  -- One line per event: a league can have several seasons.
  RETURN (
    SELECT COALESCE(jsonb_agg(line ORDER BY ord), '[]') FROM (
      SELECT min(ord) AS ord,
             (array_agg(e ORDER BY (e ->> 'card_cents')::bigint + COALESCE((e ->> 'kept_cents')::bigint, 0) DESC NULLS LAST, ord))[1]
             || CASE WHEN e ->> 'action' = 'leave' THEN jsonb_build_object(
                  'card_cents', sum((e ->> 'card_cents')::bigint), 'credit_cents', sum((e ->> 'credit_cents')::bigint),
                  'kept_cents', sum((e ->> 'kept_cents')::bigint)) ELSE '{}' END AS line
        FROM jsonb_array_elements(v_done) WITH ORDINALITY x(e, ord)
       GROUP BY e ->> 'action', e ->> 'kind', e ->> 'id') g);
END;
$function$;
REVOKE ALL ON FUNCTION private.leave_active_events(uuid) FROM PUBLIC;

-- An opponent who left did not miss a deadline: the notice says so.
CREATE OR REPLACE FUNCTION public.lt_notify_tournament_walkover(
    p_tm_id  uuid,
    p_winner uuid,
    p_double boolean,
    p_rule   text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_tm   tournament_matches;
    v_t    tournaments;
    v_rows jsonb;
    v_left boolean;
BEGIN
    SELECT * INTO v_tm FROM tournament_matches WHERE id = p_tm_id;
    SELECT * INTO v_t  FROM tournaments WHERE id = v_tm.tournament_id;
    v_left := p_rule IS NULL AND EXISTS (
        SELECT 1 FROM tournament_registrations r
         WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
           AND r.id <> p_winner AND r.forfeited_at IS NOT NULL);

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', u.uid,
        'type', 'tournament_match_walkover',
        'target_id', v_t.id,
        'title', CASE WHEN public.lt_user_is_fr(u.uid)
                   THEN 'Partie réglée par forfait' ELSE 'Game settled by walkover' END,
        'body', v_t.name || CASE
          -- Nobody advances.
          WHEN p_double AND public.lt_user_is_fr(u.uid) THEN
            CASE WHEN p_rule = 'no_effort'
              THEN ' : ni toi ni ton adversaire n''avez donné suite avant l''échéance. Personne n''avance.'
              ELSE ' : la partie n''a pas été jouée avant l''échéance. Personne n''avance.' END
          WHEN p_double THEN
            CASE WHEN p_rule = 'no_effort'
              THEN ': neither you nor your opponent followed up before the deadline. Nobody advances.'
              ELSE ': the game was not played before the deadline. Nobody advances.' END

          -- The side that advances.
          WHEN u.won AND v_left AND public.lt_user_is_fr(u.uid) THEN
            ' : ton adversaire a quitté le tournoi. Tu gagnes par forfait.'
          WHEN u.won AND v_left THEN ': your opponent left the tournament. You win by walkover.'
          WHEN u.won AND public.lt_user_is_fr(u.uid) THEN
            CASE p_rule
              WHEN 'no_show' THEN ' : ton adversaire ne s''est pas présenté à la partie convenue. Tu gagnes par forfait.'
              WHEN 'cancel_forfeit' THEN ' : ton adversaire a annulé la partie convenue et elle n''a pas été reprise. Tu gagnes par forfait.'
              WHEN 'one_sided' THEN ' : tu as donné tes dispos, ton adversaire n''a rien fait avant l''échéance. Tu avances par forfait.'
              WHEN 'gap_rule' THEN ' : vous avez essayé tous les deux, mais tu en as fait plus pour organiser la partie. Tu avances par forfait.'
              ELSE ' : ton adversaire n''a pas donné suite avant l''échéance. Tu avances par forfait.' END
          WHEN u.won THEN
            CASE p_rule
              WHEN 'no_show' THEN ': your opponent did not show up for the agreed game. You win by walkover.'
              WHEN 'cancel_forfeit' THEN ': your opponent cancelled the agreed game and it was not rescheduled. You win by walkover.'
              WHEN 'one_sided' THEN ': you gave your availability, your opponent did nothing before the deadline. You advance by walkover.'
              WHEN 'gap_rule' THEN ': you both tried, but you did more to get the game organized. You advance by walkover.'
              ELSE ': your opponent did not respond before the deadline. You advance by walkover.' END

          -- The side the walkover goes against. No pronoun for the opponent:
          -- we do not know how they refer to themselves.
          WHEN public.lt_user_is_fr(u.uid) THEN
            CASE p_rule
              WHEN 'no_show' THEN ' : tu n''as pas fait ton check-in à la partie convenue. Ton adversaire gagne par forfait.'
              WHEN 'cancel_forfeit' THEN ' : tu as annulé la partie convenue et elle n''a pas été reprise avant l''échéance. Ton adversaire gagne par forfait.'
              WHEN 'one_sided' THEN ' : tu n''as pas donné tes dispos avant l''échéance. Ton adversaire avance par forfait.'
              WHEN 'gap_rule' THEN ' : vous avez essayé tous les deux, mais ton adversaire en a fait plus pour organiser la partie. Le forfait va de ton côté.'
              ELSE ' : la partie a été déclarée forfait à l''échéance parce qu''aucun moment n''a été convenu de ton côté.' END
          ELSE
            CASE p_rule
              WHEN 'no_show' THEN ': you did not check in for the agreed game. Your opponent wins by walkover.'
              WHEN 'cancel_forfeit' THEN ': you cancelled the agreed game and it was not rescheduled before the deadline. Your opponent wins by walkover.'
              WHEN 'one_sided' THEN ': you did not give your availability before the deadline. Your opponent advances by walkover.'
              WHEN 'gap_rule' THEN ': you both tried, but your opponent did more to get the game organized. The walkover goes against you.'
              ELSE ': the game was forfeited at the deadline because no time was agreed on your side.' END
        END,
        'payload', jsonb_build_object(
            'tournamentId', v_t.id,
            'tournamentMatchId', v_tm.id,
            'double', p_double,
            'rule', p_rule
        ),
        'priority', 'high'
    ))
    INTO v_rows
    FROM (
        SELECT unnest(public.lt_registration_users(v_tm.player1_registration_id)) AS uid,
               (v_tm.player1_registration_id = p_winner) AS won
        UNION ALL
        SELECT unnest(public.lt_registration_users(v_tm.player2_registration_id)),
               (v_tm.player2_registration_id = p_winner)
    ) u;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;
END;
$$;
