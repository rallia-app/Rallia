-- Only the card Rallia posted in the chat of a tournament game counts for that game.
CREATE OR REPLACE FUNCTION private.pairing_planning_card(p_tournament_match_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT m.id
    FROM public.conversation c
    JOIN public.message m ON m.conversation_id = c.id
   WHERE c.tournament_match_id = p_tournament_match_id
     AND m.message_type = 'match_organizer'
     AND m.metadata ->> 'posted_by' = 'system'
     AND m.deleted_at IS NULL
   ORDER BY m.created_at DESC
   LIMIT 1;
$function$;
REVOKE ALL ON FUNCTION private.pairing_planning_card(uuid) FROM PUBLIC, anon, authenticated;

-- A player posts suggestions in their own name, never the card of a tournament game.
CREATE OR REPLACE FUNCTION public.guard_message_card()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF private.is_client_write()
     AND (NEW.metadata ->> 'posted_by' = 'system'
       OR (NEW.message_type = 'match_organizer' AND NEW.metadata ->> 'tournament_match_id' IS NOT NULL)) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.guard_message_card() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS guard_message_card ON public.message;
CREATE TRIGGER guard_message_card BEFORE INSERT ON public.message
  FOR EACH ROW WHEN (NEW.metadata IS NOT NULL) EXECUTE FUNCTION public.guard_message_card();

CREATE OR REPLACE FUNCTION public.lt_side_signals(p_tournament_match_id uuid, p_registration_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tm          tournament_matches;
    v_t           tournaments;
    v_round       smallint;
    v_phase_start timestamptz;
    v_min_hours   int;
    v_users       uuid[];
    v_opp_users   uuid[];
    v_opp_reg     uuid;
    v_msg         uuid;

    v_answered_at timestamptz;
    v_hours       int;
    v_timeliness  int := 0;
    v_volume      int := 0;
    v_reactivity  int := 0;
    v_s           int;
    v_aware       boolean := false;
    v_capped      boolean := false;

    v_actions     timestamptz[];
    v_pending     timestamptz[];
    v_p           timestamptz;
    v_answered_n  int := 0;
    v_fast_n      int := 0;
BEGIN
    SELECT * INTO v_tm FROM tournament_matches WHERE id = p_tournament_match_id;
    IF v_tm.id IS NULL THEN
        RETURN NULL;
    END IF;
    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;
    v_round := CASE WHEN v_tm.bracket_side = 'pool' THEN 0 ELSE v_tm.round_number END;

    -- The phase opened when its rows were created: publication for a pool,
    -- the round becoming determinate for a bracket round.
    SELECT min(created_at) INTO v_phase_start
      FROM tournament_matches
     WHERE tournament_id = v_tm.tournament_id
       AND bracket_side  = v_tm.bracket_side
       AND CASE WHEN bracket_side = 'pool' THEN 0 ELSE round_number END = v_round;

    v_min_hours := COALESCE(v_t.min_availability_hours, 6);
    v_users     := public.lt_registration_users(p_registration_id);

    v_opp_reg := CASE WHEN p_registration_id = v_tm.player1_registration_id
                      THEN v_tm.player2_registration_id
                      ELSE v_tm.player1_registration_id END;
    v_opp_users := COALESCE(public.lt_registration_users(v_opp_reg), '{}'::uuid[]);

    v_msg := private.pairing_planning_card(p_tournament_match_id);

    -- ---------------------------------------------------------- timeliness
    -- The side answers when its slowest member has answered: a doubles pair
    -- that is half-declared has not told the machine when it can play.
    SELECT max(a.responded_at) INTO v_answered_at
      FROM tournament_phase_availability a
     WHERE a.tournament_id = v_tm.tournament_id
       AND a.bracket_side  = v_tm.bracket_side
       AND a.round_number  = v_round
       AND a.player_id     = ANY (v_users)
    HAVING count(*) = COALESCE(array_length(v_users, 1), 0);

    IF v_answered_at IS NOT NULL THEN
        v_aware := true;
        v_timeliness := CASE
            WHEN v_phase_start IS NOT NULL
             AND v_answered_at <= v_phase_start + interval '48 hours' THEN 2
            ELSE 1 END;

        SELECT min(a.hours_in_window) INTO v_hours
          FROM tournament_phase_availability a
         WHERE a.tournament_id = v_tm.tournament_id
           AND a.bracket_side  = v_tm.bracket_side
           AND a.round_number  = v_round
           AND a.player_id     = ANY (v_users);
        v_volume := CASE WHEN COALESCE(v_hours, 0) >= v_min_hours THEN 2
                         WHEN COALESCE(v_hours, 0) > 0 THEN 1
                         ELSE 0 END;
    END IF;

    -- ----------------------------------------------------------- reactivity
    -- Every scheduling act this side took on this pairing.
    SELECT array_agg(ts ORDER BY ts) INTO v_actions FROM (
        SELECT v.created_at AS ts
          FROM match_time_vote v
         WHERE v.message_id = v_msg AND v.player_id = ANY (v_users)
        UNION ALL
        SELECT a.occurred_at
          FROM leagues_tournaments_audit a
         WHERE a.scope = 'tournament_match' AND a.entity_id = p_tournament_match_id
           AND a.action IN ('funnel_booked', 'funnel_booking_accepted',
                            'funnel_reproposed', 'funnel_pinged', 'declared_forfeit')
           AND a.actor_id = ANY (v_users)
        UNION ALL
        SELECT mp.checked_in_at
          FROM match_participant mp
         WHERE mp.match_id = v_tm.match_id AND mp.player_id = ANY (v_users)
           AND mp.checked_in_at IS NOT NULL AND mp.check_in_verified
    ) acts;

    -- Every opponent act that was waiting on an answer from this side.
    SELECT array_agg(ts ORDER BY ts) INTO v_pending FROM (
        SELECT v.created_at AS ts
          FROM match_time_vote v
         WHERE v.message_id = v_msg AND v.player_id = ANY (v_opp_users)
        UNION ALL
        SELECT a.occurred_at
          FROM leagues_tournaments_audit a
         WHERE a.scope = 'tournament_match' AND a.entity_id = p_tournament_match_id
           AND a.action IN ('funnel_booked', 'funnel_reproposed')
           AND a.actor_id = ANY (v_opp_users)
    ) pend;

    IF v_actions IS NOT NULL AND array_length(v_actions, 1) > 0 THEN
        v_aware := true;
    END IF;

    IF v_pending IS NULL OR array_length(v_pending, 1) IS NULL THEN
        -- Nothing was ever waiting on this side; acting at all is full marks,
        -- and there is nothing to be unresponsive to.
        v_reactivity := CASE WHEN v_actions IS NOT NULL THEN 2 ELSE 0 END;
    ELSE
        FOREACH v_p IN ARRAY v_pending LOOP
            IF EXISTS (SELECT 1 FROM unnest(COALESCE(v_actions, '{}'::timestamptz[])) x
                        WHERE x > v_p) THEN
                v_answered_n := v_answered_n + 1;
                IF EXISTS (SELECT 1 FROM unnest(v_actions) x
                            WHERE x > v_p AND x <= v_p + interval '24 hours') THEN
                    v_fast_n := v_fast_n + 1;
                END IF;
            END IF;
        END LOOP;

        IF v_answered_n = 0 THEN
            v_reactivity := 0;
            v_capped := true;   -- § 4.3: a grid plus silence is not engagement
        ELSIF v_fast_n = array_length(v_pending, 1) THEN
            v_reactivity := 2;
        ELSE
            v_reactivity := 1;
        END IF;
    END IF;

    v_s := v_timeliness + v_volume + v_reactivity;
    IF v_capped THEN
        v_s := LEAST(v_s, 1);
    END IF;

    RETURN jsonb_build_object(
        'timeliness', v_timeliness,
        'volume',     v_volume,
        'reactivity', v_reactivity,
        'capped',     v_capped,
        's',          v_s,
        'aware',      v_aware,
        'state',      CASE WHEN v_s >= 2 THEN 'E'
                           WHEN v_aware  THEN 'P'
                           ELSE 'U' END
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.lt_funnel_book_mutual_option(p_message_id uuid, p_option_index integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    c_window constant interval := interval '24 hours';

    v_caller    uuid := auth.uid();
    v_meta      jsonb;
    v_tm        tournament_matches;
    v_t         tournaments;
    v_option    jsonb;
    v_players   uuid[];
    v_n         int;
    v_match_id  uuid;
    v_slot      timestamptz;
    v_rows      jsonb;
    v_caller_reg uuid;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT m.metadata INTO v_meta
      FROM message m
     WHERE m.id = p_message_id AND m.message_type = 'match_organizer';
    IF v_meta IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_NOT_FOUND';
    END IF;

    SELECT tm.* INTO v_tm
      FROM message m
      JOIN conversation c ON c.id = m.conversation_id
      JOIN tournament_matches tm ON tm.id = c.tournament_match_id
     WHERE m.id = p_message_id
     FOR UPDATE OF tm;
    IF v_tm.id IS NULL OR private.pairing_planning_card(v_tm.id) IS DISTINCT FROM p_message_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PAIRING_CARD';
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;
    -- One tap is a funnel rule: it rests on both sides having declared
    -- themselves free inside the phase. Off the funnel the card keeps thumbs.
    IF NOT COALESCE(v_t.scheduling_funnel_enabled, false) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'FUNNEL_NOT_ENABLED';
    END IF;

    SELECT array_agg(DISTINCT u.uid) INTO v_players
      FROM tournament_registrations r
      CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) AS u(uid)
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id);
    v_n := COALESCE(array_length(v_players, 1), 0);

    IF NOT (v_caller = ANY (v_players)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    SELECT r.id INTO v_caller_reg
      FROM tournament_registrations r
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
       AND (r.user_id = v_caller OR r.partner_user_id = v_caller)
     LIMIT 1;

    IF v_tm.match_id IS NOT NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_BOOKED';
    END IF;

    v_option := v_meta -> 'options' -> p_option_index;
    IF v_option IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTION_NOT_FOUND';
    END IF;

    -- The whole justification for skipping the vote: EVERY side is free here.
    -- A one-sided or custom option has to keep its two thumbs.
    IF COALESCE((v_option ->> 'free_count')::int, 0) < v_n THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTION_NOT_MUTUAL';
    END IF;

    v_slot := (v_option ->> 'slot_start')::timestamptz;

    -- Principle 7: nothing is bookable past the deadline that will judge it.
    IF v_slot >= COALESCE(public.lt_effective_match_deadline(v_tm), 'infinity'::timestamptz) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SLOT_PAST_DEADLINE';
    END IF;

    -- create_casual_match keys idempotency on the card's created_match_id and
    -- stamps it, so a double tap returns the same game rather than a second one.
    PERFORM set_config('rallia.agreed_option', 'on', true);
    v_match_id := public.create_casual_match(
        p_sport_id        => v_t.sport_id,
        p_slot_start      => v_slot,
        p_player_ids      => v_players,
        p_format          => CASE WHEN v_t.entry_format = 'singles'
                                  THEN 'singles' ELSE 'doubles' END::match_format_enum,
        p_facility_id     => NULLIF(v_option ->> 'facility_id', '')::uuid,
        p_duration_minutes=> 60,
        p_source_message_id => p_message_id,
        p_option_index    => p_option_index,
        p_location_name   => v_option ->> 'facility_name'
    );
    PERFORM set_config('rallia.agreed_option', '', true);

    -- create_casual_match already attaches when the card lives in a round chat
    -- (it reads the conversation's tournament_match_id), so attaching again
    -- would raise ALREADY_LINKED on exactly the real path. Re-read and only
    -- attach when nothing did it for us.
    SELECT * INTO v_tm FROM tournament_matches WHERE id = v_tm.id;
    IF v_tm.match_id IS NULL THEN
        PERFORM public.tournament_attach_match_pre_play(v_tm.id, v_match_id);
    ELSIF v_tm.match_id <> v_match_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'ALREADY_BOOKED';
    END IF;

    -- The window may never outlive the clock that will judge the pairing: a
    -- booking made three hours before the deadline would otherwise still read
    -- as "not firm" at the moment R3' asks (principle 7 again).
    INSERT INTO lt_pairing_booking
        (tournament_match_id, match_id, booked_by, booked_at, tentative_until)
    VALUES (v_tm.id, v_match_id, v_caller, now(),
            LEAST(now() + c_window,
                  COALESCE(public.lt_effective_match_deadline(v_tm), now() + c_window)))
    ON CONFLICT (tournament_match_id) DO UPDATE
        SET match_id        = EXCLUDED.match_id,
            booked_by       = EXCLUDED.booked_by,
            booked_at       = EXCLUDED.booked_at,
            tentative_until = EXCLUDED.tentative_until,
            accepted_at     = NULL,
            accepted_by     = NULL;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('tournament_match', v_tm.id, 'funnel_booked', v_caller,
            jsonb_build_object('tournament_id', v_tm.tournament_id,
                               'match_id', v_match_id,
                               'slot_start', v_slot,
                               'option_index', p_option_index));

    -- The other side has to be told: the 24 h window is their say, and it is
    -- already running.
    SELECT jsonb_agg(jsonb_build_object(
        'user_id',   u.uid,
        'type',      'tournament_match_ready',
        'target_id', v_tm.tournament_id,
        'title',     CASE WHEN public.lt_user_is_fr(u.uid)
                       THEN 'Partie proposee' ELSE 'Game proposed' END,
        'body',      CASE WHEN public.lt_user_is_fr(u.uid)
                       THEN v_t.name || ' : ' || COALESCE(public.lt_registration_display_name(v_caller_reg), 'Un joueur')
                            || ' a cree votre partie. Confirme, ou propose un autre moment.'
                       ELSE v_t.name || ': ' || COALESCE(public.lt_registration_display_name(v_caller_reg), 'A player')
                            || ' created your game. Confirm it, or propose another time.'
                     END,
        'payload',   jsonb_build_object('tournamentId', v_tm.tournament_id,
                                        'tournamentMatchId', v_tm.id,
                                        'matchId', v_match_id),
        'priority',  'high'
    )) INTO v_rows
    FROM (SELECT unnest(v_players) AS uid) u
    WHERE u.uid <> v_caller;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;

    RETURN v_match_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.lt_funnel_repropose_slot(p_tournament_match_id uuid, p_slot_start timestamp with time zone, p_facility_id uuid DEFAULT NULL::uuid, p_place_name text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller  uuid := auth.uid();
    v_booking lt_pairing_booking;
    v_tm      tournament_matches;
    v_t       tournaments;
    v_players uuid[];
    v_msg     uuid;
    v_meta    jsonb;
    v_rows    jsonb;
    v_reg     uuid;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_booking FROM lt_pairing_booking
     WHERE tournament_match_id = p_tournament_match_id FOR UPDATE;
    IF v_booking.tournament_match_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'BOOKING_NOT_FOUND';
    END IF;

    SELECT * INTO v_tm FROM tournament_matches WHERE id = p_tournament_match_id FOR UPDATE;
    SELECT * INTO v_t  FROM tournaments WHERE id = v_tm.tournament_id;

    SELECT array_agg(DISTINCT u.uid) INTO v_players
      FROM tournament_registrations r
      CROSS JOIN LATERAL unnest(array_remove(ARRAY[r.user_id, r.partner_user_id], NULL)) AS u(uid)
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id);

    IF NOT (v_caller = ANY (v_players)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    -- The window is the OTHER side's say. The booker already chose; if they
    -- want a different hour they cancel the game like anyone else.
    IF v_caller = v_booking.booked_by THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'BOOKER_CANNOT_REPROPOSE';
    END IF;

    -- Accepted, or the window has run out: the agreement is firm and a counter
    -- would now be a cancellation, with everything that carries.
    IF v_booking.accepted_at IS NOT NULL OR now() >= v_booking.tentative_until THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'WINDOW_CLOSED';
    END IF;

    -- One per side per PAIRING. The audit is the durable record, and it has to
    -- be, because the booking this counter is spent on is about to be deleted.
    IF EXISTS (
        SELECT 1 FROM leagues_tournaments_audit a
         WHERE a.scope = 'tournament_match'
           AND a.entity_id = p_tournament_match_id
           AND a.action = 'funnel_reproposed'
           AND a.actor_id = v_caller
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REPROPOSAL_SPENT';
    END IF;

    IF p_slot_start >= COALESCE(public.lt_effective_match_deadline(v_tm), 'infinity'::timestamptz) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SLOT_PAST_DEADLINE';
    END IF;

    -- The card, which is about to go back to offering options.
    SELECT m.id, m.metadata INTO v_msg, v_meta
      FROM message m
     WHERE m.id = private.pairing_planning_card(p_tournament_match_id);
    IF v_msg IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_NOT_FOUND';
    END IF;

    -- Penalty-free: the agreement was never firm. mutually_cancelled is what
    -- R3' reads as "neither side is at fault"; the detach trigger releases the
    -- pairing on its own.
    UPDATE match
       SET cancelled_at       = now(),
           mutually_cancelled = true,
           updated_at         = now()
     WHERE id = v_booking.match_id AND cancelled_at IS NULL;

    DELETE FROM lt_pairing_booking WHERE tournament_match_id = p_tournament_match_id;

    -- The card is settled only while a game stands; reopening it is what lets
    -- the counter be added and thumbed.
    UPDATE message
       SET metadata = metadata || jsonb_build_object(
                        'created_match_id', NULL,
                        'confirmed_option_index', NULL)
     WHERE id = v_msg;

    PERFORM public.match_organizer_add_custom_option(
        v_msg, p_slot_start, p_facility_id, p_place_name);

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('tournament_match', p_tournament_match_id, 'funnel_reproposed', v_caller,
            jsonb_build_object('tournament_id', v_tm.tournament_id,
                               'cancelled_match_id', v_booking.match_id,
                               'slot_start', p_slot_start));

    SELECT r.id INTO v_reg
      FROM tournament_registrations r
     WHERE r.id IN (v_tm.player1_registration_id, v_tm.player2_registration_id)
       AND (r.user_id = v_caller OR r.partner_user_id = v_caller)
     LIMIT 1;

    SELECT jsonb_agg(jsonb_build_object(
        'user_id',   v_booking.booked_by,
        'type',      'tournament_match_ready',
        'target_id', v_tm.tournament_id,
        'title',     CASE WHEN public.lt_user_is_fr(v_booking.booked_by)
                       THEN 'Autre moment propose' ELSE 'Another time proposed' END,
        'body',      CASE WHEN public.lt_user_is_fr(v_booking.booked_by)
                       THEN v_t.name || ' : ' || COALESCE(public.lt_registration_display_name(v_reg), 'Ton adversaire')
                            || ' propose un autre moment. Regarde la proposition.'
                       ELSE v_t.name || ': ' || COALESCE(public.lt_registration_display_name(v_reg), 'Your opponent')
                            || ' proposed another time. Take a look.'
                     END,
        'payload',   jsonb_build_object('tournamentId', v_tm.tournament_id,
                                        'tournamentMatchId', v_tm.id),
        'priority',  'high'
    )) INTO v_rows;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;

    RETURN v_msg;
END;
$function$;
