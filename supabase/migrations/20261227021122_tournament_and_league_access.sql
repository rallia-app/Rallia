-- What a person reads of a tournament or a league, and what lets them in. Tests: event_access_rights_test.sql

CREATE FUNCTION private.takes_entries(p_tournament_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.tournaments WHERE id = p_tournament_id AND status = 'registration_open') $$;

CREATE FUNCTION private.in_pairing(p_tournament_match_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.tournament_matches m
      JOIN public.tournament_registrations r ON r.id IN (m.player1_registration_id, m.player2_registration_id)
     WHERE m.id = p_tournament_match_id AND auth.uid() IN (r.user_id, r.partner_user_id)) $$;

-- Pool players give their hours once, for every game of the pool.
CREATE FUNCTION private.plays_with(p_tournament_id uuid, p_bracket_side text, p_round smallint, p_player_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.tournament_matches m
      JOIN public.tournament_registrations me ON me.id IN (m.player1_registration_id, m.player2_registration_id)
      JOIN public.tournament_registrations other ON other.id IN (m.player1_registration_id, m.player2_registration_id)
     WHERE m.tournament_id = p_tournament_id AND m.bracket_side = p_bracket_side
       AND (p_bracket_side = 'pool' OR m.round_number = p_round)
       AND auth.uid() IN (me.user_id, me.partner_user_id)
       AND p_player_id IN (other.user_id, other.partner_user_id)) $$;

REVOKE ALL ON FUNCTION private.takes_entries(uuid), private.in_pairing(uuid), private.plays_with(uuid, text, smallint, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.takes_entries(uuid), private.in_pairing(uuid), private.plays_with(uuid, text, smallint, uuid) TO anon, authenticated, service_role;

-- Who opened a valid invitation link: the app pays for an entry without sending the link again.
CREATE TABLE private.event_link_opened (
  player_id uuid NOT NULL REFERENCES public.player (id) ON DELETE CASCADE,
  tournament_link_id uuid REFERENCES public.tournament_invite_links (id) ON DELETE CASCADE,
  league_link_id uuid REFERENCES public.league_invite_links (id) ON DELETE CASCADE,
  opened_at timestamptz NOT NULL DEFAULT now(),
  CHECK (num_nonnulls(tournament_link_id, league_link_id) = 1),
  UNIQUE NULLS NOT DISTINCT (player_id, tournament_link_id, league_link_id)
);
CREATE INDEX event_link_opened_tournament_link_idx ON private.event_link_opened (tournament_link_id);
CREATE INDEX event_link_opened_league_link_idx ON private.event_link_opened (league_link_id);
REVOKE ALL ON private.event_link_opened FROM PUBLIC, anon, authenticated;
GRANT ALL ON private.event_link_opened TO service_role;

CREATE FUNCTION private.may_enter_tournament(p_tournament public.tournaments) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT p_tournament.visibility = 'public'
      OR public.is_tournament_organizer(p_tournament.id) OR public.is_admin()
      OR (p_tournament.visibility = 'community' AND EXISTS (
            SELECT 1 FROM public.network_member n
             WHERE n.network_id = p_tournament.network_id AND n.player_id = auth.uid() AND n.status = 'active'))
      OR EXISTS (SELECT 1 FROM public.tournament_registrations r
                  WHERE r.tournament_id = p_tournament.id AND r.user_id = auth.uid() AND r.status IN ('pending', 'payment_pending'))
      OR EXISTS (SELECT 1 FROM private.event_link_opened o JOIN public.tournament_invite_links l ON l.id = o.tournament_link_id
                  WHERE o.player_id = auth.uid() AND l.tournament_id = p_tournament.id
                    AND l.revoked_at IS NULL AND (l.expires_at IS NULL OR l.expires_at > now())) $$;

CREATE FUNCTION private.may_join_league(p_league public.leagues) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT p_league.visibility = 'public'
      OR public.is_league_organizer(p_league.id) OR public.is_admin()
      OR (p_league.visibility = 'community' AND EXISTS (
            SELECT 1 FROM public.network_member n
             WHERE n.network_id = p_league.network_id AND n.player_id = auth.uid() AND n.status = 'active'))
      OR EXISTS (SELECT 1 FROM private.event_link_opened o JOIN public.league_invite_links l ON l.id = o.league_link_id
                  WHERE o.player_id = auth.uid() AND l.league_id = p_league.id
                    AND l.revoked_at IS NULL AND (l.expires_at IS NULL OR l.expires_at > now())) $$;

-- The rules of the score sheets of the app (shared-utils scoreEntry).
CREATE FUNCTION private.check_event_score(p_score text, p_first_side_won boolean,
  p_format public.match_format, p_points smallint, p_games smallint DEFAULT NULL) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $$
DECLARE
  v_sets text[];
  v_max int := CASE WHEN p_format IS NULL THEN 5 WHEN p_format = 'one_set' THEN 1 WHEN p_format = 'three_of_five' THEN 5 ELSE 3 END;
  v_target int := COALESCE(p_points, CASE p_format WHEN 'pickleball_to_11' THEN 11 WHEN 'pickleball_to_15' THEN 15 WHEN 'pickleball_to_21' THEN 21 END,
                           CASE WHEN p_format IS NULL THEN 0 ELSE LEAST(COALESCE(p_games, 6), 6) END);
  v_lead int;
  v_low int;
BEGIN
  IF p_score IS NULL THEN RETURN; END IF;
  v_sets := regexp_split_to_array(btrim(p_score), '\s+');
  IF EXISTS (SELECT 1 FROM unnest(v_sets) s WHERE s !~ '^\d{1,2}-\d{1,2}$') OR cardinality(v_sets) > v_max THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_FORMAT_INVALID';
  END IF;
  SELECT sum(sign(a - b)), min(greatest(a, b)) INTO v_lead, v_low
    FROM (SELECT split_part(s, '-', 1)::int a, split_part(s, '-', 2)::int b FROM unnest(v_sets) s) x;
  IF v_low < v_target OR v_lead = 0 OR (v_lead > 0) <> p_first_side_won THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_FORMAT_INVALID';
  END IF;
END $$;

REVOKE ALL ON FUNCTION private.may_enter_tournament(public.tournaments), private.may_join_league(public.leagues),
  private.check_event_score(text, boolean, public.match_format, smallint, smallint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.may_enter_tournament(public.tournaments), private.may_join_league(public.leagues),
  private.check_event_score(text, boolean, public.match_format, smallint, smallint) TO service_role;

CREATE OR REPLACE FUNCTION public.is_tournament_registrant(p_tournament_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM tournament_registrations r
          JOIN tournaments t ON t.id = r.tournament_id
         WHERE r.tournament_id = p_tournament_id
           AND (r.user_id = auth.uid() OR r.partner_user_id = auth.uid())
           AND (r.status IN ('registered', 'waitlisted', 'payment_pending')
                OR r.forfeited_at IS NOT NULL
                OR (r.status = 'pending' AND t.status IN ('registration_open', 'registration_closed')))
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_is_public(p_tournament_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    RETURN EXISTS (
        SELECT 1 FROM tournaments t
         WHERE t.id = p_tournament_id
           AND t.visibility = 'public'
           AND t.status <> 'draft'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_get_by_invite_token(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id   uuid := auth.uid();
    v_link        tournament_invite_links;
    v_tournament  tournaments;
    v_count       integer;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_link FROM tournament_invite_links WHERE token = p_token;
    IF v_link.id IS NULL
       OR v_link.revoked_at IS NOT NULL
       OR (v_link.expires_at IS NOT NULL AND v_link.expires_at <= now())
       OR (v_link.max_uses IS NOT NULL AND v_link.uses >= v_link.max_uses) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    SELECT * INTO v_tournament FROM tournaments WHERE id = v_link.tournament_id;
    IF v_tournament.id IS NULL OR v_tournament.status IN ('cancelled', 'archived') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    SELECT count(*) INTO v_count
      FROM tournament_registrations
     WHERE tournament_id = v_tournament.id
       AND status IN ('registered', 'pending');

    INSERT INTO private.event_link_opened (player_id, tournament_link_id)
    VALUES (v_caller_id, v_link.id) ON CONFLICT DO NOTHING;

    RETURN jsonb_build_object(
        'tournament', to_jsonb(v_tournament),
        'active_count', v_count
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.league_get_by_invite_token(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id uuid := auth.uid();
    v_link      league_invite_links;
    v_league    leagues;
    v_count     integer;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_link FROM league_invite_links WHERE token = p_token;
    IF v_link.id IS NULL
       OR v_link.revoked_at IS NOT NULL
       OR (v_link.expires_at IS NOT NULL AND v_link.expires_at <= now())
       OR (v_link.max_uses IS NOT NULL AND v_link.uses >= v_link.max_uses) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = v_link.league_id;
    IF v_league.id IS NULL OR v_league.status = 'closed' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    SELECT count(*) INTO v_count
      FROM league_members
     WHERE league_id = v_league.id
       AND status = 'active';

    INSERT INTO private.event_link_opened (player_id, league_link_id)
    VALUES (v_caller_id, v_link.id) ON CONFLICT DO NOTHING;

    RETURN jsonb_build_object(
        'league', to_jsonb(v_league),
        'active_count', v_count
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_register(p_tournament_id uuid, p_partner_id uuid DEFAULT NULL::uuid)
 RETURNS tournament_registrations
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id      uuid := auth.uid();
    v_tournament     tournaments;
    v_is_doubles     boolean;
    v_active_count   integer;
    v_initial_status registration_status;
    v_is_privileged  boolean;
    v_is_admin       boolean;
    v_existing       tournament_registrations;
    v_row            tournament_registrations;
    v_captain_name   text;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    -- Row-lock the tournament so concurrent registrations serialize and the
    -- capacity count + insert below can't race past max_participants.
    SELECT * INTO v_tournament FROM tournaments WHERE id = p_tournament_id FOR UPDATE;
    IF v_tournament.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
    END IF;

    -- Sport scope: caller must play this sport
    PERFORM public.assert_caller_plays_sport(v_tournament.sport_id);

    -- Status must allow registration
    IF v_tournament.status <> 'registration_open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_REG_CLOSED';
    END IF;

    IF NOT private.may_enter_tournament(v_tournament) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_INVITED';
    END IF;

    -- Partner validation, all modes. Entry format decides whether a partner
    -- is required (doubles/mixed_doubles) or forbidden (singles).
    v_is_doubles := v_tournament.entry_format <> 'singles';

    IF NOT v_is_doubles AND p_partner_id IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_NOT_ALLOWED';
    END IF;

    IF v_is_doubles THEN
        IF p_partner_id IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_REQUIRED';
        END IF;
        IF p_partner_id = v_caller_id
           OR NOT EXISTS (SELECT 1 FROM player WHERE id = p_partner_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_INVALID';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM player_sport ps
             WHERE ps.player_id = p_partner_id
               AND ps.sport_id  = v_tournament.sport_id
               AND ps.is_active = true
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_SPORT_MISMATCH';
        END IF;
        -- Partner can't already be in an active entry, as captain or partner.
        IF EXISTS (
            SELECT 1 FROM tournament_registrations r
             WHERE r.tournament_id = p_tournament_id
               AND r.status IN ('registered', 'pending', 'waitlisted')
               AND (r.user_id = p_partner_id OR r.partner_user_id = p_partner_id)
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_ALREADY_REGISTERED';
        END IF;
        -- Caller can't already be someone else's active partner: the
        -- UNIQUE(tournament_id, user_id) constraint only covers captains.
        IF EXISTS (
            SELECT 1 FROM tournament_registrations r
             WHERE r.tournament_id  = p_tournament_id
               AND r.status IN ('registered', 'pending', 'waitlisted')
               AND r.partner_user_id = v_caller_id
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
        END IF;
    END IF;

    -- Organizers/admins own the tournament: they always register directly as
    -- 'registered', bypassing the approval/invite gates a regular player hits.
    v_is_admin      := public.is_admin();
    v_is_privileged := public.is_tournament_organizer(p_tournament_id) OR v_is_admin;

    -- Hard rating-band gate. Runs before the mode branch so it covers open,
    -- approval AND invite_only (which returns early), and it checks both
    -- members of a doubles entry. Organizers are not exempt — they live by the
    -- band they set. Admins bypass as a support override.
    IF NOT v_is_admin THEN
        PERFORM public.lt_assert_rating_band(
            v_caller_id, v_tournament.sport_id,
            v_tournament.min_rating, v_tournament.max_rating, false);
        IF v_is_doubles THEN
            PERFORM public.lt_assert_rating_band(
                p_partner_id, v_tournament.sport_id,
                v_tournament.min_rating, v_tournament.max_rating, true);
        END IF;
    END IF;

    -- Mode-dependent initial status. The band gate above already rejected any
    -- out-of-band entrant, so 'open' now always lands on 'registered' — the
    -- soft gate's pending-for-organizer-review branch is gone.
    IF v_is_privileged OR v_tournament.registration_mode = 'open' THEN
        v_initial_status := 'registered';
    ELSIF v_tournament.registration_mode = 'approval' THEN
        v_initial_status := 'pending';
    ELSIF v_tournament.registration_mode = 'invite_only' THEN
        SELECT * INTO v_existing
          FROM tournament_registrations
         WHERE tournament_id = p_tournament_id
           AND user_id       = v_caller_id;

        -- Organizer-removed players are blocked permanently.
        IF v_existing.id IS NOT NULL AND v_existing.status = 'disqualified' THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REGISTRATION_REMOVED';
        END IF;

        IF v_existing.id IS NULL OR v_existing.status <> 'pending' THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_INVITED';
        END IF;

        -- Accept the existing invite row by flipping pending → registered.
        -- For doubles the invited captain supplies the partner at accept time.
        UPDATE tournament_registrations
           SET status          = 'registered',
               partner_user_id = COALESCE(p_partner_id, partner_user_id),
               approved_at     = now(),
               version         = version + 1,
               updated_at      = now()
         WHERE id = v_existing.id
        RETURNING * INTO v_row;

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES (
            'registration', v_row.id, 'accept_invite', v_caller_id,
            jsonb_build_object(
                'tournament_id', p_tournament_id,
                'status', v_row.status,
                'partner_user_id', v_row.partner_user_id
            )
        );

        IF v_is_doubles THEN
            SELECT first_name INTO v_captain_name FROM profile WHERE id = v_caller_id;
            PERFORM insert_notification(
                p_partner_id,
                'tournament_partner_registered',
                v_tournament.id,
                CASE WHEN public.lt_user_is_fr(p_partner_id) THEN 'Inscrit comme partenaire' ELSE 'Tournament partner' END,
                CASE WHEN public.lt_user_is_fr(p_partner_id) THEN COALESCE(v_captain_name, 'Un joueur') || ' t''a inscrit comme partenaire pour ' || v_tournament.name || '.' ELSE COALESCE(v_captain_name, 'A player') || ' registered you as their partner for ' || v_tournament.name || '.' END,
                jsonb_build_object('tournamentId', v_tournament.id, 'captainId', v_caller_id),
                'normal'
            );
        END IF;
        RETURN v_row;
    ELSE
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_REG_CLOSED';
    END IF;

    -- Look for any existing row for this (tournament, user). The UNIQUE
    -- constraint on (tournament_id, user_id) means there's at most one.
    SELECT * INTO v_existing
      FROM tournament_registrations
     WHERE tournament_id = p_tournament_id
       AND user_id       = v_caller_id;

    -- Already actively registered → block
    IF v_existing.id IS NOT NULL
       AND v_existing.status IN ('registered', 'pending', 'waitlisted') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
    END IF;

    -- Organizer-removed players are blocked permanently (checked before
    -- capacity so they get REGISTRATION_REMOVED, not TOURNAMENT_FULL).
    IF v_existing.id IS NOT NULL AND v_existing.status = 'disqualified' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REGISTRATION_REMOVED';
    END IF;

    -- Capacity check (open + approval + organizer flows). Counts active
    -- registrations only — one row per entry, so for doubles this counts teams.
    SELECT count(*) INTO v_active_count
      FROM tournament_registrations
     WHERE tournament_id = p_tournament_id
       AND status IN ('registered', 'pending');

    IF v_active_count >= v_tournament.max_participants THEN
        -- Waitlist isn't implemented in V2; surface TOURNAMENT_FULL.
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_FULL';
    END IF;

    IF v_existing.id IS NOT NULL THEN
        -- Reactivate a previously withdrawn row. partner_user_id is
        -- overwritten: re-registering with a different partner is allowed.
        UPDATE tournament_registrations
           SET status          = v_initial_status,
               partner_user_id = p_partner_id,
               withdrawn_at    = NULL,
               approved_at     = CASE
                                   WHEN v_initial_status = 'registered' THEN now()
                                   ELSE NULL
                                 END,
               version         = version + 1,
               updated_at      = now()
         WHERE id = v_existing.id
        RETURNING * INTO v_row;

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES (
            'registration', v_row.id, 're_register', v_caller_id,
            jsonb_build_object(
                'tournament_id', p_tournament_id,
                'previous_status', v_existing.status,
                'status', v_row.status,
                'partner_user_id', v_row.partner_user_id
            )
        );
    ELSE
        -- Fresh insert. UNIQUE handles the concurrent-double-tap race.
        BEGIN
            INSERT INTO tournament_registrations (tournament_id, user_id, partner_user_id, status)
            VALUES (p_tournament_id, v_caller_id, p_partner_id, v_initial_status)
            RETURNING * INTO v_row;
        EXCEPTION WHEN unique_violation THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
        END;

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES (
            'registration', v_row.id, 'register', v_caller_id,
            jsonb_build_object(
                'tournament_id', p_tournament_id,
                'status', v_row.status,
                'partner_user_id', v_row.partner_user_id
            )
        );
    END IF;

    IF v_is_doubles THEN
        SELECT first_name INTO v_captain_name FROM profile WHERE id = v_caller_id;
        PERFORM insert_notification(
            p_partner_id,
            'tournament_partner_registered',
            v_tournament.id,
            CASE WHEN public.lt_user_is_fr(p_partner_id) THEN 'Inscrit comme partenaire' ELSE 'Tournament partner' END,
            CASE WHEN public.lt_user_is_fr(p_partner_id) THEN COALESCE(v_captain_name, 'Un joueur') || ' t''a inscrit comme partenaire pour ' || v_tournament.name || '.' ELSE COALESCE(v_captain_name, 'A player') || ' registered you as their partner for ' || v_tournament.name || '.' END,
            jsonb_build_object('tournamentId', v_tournament.id, 'captainId', v_caller_id),
            'normal'
        );
    END IF;

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.league_join(p_league_id uuid)
 RETURNS league_members
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id      uuid := auth.uid();
    v_league         leagues;
    v_initial_status league_member_status;
    v_active_count   integer;
    v_existing       league_members;
    v_row            league_members;
    v_reputation     numeric;
    v_position       integer;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = p_league_id;
    IF v_league.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_NOT_FOUND';
    END IF;

    IF v_league.organizer_id = v_caller_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_MEMBER';
    END IF;

    IF v_league.status <> 'active' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_NOT_ACTIVE';
    END IF;

    PERFORM public.assert_caller_plays_sport(v_league.sport_id);

    SELECT * INTO v_existing
      FROM league_members
     WHERE league_id = p_league_id AND user_id = v_caller_id
     FOR UPDATE;

    -- An organizer invite: accepting it is what Join means for the invitee.
    -- Ahead of ALREADY_MEMBER (which used to swallow this whole branch) and
    -- ahead of the rating and capacity gates, on purpose. An invited player is
    -- also not subject to the cap — the organizer already chose them.
    IF v_existing.id IS NOT NULL
       AND v_existing.status = 'pending'
       AND v_existing.invited_by IS NOT NULL THEN
        UPDATE league_members
           SET status      = 'active',
               approved_at = now(),
               version     = version + 1,
               updated_at  = now()
         WHERE id = v_existing.id
        RETURNING * INTO v_row;

        -- Joining for real clears any queue entry they were holding.
        UPDATE league_member_waitlist
           SET promoted_at = now()
         WHERE league_id = p_league_id AND user_id = v_caller_id AND promoted_at IS NULL;

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES (
            'membership', v_row.id, 'accept_invite', v_caller_id,
            jsonb_build_object('league_id', p_league_id, 'status', v_row.status)
        );
        RETURN v_row;
    END IF;

    -- 'pending' still lands here when invited_by IS NULL: a self-request
    -- awaiting approval, for which ALREADY_MEMBER is the right answer.
    IF v_existing.id IS NOT NULL AND v_existing.status IN ('active', 'pending', 'suspended') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_MEMBER';
    END IF;

    -- No invite to accept, so an invite-only league cannot be self-joined.
    IF v_league.join_mode = 'invite_only' OR NOT private.may_join_league(v_league) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_INVITED';
    END IF;

    -- Rating gate. No-ops when both bounds are NULL, so it is called
    -- unconditionally. assert_caller_plays_sport above already required an
    -- active player_sport row, which is why the helper needs no is_active
    -- filter of its own.
    PERFORM public.lt_assert_rating_band(
        v_caller_id, v_league.sport_id, v_league.min_rating, v_league.max_rating
    );

    -- Reputation gate. Reads player_reputation (the live store); no row means
    -- no events yet, which is a clean record, not a zero.
    IF v_league.min_reputation IS NOT NULL THEN
        SELECT COALESCE(
                 (SELECT pr.reputation_score
                    FROM player_reputation pr
                   WHERE pr.player_id = v_caller_id),
                 100
               )
          INTO v_reputation;

        IF v_reputation < v_league.min_reputation THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REPUTATION_GATE_NOT_MET';
        END IF;
    END IF;

    -- Capacity. Counted after the gates so a player who could never join is
    -- told why, rather than being queued behind a rule they don't meet.
    -- A suspended member's seat is held for them (the promotion trigger's
    -- stance), so it counts here too.
    SELECT count(*) INTO v_active_count
      FROM league_members
     WHERE league_id = p_league_id AND status IN ('active', 'suspended');

    IF v_league.member_capacity IS NOT NULL
       AND v_active_count >= v_league.member_capacity THEN

        IF NOT COALESCE(v_league.waitlist_enabled, false) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_FULL';
        END IF;

        -- Queue them. Idempotent: an existing un-promoted row keeps its place
        -- rather than losing it by re-tapping Join.
        IF NOT EXISTS (
            SELECT 1 FROM league_member_waitlist
             WHERE league_id = p_league_id AND user_id = v_caller_id AND promoted_at IS NULL
        ) THEN
            SELECT COALESCE(max(position), 0) + 1 INTO v_position
              FROM league_member_waitlist
             WHERE league_id = p_league_id AND promoted_at IS NULL;

            INSERT INTO league_member_waitlist (league_id, user_id, position)
            VALUES (p_league_id, v_caller_id, v_position)
            ON CONFLICT (league_id, user_id) DO UPDATE
               SET position = EXCLUDED.position, joined_at = now(), promoted_at = NULL;
        END IF;

        -- Hold a 'pending' membership so the queued player appears on the
        -- roster and in the organizer's Requests tab, and so the promotion
        -- trigger has a row to flip.
        IF v_existing.id IS NOT NULL THEN
            UPDATE league_members
               SET status      = 'pending',
                   approved_at = NULL,
                   left_at     = NULL,
                   version     = version + 1,
                   updated_at  = now()
             WHERE id = v_existing.id
            RETURNING * INTO v_row;
        ELSE
            INSERT INTO league_members (league_id, user_id, role, status)
            VALUES (p_league_id, v_caller_id, 'member', 'pending')
            RETURNING * INTO v_row;
        END IF;

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES ('membership', v_row.id, 'waitlist_join', v_caller_id,
                jsonb_build_object('league_id', p_league_id,
                                   'position', (SELECT position FROM league_member_waitlist
                                                 WHERE league_id = p_league_id
                                                   AND user_id = v_caller_id
                                                   AND promoted_at IS NULL)));

        RETURN v_row;
    END IF;

    IF v_league.join_mode = 'open' THEN
        v_initial_status := 'active';
    ELSE
        v_initial_status := 'pending';
    END IF;

    IF v_existing.id IS NOT NULL AND v_existing.status = 'inactive' THEN
        UPDATE league_members
           SET status      = v_initial_status,
               approved_at = CASE WHEN v_initial_status = 'active' THEN now() ELSE NULL END,
               left_at     = NULL,
               version     = version + 1,
               updated_at  = now()
         WHERE id = v_existing.id
        RETURNING * INTO v_row;
    ELSE
        INSERT INTO league_members (league_id, user_id, role, status, approved_at)
        VALUES (
            p_league_id, v_caller_id, 'member', v_initial_status,
            CASE WHEN v_initial_status = 'active' THEN now() ELSE NULL END
        )
        RETURNING * INTO v_row;
    END IF;

    -- Joining for real clears any queue entry they were holding.
    UPDATE league_member_waitlist
       SET promoted_at = now()
     WHERE league_id = p_league_id AND user_id = v_caller_id AND promoted_at IS NULL;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'membership', v_row.id, 'join', v_caller_id,
        jsonb_build_object('league_id', p_league_id, 'status', v_row.status)
    );

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_begin_paid_registration(p_tournament_id uuid, p_partner_user_id uuid DEFAULT NULL::uuid, p_terms_version integer DEFAULT NULL::integer)
 RETURNS TABLE(payment_id uuid, registration_id uuid, entry_cents integer, entry_tax_cents integer, service_fee_cents integer, fee_tax_cents integer, amount_charged_cents integer, credit_applied_cents integer, organizer_amount_cents integer, fee_payer fee_payer_enum, payout_timing payout_timing_enum, currency character varying, organizer_id uuid, organizer_stripe_account_id text, organizer_onboarded boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller   uuid := auth.uid();
    v_t        tournaments;
    v_pol      record;
    v_fee      integer;
    v_fee_tax  integer;
    v_entry_tax integer;
    v_entry_chg integer;
    v_total    integer;
    v_org      integer;
    v_active   integer;
    v_existing tournament_registrations;
    v_reg      tournament_registrations;
    v_psa      player_stripe_account;
    v_pay_id   uuid;
    v_credit   integer := 0;
    v_is_invite_accept boolean := false;
    v_is_doubles     boolean;
    v_is_admin       boolean;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    -- The player must have accepted the current participation terms.
    IF p_terms_version IS DISTINCT FROM (SELECT max(version) FROM lt_participation_terms) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TERMS_ACCEPTANCE_REQUIRED';
    END IF;

    -- Row-lock so the capacity count below and the reservation can't race.
    SELECT * INTO v_t FROM tournaments WHERE id = p_tournament_id FOR UPDATE;
    IF v_t.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
    END IF;

    PERFORM public.assert_caller_plays_sport(v_t.sport_id);

    IF v_t.status <> 'registration_open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_REG_CLOSED';
    END IF;
    IF NOT private.may_enter_tournament(v_t) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PAID_REG_MODE_UNSUPPORTED';
    END IF;
    IF v_t.entry_fee_cents <= 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_PAID';
    END IF;

    -- ---------------------------------------------- partner / entry format
    v_is_doubles := v_t.entry_format <> 'singles';

    IF NOT v_is_doubles AND p_partner_user_id IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_NOT_ALLOWED';
    END IF;

    IF v_is_doubles THEN
        IF p_partner_user_id IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_REQUIRED';
        END IF;
        IF p_partner_user_id = v_caller
           OR NOT EXISTS (SELECT 1 FROM player WHERE id = p_partner_user_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_INVALID';
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM player_sport ps
             WHERE ps.player_id = p_partner_user_id
               AND ps.sport_id  = v_t.sport_id
               AND ps.is_active = true
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_SPORT_MISMATCH';
        END IF;
        -- Already in a live entry, as captain or partner. 'Live' includes a
        -- payment still in its window, matching the capacity rule below: an
        -- expired reservation frees the player once the reaper clears it.
        IF EXISTS (
            SELECT 1 FROM tournament_registrations r
             LEFT JOIN lt_registration_payment p
               ON p.tournament_registration_id = r.id AND p.status = 'pending'
             WHERE r.tournament_id = p_tournament_id
               AND (r.user_id = p_partner_user_id OR r.partner_user_id = p_partner_user_id)
               AND (
                    r.status IN ('registered', 'pending', 'waitlisted')
                    OR (r.status = 'payment_pending' AND p.id IS NOT NULL AND p.expires_at > now())
               )
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_ALREADY_REGISTERED';
        END IF;
        -- UNIQUE(tournament_id, user_id) only covers captains, so check the
        -- caller isn't already somebody else's partner.
        IF EXISTS (
            SELECT 1 FROM tournament_registrations r
             LEFT JOIN lt_registration_payment p
               ON p.tournament_registration_id = r.id AND p.status = 'pending'
             WHERE r.tournament_id   = p_tournament_id
               AND r.partner_user_id = v_caller
               AND (
                    r.status IN ('registered', 'pending', 'waitlisted')
                    OR (r.status = 'payment_pending' AND p.id IS NOT NULL AND p.expires_at > now())
               )
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
        END IF;
    END IF;

    -- ------------------------------------------------- hard rating-band gate
    -- Same rule as tournament_register: organizers live by the band they set,
    -- admins bypass as a support override, and both members of a doubles entry
    -- are checked. Runs before any row is written so nobody pays to be refused.
    v_is_admin := public.is_admin();

    IF NOT v_is_admin THEN
        PERFORM public.lt_assert_rating_band(
            v_caller, v_t.sport_id, v_t.min_rating, v_t.max_rating, false);
        IF v_is_doubles THEN
            PERFORM public.lt_assert_rating_band(
                p_partner_user_id, v_t.sport_id, v_t.min_rating, v_t.max_rating, true);
        END IF;
    END IF;

    -- The caller's existing row. An outstanding organizer invite (pending +
    -- invited_by) lets them pay to claim the reserved slot even when the
    -- tournament isn't in 'open' registration mode.
    SELECT * INTO v_existing
      FROM tournament_registrations
     WHERE tournament_id = p_tournament_id AND user_id = v_caller;
    v_is_invite_accept := v_existing.id IS NOT NULL
                          AND v_existing.status = 'pending'
                          AND v_existing.invited_by IS NOT NULL;

    -- Organizer-removed players are blocked permanently, as in the free path.
    -- Checked before capacity so they get REGISTRATION_REMOVED, not
    -- TOURNAMENT_FULL.
    IF v_existing.id IS NOT NULL AND v_existing.status = 'disqualified' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REGISTRATION_REMOVED';
    END IF;

    -- Paid approval flows (pay vs. approval ordering) are a later slice; the one
    -- non-open path supported here is claiming an organizer invite.
    IF v_t.registration_mode <> 'open' AND NOT v_is_invite_accept THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PAID_REG_MODE_UNSUPPORTED';
    END IF;

    -- Capacity: count everyone else's live slots (active or a non-expired
    -- pending payment). The caller's own row never blocks them.
    SELECT count(*) INTO v_active
      FROM tournament_registrations tr
      LEFT JOIN lt_registration_payment p
        ON p.tournament_registration_id = tr.id AND p.status = 'pending'
     WHERE tr.tournament_id = p_tournament_id
       AND tr.user_id <> v_caller
       AND (
            tr.status IN ('registered', 'pending')
            OR (tr.status = 'payment_pending' AND p.id IS NOT NULL AND p.expires_at > now())
       );
    IF v_active >= v_t.max_participants THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_FULL';
    END IF;

    -- Reuse the caller's existing row if present; block if already confirmed or a
    -- non-invite pending (e.g. approval-mode self-register awaiting the organizer).
    IF v_existing.id IS NOT NULL THEN
        IF v_existing.status = 'registered'
           OR (v_existing.status = 'pending' AND NOT v_is_invite_accept) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_REGISTERED';
        END IF;
        UPDATE tournament_registrations
           SET status          = 'payment_pending',
               partner_user_id = p_partner_user_id,
               terms_version   = p_terms_version,
               terms_accepted_at = CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END,
               withdrawn_at    = NULL,
               version         = version + 1,
               updated_at      = now()
         WHERE id = v_existing.id
        RETURNING * INTO v_reg;

        -- Supersede any still-open pending payment for this registration.
        UPDATE lt_registration_payment
           SET status = 'cancelled', updated_at = now()
         WHERE tournament_registration_id = v_reg.id AND status = 'pending';
    ELSE
        INSERT INTO tournament_registrations (
            tournament_id, user_id, partner_user_id, status,
            terms_version, terms_accepted_at
        )
        VALUES (
            p_tournament_id, v_caller, p_partner_user_id, 'payment_pending',
            p_terms_version, CASE WHEN p_terms_version IS NULL THEN NULL ELSE now() END
        )
        RETURNING * INTO v_reg;
    END IF;

    -- Resolve the effective fee (+ tax on it) and snapshot the breakdown.
    SELECT * INTO v_pol FROM public.resolve_service_fee_policy(
        v_t.organizer_id, v_t.fee_pct_bps_override, v_t.fee_flat_cents_override, v_t.fee_cap_cents_override);
    v_fee     := public.compute_service_fee_cents(v_t.entry_fee_cents, v_pol.pct_bps, v_pol.flat_cents, v_pol.cap_cents);
    v_fee_tax := public.compute_fee_tax_cents(v_fee);

    -- Entry tax, on the LISTED entry, before credit. 'none' and 'included'
    -- both leave v_entry_chg at the listed price, so the charge is unchanged.
    v_entry_tax := public.compute_entry_tax_cents(v_t.entry_fee_cents, v_t.entry_tax_mode);
    v_entry_chg := public.lt_entry_charged_cents(v_t.entry_fee_cents, v_entry_tax, v_t.entry_tax_mode);

    IF v_t.fee_payer = 'player_pays' THEN
        v_total := v_entry_chg + v_fee + v_fee_tax;
        v_org   := v_entry_chg;
    ELSE
        v_total := v_entry_chg;
        v_org   := GREATEST(v_entry_chg - v_fee - v_fee_tax, 0);
    END IF;

    -- Referral credit — Rallia-run (house) events only. Reserved BEFORE the
    -- ledger insert against a pre-generated payment id (the redemption FK is
    -- deferred), so the ledger row is written exactly once, with final
    -- amounts. reserve_player_credit locks the credit rows, so two
    -- concurrent registrations can't double-spend; the floor keeps a partial
    -- draw clear of Stripe's application-fee minimum.
    v_pay_id := gen_random_uuid();
    IF EXISTS (SELECT 1 FROM profile pr WHERE pr.id = v_t.organizer_id AND pr.is_house_organizer) THEN
        v_credit := public.reserve_player_credit(v_caller, v_pay_id, v_total, v_fee + v_fee_tax);
        IF v_credit > 0 THEN
            v_total := v_total - v_credit;
            v_org   := GREATEST(v_org - v_credit, 0);
        END IF;
    END IF;

    -- A credit Rallia grants and nobody reimburses is a price reduction, so
    -- the entry tax rides on what the player actually pays for the entry, not
    -- on the listed price. The floor keeps fee + fee tax out of the credit, so
    -- everything drawn came off the entry side. Carved out of the paid amount
    -- in both modes: a fully covered registration carries no tax at all.
    IF v_credit > 0 AND v_t.entry_tax_mode <> 'none' THEN
        v_entry_tax := public.compute_entry_tax_cents(
            GREATEST(v_entry_chg - v_credit, 0), 'included');
    END IF;

    INSERT INTO lt_registration_payment (
        id, tournament_registration_id, payer_user_id, organizer_id,
        entry_cents, entry_tax_cents, entry_tax_mode,
        service_fee_cents, fee_tax_cents, fee_payer,
        amount_charged_cents, credit_applied_cents, organizer_amount_cents, currency,
        payout_timing, status, expires_at
    ) VALUES (
        v_pay_id, v_reg.id, v_caller, v_t.organizer_id,
        v_t.entry_fee_cents, v_entry_tax, v_t.entry_tax_mode,
        v_fee, v_fee_tax, v_t.fee_payer,
        v_total, v_credit, v_org, v_t.currency,
        v_t.payout_timing, 'pending', now() + interval '15 minutes'
    );

    SELECT * INTO v_psa FROM player_stripe_account WHERE player_id = v_t.organizer_id;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('registration', v_reg.id, 'begin_paid_registration', v_caller,
            jsonb_build_object('payment_id', v_pay_id, 'amount_charged_cents', v_total, 'invite_accept', v_is_invite_accept,
                               'terms_version', p_terms_version));

    payment_id                  := v_pay_id;
    registration_id             := v_reg.id;
    entry_cents                 := v_t.entry_fee_cents;
    entry_tax_cents             := v_entry_tax;
    service_fee_cents           := v_fee;
    fee_tax_cents               := v_fee_tax;
    amount_charged_cents        := v_total;
    credit_applied_cents        := v_credit;
    organizer_amount_cents      := v_org;
    fee_payer                   := v_t.fee_payer;
    payout_timing               := v_t.payout_timing;
    currency                    := v_t.currency;
    organizer_id                := v_t.organizer_id;
    organizer_stripe_account_id := v_psa.stripe_account_id;
    organizer_onboarded         := COALESCE(v_psa.onboarding_completed, false);
    RETURN NEXT;
END;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_override_score(p_tournament_match_id uuid, p_winner_registration_id uuid DEFAULT NULL::uuid, p_score text DEFAULT NULL::text, p_outcome tournament_match_status DEFAULT 'completed'::tournament_match_status)
 RETURNS tournament_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    -- How long after completion an organizer can still fix the final. Same
    -- constant as 20260729120000; the window is not what this migration changes.
    c_window constant interval := interval '24 hours';

    v_caller_id       uuid := auth.uid();
    v_tm              tournament_matches;
    v_t               tournaments;
    v_next            tournament_matches;
    v_row             tournament_matches;
    v_post_completion boolean := false;
    v_score           text    := p_score;
    v_winner          uuid    := p_winner_registration_id;
    v_is_org          boolean;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    IF p_outcome NOT IN ('completed', 'walkover', 'retired', 'cancelled') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_OUTCOME';
    END IF;

    SELECT * INTO v_tm FROM tournament_matches
     WHERE id = p_tournament_match_id FOR UPDATE;
    IF v_tm.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_MATCH_NOT_FOUND';
    END IF;

    v_is_org := public.is_tournament_organizer(v_tm.tournament_id) OR public.is_admin();

    IF NOT v_is_org THEN
        -- Participant self-report: the caller must be on one of the two
        -- registrations of THIS match (doubles partners included).
        IF NOT EXISTS (
            SELECT 1 FROM tournament_registrations tr
             WHERE tr.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
               AND v_caller_id IN (tr.user_id, tr.partner_user_id)
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
        END IF;
        -- Record, never correct: a fresh completed result with a real score,
        -- on a pairing that has no game bound to it. Everything else (walkover,
        -- retirement, cancellation, corrections, dispute resolution) stays an
        -- organizer call.
        IF p_outcome <> 'completed' THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_OUTCOME';
        END IF;
        IF v_tm.status NOT IN ('pending', 'in_progress')
           OR v_tm.winner_registration_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_OVERRIDABLE';
        END IF;
        IF v_tm.match_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_ALREADY_LINKED';
        END IF;
        IF p_score IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_REQUIRED';
        END IF;
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;

    IF v_t.status = 'in_progress' THEN
        v_post_completion := false;
    ELSIF v_t.status = 'completed' AND v_is_org THEN
        -- Grace window on the finished tournament, organizer-only: a
        -- participant on a completed tournament falls through to the refusal.
        -- A NULL completed_at means a pre-20260714120000 row that was never
        -- stamped; treat it as closed rather than guessing an anchor.
        IF v_t.completed_at IS NULL OR now() >= v_t.completed_at + c_window THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CORRECTION_WINDOW_CLOSED';
        END IF;
        v_post_completion := true;
    ELSE
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_IN_PROGRESS';
    END IF;

    -- Every settled shape is overridable, walkover and cancelled included: the
    -- automated ladder's calls have to be reversible from the app.
    IF v_tm.status NOT IN ('pending', 'in_progress', 'disputed',
                           'completed', 'walkover', 'retired', 'cancelled') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_OVERRIDABLE';
    END IF;

    IF v_tm.player1_is_bye OR v_tm.player2_is_bye
       OR v_tm.player1_registration_id IS NULL
       OR v_tm.player2_registration_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_SLOTS_INCOMPLETE';
    END IF;

    -- Shape the write per outcome.
    IF p_outcome = 'cancelled' THEN
        -- A pool row nobody played counts for neither player. A bracket slot
        -- cannot simply vanish: somebody has to advance.
        IF v_tm.pool_number IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001',
                MESSAGE = 'CANCEL_NEEDS_BRACKET_OUTCOME';
        END IF;
        v_winner := NULL;
        v_score  := NULL;
    ELSE
        IF v_winner IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINNER_REQUIRED';
        END IF;
        IF v_winner NOT IN (v_tm.player1_registration_id, v_tm.player2_registration_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINNER_NOT_IN_MATCH';
        END IF;
        -- A walkover carries the format's forfeit score (Jean, 2026-08-23:
        -- 8-0 or 6-0 6-0), fixed by the format and not by the caller: an
        -- organizer holding a real score records completed or retired.
        IF p_outcome = 'completed' THEN
            PERFORM private.check_event_score(p_score, v_winner = v_tm.player1_registration_id,
                                              v_t.match_format, v_t.points_per_game, v_t.games_per_set);
        ELSIF length(p_score) > 60 THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_FORMAT_INVALID';
        END IF;
        IF p_outcome = 'walkover' THEN
            v_score := public.lt_forfeit_score(
                v_t.match_format, v_t.games_per_set, v_t.points_per_game,
                v_winner = v_tm.player1_registration_id);
        END IF;
    END IF;

    -- Correcting a row whose winner already advanced AND played on would
    -- invalidate that result.
    IF v_tm.next_match_id IS NOT NULL THEN
        SELECT * INTO v_next FROM tournament_matches
         WHERE id = v_tm.next_match_id FOR UPDATE;
        IF v_next.id IS NOT NULL
           AND (v_next.status = 'completed'
                OR v_next.winner_registration_id IS NOT NULL
                OR v_next.score IS NOT NULL) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NEXT_MATCH_ALREADY_PLAYED';
        END IF;
    END IF;

    UPDATE tournament_matches
       SET winner_registration_id = v_winner,
           score                  = v_score,
           status                 = p_outcome,
           -- A cancelled row was never played, so it keeps no played_at.
           played_at              = CASE WHEN p_outcome = 'cancelled' THEN NULL ELSE now() END,
           version                = version + 1,
           updated_at             = now()
     WHERE id = p_tournament_match_id
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'tournament_match', v_row.id,
        CASE WHEN v_is_org THEN 'override_score' ELSE 'player_record_score' END,
        v_caller_id,
        jsonb_build_object(
            'tournament_id', v_row.tournament_id,
            'round', v_row.round_number,
            'position', v_row.match_position,
            'pool_number', v_row.pool_number,
            'outcome', p_outcome::text,
            'winner_registration_id', v_winner,
            'score', v_score,
            'previous_status', v_tm.status,
            'post_completion', v_post_completion
        )
    );

    IF v_winner IS NOT NULL THEN
        PERFORM public.lt_advance_tournament_winner(v_row.id, v_winner);
    END IF;

    -- Being walked over is news the loser cannot infer from the bracket.
    IF p_outcome = 'walkover' THEN
        PERFORM public.lt_notify_tournament_walkover(v_row.id, v_winner, false);
    END IF;

    IF v_post_completion THEN
        BEGIN
            PERFORM public.award_tournament_ranking_points(v_row.tournament_id);
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'award_tournament_ranking_points failed after correcting tournament %: %',
                v_row.tournament_id, SQLERRM;
        END;
    END IF;

    RETURN v_row;
END;
$function$;

CREATE OR REPLACE FUNCTION public.session_record_score(p_session_match_id uuid, p_winner_team pairing_team, p_score text DEFAULT NULL::text, p_status session_match_status DEFAULT 'completed'::session_match_status, p_version_was integer DEFAULT NULL::integer)
 RETURNS session_matches
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    -- How long after a session completes an organizer can still fix a score.
    c_window   constant interval := interval '24 hours';

    v_caller   uuid := auth.uid();
    v_match    session_matches;
    v_session  sessions;
    v_season   seasons;
    v_row      session_matches;
    v_is_org   boolean;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_match FROM session_matches WHERE id = p_session_match_id;
    IF v_match.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_FOUND';
    END IF;

    SELECT * INTO v_session FROM sessions WHERE id = v_match.session_id;
    SELECT * INTO v_season FROM seasons WHERE id = v_session.season_id;

    v_is_org := public.is_league_organizer(v_season.league_id) OR public.is_admin();

    IF NOT v_is_org THEN
        -- Participant self-report on their own standard pairing only.
        IF NOT (v_caller = ANY (v_match.team_a_user_ids || v_match.team_b_user_ids)) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
        END IF;
        IF v_match.is_drill OR v_match.is_three_player THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_SELF_SCOREABLE';
        END IF;
        -- Record, never correct: unscored pairing, no bound game, real score,
        -- and only a plain completed result (walkover/retired are organizer
        -- calls under the arbitration flow).
        IF v_match.status NOT IN ('pending', 'in_progress') OR v_match.winner_team IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_SCORED';
        END IF;
        IF v_match.match_id IS NOT NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_ALREADY_LINKED';
        END IF;
        IF p_status <> 'completed' THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_STATUS';
        END IF;
        IF p_score IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SCORE_REQUIRED';
        END IF;
        -- No post-completion correction window for participants.
        IF v_session.status NOT IN ('published', 'in_progress') THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_NOT_ACTIVE';
        END IF;
    END IF;

    -- Active session, or a finished one still inside its correction window.
    IF v_session.status IN ('published', 'in_progress') THEN
        NULL;
    ELSIF v_session.status = 'completed' THEN
        -- A NULL completed_at means a row finished before the column was
        -- stamped; treat it as closed rather than guessing an anchor.
        IF v_session.completed_at IS NULL OR now() >= v_session.completed_at + c_window THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CORRECTION_WINDOW_CLOSED';
        END IF;
    ELSE
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_NOT_ACTIVE';
    END IF;

    IF p_status NOT IN ('completed', 'retired', 'walkover') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_STATUS';
    END IF;
    IF p_winner_team IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINNER_REQUIRED';
    END IF;
    IF p_status = 'completed' THEN
        PERFORM private.check_event_score(p_score, p_winner_team = 'a', v_session.match_format, v_session.points_per_game);
    END IF;

    UPDATE session_matches
       SET score = p_score, winner_team = p_winner_team, status = p_status,
           played_at = now(), version = version + 1, updated_at = now()
     WHERE id = p_session_match_id AND version = p_version_was
    RETURNING * INTO v_row;

    IF v_row.id IS NULL THEN
        IF EXISTS (SELECT 1 FROM session_matches WHERE id = p_session_match_id AND version <> p_version_was) THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_NOT_FOUND';
    END IF;

    INSERT INTO session_match_scores (
        session_match_id, submitted_by, score, outcome_team, status, validated_by, validated_at
    )
    VALUES (
        p_session_match_id, v_caller, COALESCE(p_score, ''), p_winner_team, 'validated', v_caller, now()
    );

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'session_match', v_row.id,
        CASE WHEN v_is_org THEN 'override_score' ELSE 'player_record_score' END,
        v_caller,
        jsonb_build_object(
            'winner_team', p_winner_team,
            'status', p_status,
            'score', p_score,
            'post_completion', (v_session.status = 'completed')
        )
    );

    -- Session completes once no playable matches remain. The `status <>
    -- 'completed'` guard is what keeps completed_at stable across corrections.
    IF NOT EXISTS (
        SELECT 1 FROM session_matches
         WHERE session_id = v_session.id AND status IN ('pending', 'in_progress')
    ) AND EXISTS (
        SELECT 1 FROM session_matches
         WHERE session_id = v_session.id AND status <> 'cancelled'
    ) THEN
        UPDATE sessions
           SET status = 'completed', completed_at = now(), version = version + 1, updated_at = now()
         WHERE id = v_session.id AND status <> 'completed';
    END IF;

    PERFORM public.recalc_season_ranking(v_session.season_id);

    RETURN v_row;
END;
$function$;

-- Removing a doubles team keeps both players out, unless the organizer brings one back.
CREATE FUNCTION private.was_removed(p_tournament_id uuid, p_player_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.tournament_registrations
                  WHERE tournament_id = p_tournament_id AND p_player_id IN (user_id, partner_user_id)
                    AND status = 'disqualified' AND forfeited_at IS NULL) $$;
REVOKE ALL ON FUNCTION private.was_removed(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.was_removed(uuid, uuid) TO service_role;

CREATE FUNCTION public.guard_removed_entrants() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_back boolean := TG_OP = 'INSERT' OR OLD.status IN ('withdrawn', 'disqualified');
BEGIN
  IF NEW.status IN ('withdrawn', 'disqualified') OR auth.uid() IS NULL
     OR public.is_tournament_organizer(NEW.tournament_id) OR public.is_admin() THEN
    RETURN NEW;
  END IF;
  IF v_back AND private.was_removed(NEW.tournament_id, NEW.user_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REGISTRATION_REMOVED';
  END IF;
  IF NEW.partner_user_id IS NOT NULL AND (v_back OR NEW.partner_user_id IS DISTINCT FROM OLD.partner_user_id)
     AND private.was_removed(NEW.tournament_id, NEW.partner_user_id) THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'PARTNER_INVALID';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.guard_removed_entrants() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_removed_entrants BEFORE INSERT OR UPDATE OF status, partner_user_id ON public.tournament_registrations
  FOR EACH ROW EXECUTE FUNCTION public.guard_removed_entrants();

-- Reads -------------------------------------------------------------------------------------
ALTER POLICY tournaments_select ON public.tournaments USING (
  (SELECT public.is_admin()) OR (visibility = 'public' AND status <> 'draft')
  OR organizer_id = (SELECT auth.uid()) OR public.is_tournament_organizer(id) OR public.is_tournament_registrant(id)
  OR (visibility = 'community' AND status <> 'draft' AND network_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.network_member nm
         WHERE nm.network_id = tournaments.network_id AND nm.player_id = (SELECT auth.uid()) AND nm.status = 'active')));

-- Requests stay readable while entries are open: the app counts them as places taken.
ALTER POLICY treg_select ON public.tournament_registrations USING (
  (SELECT public.is_admin()) OR user_id = (SELECT auth.uid()) OR partner_user_id = (SELECT auth.uid())
  OR ((status = 'registered' OR forfeited_at IS NOT NULL OR (status = 'pending' AND private.takes_entries(tournament_id)))
      AND (public.tournament_is_public(tournament_id) OR public.is_tournament_registrant(tournament_id)))
  OR public.is_tournament_organizer(tournament_id));

ALTER POLICY trd_select ON public.tournament_round_deadlines USING (
  (SELECT public.is_admin()) OR public.tournament_is_public(tournament_id)
  OR public.is_tournament_organizer(tournament_id) OR public.is_tournament_registrant(tournament_id));

ALTER POLICY tpa_select ON public.tournament_phase_availability USING (
  (SELECT public.is_admin()) OR player_id = (SELECT auth.uid())
  OR private.plays_with(tournament_id, bracket_side, round_number, player_id)
  OR public.is_tournament_organizer(tournament_id));

ALTER POLICY lt_pairing_booking_select ON public.lt_pairing_booking USING (
  (SELECT public.is_admin()) OR private.in_pairing(tournament_match_id)
  OR EXISTS (SELECT 1 FROM public.tournament_matches tm
              WHERE tm.id = lt_pairing_booking.tournament_match_id AND public.is_tournament_organizer(tm.tournament_id)));

ALTER POLICY trp_select ON public.tournament_ranking_points USING ((SELECT public.is_admin()) OR user_id = (SELECT auth.uid()));

ALTER POLICY leagues_select ON public.leagues USING (
  (SELECT public.is_admin()) OR visibility = 'public' OR organizer_id = (SELECT auth.uid())
  OR EXISTS (SELECT 1 FROM public.league_members m
              WHERE m.league_id = leagues.id AND m.user_id = (SELECT auth.uid()) AND m.status <> 'inactive')
  OR (visibility = 'community' AND network_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.network_member nm
         WHERE nm.network_id = leagues.network_id AND nm.player_id = (SELECT auth.uid()) AND nm.status = 'active')));

ALTER POLICY lm_select ON public.league_members USING (
  (SELECT public.is_admin()) OR user_id = (SELECT auth.uid())
  OR (status = 'active' AND (public.league_is_public(league_id) OR public.is_active_league_member(league_id)))
  OR public.is_league_organizer(league_id));

ALTER POLICY season_members_select ON public.season_members USING (
  (SELECT public.is_admin()) OR user_id = (SELECT auth.uid())
  OR EXISTS (SELECT 1 FROM public.seasons s JOIN public.leagues l ON l.id = s.league_id
              WHERE s.id = season_members.season_id
                AND (public.is_league_organizer(l.id)
                     OR (season_members.status = 'enrolled' AND (l.visibility = 'public' OR public.is_active_league_member(l.id))))));
