-- Three more notices a player waits for go out as high-priority pushes.
-- Bodies copied from the latest migrations; only the priority changes.

-- Your next match is set (from 20260826210000).
CREATE OR REPLACE FUNCTION public.lt_notify_tournament_match_ready(p_tm_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_tm     tournament_matches;
    v_t      tournaments;
    v_p1     text;
    v_p2     text;
    v_rows   jsonb;
BEGIN
    SELECT * INTO v_tm FROM tournament_matches WHERE id = p_tm_id;
    -- Only when both sides are real, determinate players.
    IF v_tm.id IS NULL
       OR v_tm.player1_registration_id IS NULL
       OR v_tm.player2_registration_id IS NULL
       OR v_tm.player1_is_bye
       OR v_tm.player2_is_bye THEN
        RETURN;
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;
    v_p1 := public.lt_registration_display_name(v_tm.player1_registration_id);
    v_p2 := public.lt_registration_display_name(v_tm.player2_registration_id);

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', mb.uid,
        'type', 'tournament_match_ready',
        'target_id', v_t.id,
        'title', CASE WHEN public.lt_user_is_fr(mb.uid)
                   THEN 'Ton prochain match est prêt' ELSE 'Your next match is set' END,
        'body', CASE WHEN public.lt_user_is_fr(mb.uid)
                  THEN v_t.name || ' : tour ' || v_tm.round_number || ' contre ' || mb.opp_name || '.'
                  ELSE v_t.name || ': round ' || v_tm.round_number || ' vs ' || mb.opp_name || '.'
                END,
        'payload', jsonb_build_object(
            'tournamentId', v_t.id,
            'tournamentName', v_t.name,
            'round', v_tm.round_number,
            'tournamentMatchId', v_tm.id
        ),
        'priority', 'high'
    ))
    INTO v_rows
    FROM (
        SELECT unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) AS uid, v_p2 AS opp_name
        FROM tournament_registrations r WHERE r.id = v_tm.player1_registration_id
        UNION ALL
        SELECT unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) AS uid, v_p1 AS opp_name
        FROM tournament_registrations r WHERE r.id = v_tm.player2_registration_id
    ) mb;

    -- The push always fires: a player must learn their pairing exists whether
    -- or not the room is open yet. Under the funnel its CTA is the gate.
    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;

    -- Auto-post the organizer card for the fresh pairing. Never let card
    -- posting break bracket advancement.
    -- Under the funnel the card waits for both gate answers; the trigger on
    -- tournament_phase_availability posts it then.
    IF NOT COALESCE(v_t.scheduling_funnel_enabled, false)
       OR public.lt_pairing_gate_ready(p_tm_id) THEN
        BEGIN
            PERFORM public.lt_post_system_match_organizer_card(p_tm_id);
        EXCEPTION WHEN OTHERS THEN
            RAISE WARNING 'organizer card auto-post failed for tournament_match %: %', p_tm_id, SQLERRM;
        END;
    END IF;
END;
$$;

-- Presence reminder, automatic (from 20260628100100).
CREATE OR REPLACE FUNCTION public.lt_send_session_confirm_reminders()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_session  record;
    v_rows     jsonb;
    v_sent     integer := 0;
BEGIN
    FOR v_session IN
        SELECT s.id, s.name, s.season_id, s.scheduled_at, s.confirmation_deadline_at,
               s.venue_name, se.league_id, l.name AS league_name
          FROM sessions s
          JOIN seasons se ON se.id = s.season_id
          JOIN leagues  l ON l.id = se.league_id
         WHERE s.status = 'published'
           AND s.confirm_reminder_sent_at IS NULL
           AND COALESCE(s.confirmation_deadline_at, s.scheduled_at) > now()
           AND COALESCE(s.confirmation_deadline_at, s.scheduled_at) <= now() + interval '24 hours'
    LOOP
        SELECT jsonb_agg(jsonb_build_object(
            'user_id', sp.user_id,
            'type', 'session_confirm_reminder',
            'target_id', v_session.id,
            'title', CASE WHEN public.lt_user_is_fr(sp.user_id)
                       THEN 'Confirme ta présence' ELSE 'Confirm your spot' END,
            'body', CASE WHEN public.lt_user_is_fr(sp.user_id)
                      THEN coalesce(v_session.league_name, 'Ta ligue') || ' : réponds pour '
                           || v_session.name || ' avant que ta place soit donnée.'
                      ELSE coalesce(v_session.league_name, 'Your league') || ': respond for '
                           || v_session.name || ' before your spot is released.'
                    END,
            'payload', jsonb_build_object(
                'entityKind', 'session',
                'leagueId', v_session.league_id,
                'seasonId', v_session.season_id,
                'sessionId', v_session.id,
                'sessionName', v_session.name,
                'scheduledAt', v_session.scheduled_at,
                'confirmationDeadlineAt', v_session.confirmation_deadline_at,
                'venueName', v_session.venue_name
            ),
            'priority', 'high'
        ))
        INTO v_rows
        FROM session_presence sp
        WHERE sp.session_id = v_session.id
          AND sp.status = 'pending';

        -- Mark as reminded regardless (avoids re-scanning a session with no
        -- pending members every tick).
        UPDATE sessions SET confirm_reminder_sent_at = now() WHERE id = v_session.id;

        IF v_rows IS NOT NULL THEN
            PERFORM insert_notifications(v_rows);
            v_sent := v_sent + jsonb_array_length(v_rows);
        END IF;
    END LOOP;

    RETURN v_sent;
END;
$$;

-- Presence reminder, sent by the organizer (from 20260731130000).
CREATE OR REPLACE FUNCTION public.session_remind_pending(
    p_session_id uuid
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    c_cooldown constant interval := interval '6 hours';
    v_caller   uuid := auth.uid();
    v_session  record;
    v_rows     jsonb;
    v_count    integer;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT s.id, s.name, s.status, s.season_id, s.scheduled_at,
           s.confirmation_deadline_at, s.venue_name,
           se.league_id, l.name AS league_name
      INTO v_session
      FROM sessions s
      JOIN seasons se ON se.id = s.season_id
      JOIN leagues  l ON l.id = se.league_id
     WHERE s.id = p_session_id;

    IF v_session.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_NOT_FOUND';
    END IF;

    IF NOT (public.is_league_organizer(v_session.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    IF v_session.status <> 'published' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_NOT_PUBLISHED';
    END IF;

    -- Nothing to confirm once the session has been played.
    IF v_session.scheduled_at <= now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SESSION_PAST';
    END IF;

    IF EXISTS (
        SELECT 1 FROM leagues_tournaments_audit
         WHERE scope = 'session'
           AND entity_id = p_session_id
           AND action = 'remind_pending'
           AND occurred_at > now() - c_cooldown
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REMINDER_TOO_SOON';
    END IF;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id', sp.user_id,
        'type', 'session_confirm_reminder',
        'target_id', v_session.id,
        'title', CASE WHEN public.lt_user_is_fr(sp.user_id)
                   THEN 'Confirme ta présence' ELSE 'Confirm your spot' END,
        'body', CASE WHEN public.lt_user_is_fr(sp.user_id)
                  THEN coalesce(v_session.league_name, 'Ta ligue') || ' : réponds pour '
                       || v_session.name || ' avant que ta place soit donnée.'
                  ELSE coalesce(v_session.league_name, 'Your league') || ': respond for '
                       || v_session.name || ' before your spot is released.'
                END,
        'payload', jsonb_build_object(
            'entityKind', 'session',
            'leagueId', v_session.league_id,
            'seasonId', v_session.season_id,
            'sessionId', v_session.id,
            'sessionName', v_session.name,
            'scheduledAt', v_session.scheduled_at,
            'confirmationDeadlineAt', v_session.confirmation_deadline_at,
            'venueName', v_session.venue_name
        ),
        'priority', 'high'
    ))
      INTO v_rows
      FROM session_presence sp
     WHERE sp.session_id = p_session_id
       AND sp.status = 'pending'
       AND sp.user_id <> v_caller;

    IF v_rows IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NO_PENDING_MEMBERS';
    END IF;

    v_count := jsonb_array_length(v_rows);
    PERFORM insert_notifications(v_rows);

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('session', p_session_id, 'remind_pending', v_caller,
            jsonb_build_object('recipients', v_count));

    RETURN v_count;
END;
$$;

-- Request to join a community, sent to its moderators (from 20260716150000).
CREATE OR REPLACE FUNCTION request_to_join_community(
  p_community_id UUID,
  p_player_id UUID DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_player_id UUID;
  v_network_type TEXT;
  v_is_private BOOLEAN;
  v_existing_member_id UUID;
  v_existing_status network_member_status;
  v_member_id UUID;
  v_community_name TEXT;
  v_requester_name TEXT;
  v_moderator RECORD;
  -- Rating check variables
  v_min_rating_score_id UUID;
  v_require_certified BOOLEAN;
  v_min_rating_value DOUBLE PRECISION;
  v_min_rating_system_id UUID;
  v_min_rating_label TEXT;
  v_player_rating_value DOUBLE PRECISION;
  v_player_badge_status TEXT;
BEGIN
  -- Use provided player_id or get from auth
  v_player_id := COALESCE(p_player_id, auth.uid());

  IF v_player_id IS NULL THEN
    RAISE EXCEPTION 'Player ID is required';
  END IF;

  -- Verify this is a public community and get its name + rating requirements
  SELECT nt.name, n.is_private, n.name, n.min_rating_score_id, n.require_certified_rating
  INTO v_network_type, v_is_private, v_community_name, v_min_rating_score_id, v_require_certified
  FROM public.network n
  JOIN public.network_type nt ON n.network_type_id = nt.id
  WHERE n.id = p_community_id;

  IF v_network_type IS NULL THEN
    RAISE EXCEPTION 'Community not found';
  END IF;

  IF v_network_type != 'community' THEN
    RAISE EXCEPTION 'This is not a community';
  END IF;

  IF v_is_private = true THEN
    RAISE EXCEPTION 'Cannot request to join a private community';
  END IF;

  -- Rating requirement check
  IF v_min_rating_score_id IS NOT NULL THEN
    -- Get the minimum rating value and its rating system
    SELECT rs.value, rs.rating_system_id, rs.label
    INTO v_min_rating_value, v_min_rating_system_id, v_min_rating_label
    FROM public.rating_score rs
    WHERE rs.id = v_min_rating_score_id;

    -- Look up the player's rating in the same rating system
    SELECT rs.value, prs.badge_status::TEXT
    INTO v_player_rating_value, v_player_badge_status
    FROM public.player_rating_score prs
    JOIN public.rating_score rs ON rs.id = prs.rating_score_id
    WHERE prs.player_id = v_player_id
      AND rs.rating_system_id = v_min_rating_system_id;

    -- Check: player has no rating in this system
    IF v_player_rating_value IS NULL THEN
      RAISE EXCEPTION 'RATING_REQUIRED: You need a rating to join this community (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: player rating is below minimum
    IF v_player_rating_value < v_min_rating_value THEN
      RAISE EXCEPTION 'RATING_TOO_LOW: Your rating does not meet the minimum requirement (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: certified required but player is not certified
    IF v_require_certified AND v_player_badge_status != 'certified' THEN
      RAISE EXCEPTION 'CERTIFIED_REQUIRED: This community requires a certified rating';
    END IF;
  END IF;

  -- Check existing membership status
  SELECT id, status INTO v_existing_member_id, v_existing_status
  FROM public.network_member
  WHERE network_id = p_community_id AND player_id = v_player_id;

  -- Handle based on existing status
  IF v_existing_member_id IS NOT NULL THEN
    IF v_existing_status = 'active' THEN
      RAISE EXCEPTION 'Already a member of this community';
    ELSIF v_existing_status = 'pending' THEN
      RAISE EXCEPTION 'Already have a pending request for this community';
    ELSIF v_existing_status = 'blocked' THEN
      RAISE EXCEPTION 'You are blocked from this community';
    ELSIF v_existing_status = 'removed' THEN
      -- User was previously removed - allow rejoin by updating existing record
      UPDATE public.network_member
      SET status = 'pending',
          request_type = 'join_request',
          added_by = v_player_id,
          joined_at = NULL,
          updated_at = NOW()
      WHERE id = v_existing_member_id
      RETURNING id INTO v_member_id;
    END IF;
  ELSE
    -- No existing record - create new pending membership request
    INSERT INTO public.network_member (
      network_id,
      player_id,
      status,
      role,
      request_type,
      added_by
    )
    VALUES (
      p_community_id,
      v_player_id,
      'pending',
      'member',
      'join_request',
      v_player_id  -- Self-requested
    )
    RETURNING id INTO v_member_id;
  END IF;

  -- Get requester's name
  SELECT COALESCE(first_name || ' ' || COALESCE(last_name, ''), display_name, 'Someone')
  INTO v_requester_name
  FROM public.profile
  WHERE id = v_player_id;

  -- Log activity
  INSERT INTO public.network_activity (
    network_id,
    activity_type,
    actor_id,
    target_id,
    metadata
  ) VALUES (
    p_community_id,
    'member_joined',
    v_player_id,
    v_player_id,
    jsonb_build_object('status', 'pending', 'request_type', 'join_request')
  );

  -- Send notification to all moderators
  FOR v_moderator IN
    SELECT nm.player_id
    FROM public.network_member nm
    WHERE nm.network_id = p_community_id
      AND nm.role = 'moderator'
      AND nm.status = 'active'
  LOOP
    INSERT INTO public.notification (
      user_id,
      type,
      target_id,
      title,
      body,
      payload,
      priority
    ) VALUES (
      v_moderator.player_id,
      'community_join_request'::notification_type_enum,
      p_community_id,
      CASE WHEN public.lt_user_is_fr(v_moderator.player_id)
           THEN 'Nouvelle demande'
           ELSE 'New Join Request' END,
      CASE WHEN public.lt_user_is_fr(v_moderator.player_id)
           THEN v_requester_name || ' veut rejoindre ' || v_community_name
           ELSE v_requester_name || ' wants to join ' || v_community_name END,
      jsonb_build_object(
        'communityId', p_community_id,
        'communityName', v_community_name,
        'requesterId', v_player_id,
        'requesterName', v_requester_name,
        'memberId', v_member_id
      ),
      'high'::notification_priority_enum
    );
  END LOOP;

  RETURN v_member_id;
END;
$$;
