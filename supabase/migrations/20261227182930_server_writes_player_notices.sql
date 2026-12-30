-- A notice one person sends to another is written here, from the game, the rating
-- request or the booking it is about, and only when that thing really happened.
-- Same words as notifications.messages in packages/shared-translations.
CREATE OR REPLACE FUNCTION private.notice_day(p_date date, p_fr boolean)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN p_date IS NULL THEN ''
    WHEN p_fr THEN extract(day FROM p_date)::int || ' ' ||
      (ARRAY['janvier','février','mars','avril','mai','juin','juillet','août','septembre','octobre','novembre','décembre'])[extract(month FROM p_date)::int]
    ELSE (ARRAY['January','February','March','April','May','June','July','August','September','October','November','December'])[extract(month FROM p_date)::int]
      || ' ' || pg_catalog.to_char(p_date, 'FMDDth') END;
$function$;
REVOKE ALL ON FUNCTION private.notice_day(date, boolean) FROM PUBLIC;

CREATE OR REPLACE FUNCTION private.client_notice(p_recipient uuid, p_type text, p_target uuid, p_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_fr boolean := public.lt_user_is_fr(p_recipient);
  v_in jsonb := CASE WHEN jsonb_typeof(p_payload) = 'object' THEN p_payload ELSE '{}'::jsonb END;
  v_match public.match%ROWTYPE;
  v_booking public.booking%ROWTYPE;
  v_request public.rating_reference_request%ROWTYPE;
  v_mine text;
  v_theirs text;
  v_host boolean;
  v_first text;
  v_last text;
  v_display text;
  v_avatar text;
  v_name text;
  v_sport text;
  v_place text;
  v_at text;
  v_time text;
  v_date date;
  v_spots int;
  v_label text;
  v_new_time text;
  v_note text;
  v_org text;
  v_title text;
  v_body text;
  v_data jsonb;
  v_priority text := 'high';
BEGIN
  IF v_uid IS NULL OR p_recipient IS NULL OR p_target IS NULL THEN
    RETURN NULL;
  END IF;

  SELECT nullif(btrim(first_name), ''), nullif(btrim(last_name), ''), nullif(btrim(display_name), ''),
         CASE WHEN profile_picture_url ~ '^https://[^[:space:]"''<>]+$' THEN profile_picture_url END
    INTO v_first, v_last, v_display, v_avatar
    FROM public.profile WHERE id = v_uid;
  v_name := coalesce(v_first || coalesce(' ' || v_last, ''), v_display,
                     CASE WHEN v_fr THEN 'Quelqu''un' ELSE 'A player' END);

  -- Ratings ---------------------------------------------------------------------
  IF p_type LIKE 'reference\_request\_%' THEN
    SELECT * INTO v_request FROM public.rating_reference_request WHERE id = p_target;
    IF NOT FOUND OR NOT (CASE
         WHEN p_type = 'reference_request_received'
           THEN v_request.requester_id = v_uid AND v_request.referee_id = p_recipient
         ELSE v_request.referee_id = v_uid AND v_request.requester_id = p_recipient
              AND v_request.status::text = CASE p_type WHEN 'reference_request_accepted' THEN 'completed'
                                                       WHEN 'reference_request_declined' THEN 'declined'
                                                       WHEN 'reference_request_dismissed' THEN 'dismissed' END
       END) THEN
      RETURN NULL;
    END IF;
    SELECT rs.label, lower(s.name) INTO v_label, v_sport
      FROM public.player_rating_score prs
      JOIN public.rating_score rs ON rs.id = prs.rating_score_id
      JOIN public.rating_system rsy ON rsy.id = rs.rating_system_id
      JOIN public.sport s ON s.id = rsy.sport_id
     WHERE prs.id = v_request.player_rating_score_id;

    CASE p_type
      WHEN 'reference_request_received' THEN
        v_title := CASE WHEN v_fr THEN format('%s te demande de vérifier son niveau', v_name)
                        ELSE format('%s asked you to verify their rating', v_name) END;
        v_body := CASE WHEN v_fr THEN format('%s t''a indiqué comme référence pour son niveau en %s. Confirme ou refuse sa demande.', v_name, v_sport)
                       ELSE format('%s listed you as a reference for their %s level. Tap to confirm or decline.', v_name, v_sport) END;
      WHEN 'reference_request_accepted' THEN
        v_priority := 'normal';
        v_title := CASE WHEN v_fr THEN format('%s a vérifié ton niveau', v_name)
                        ELSE format('%s verified your rating', v_name) END;
        v_body := CASE WHEN v_fr THEN format('%s a confirmé ton niveau en %s (%s). Continue à recueillir des références pour certifier ton niveau.', v_name, v_sport, v_label)
                       ELSE format('%s confirmed your %s rating (%s). Keep collecting references to certify your level.', v_name, v_sport, v_label) END;
      WHEN 'reference_request_declined' THEN
        v_priority := 'normal';
        v_title := CASE WHEN v_fr THEN format('%s a refusé ta référence', v_name)
                        ELSE format('%s declined your reference', v_name) END;
        v_body := CASE WHEN v_fr THEN format('%s n''a pas pu confirmer ton niveau en %s. Demande à un autre joueur.', v_name, v_sport)
                       ELSE format('%s couldn''t confirm your %s rating. Tap to ask another player.', v_name, v_sport) END;
      ELSE
        v_priority := 'low';
        v_title := CASE WHEN v_fr THEN format('%s a passé son tour', v_name)
                        ELSE format('%s passed on your request', v_name) END;
        v_body := CASE WHEN v_fr THEN format('%s ne s''est pas prononcé sur ton niveau en %s. Demande à un joueur avec qui tu as déjà joué.', v_name, v_sport)
                       ELSE format('%s didn''t weigh in on your %s level. Ask a player you''ve already played with.', v_name, v_sport) END;
    END CASE;
    v_data := jsonb_build_object(
      'requestId', p_target, 'playerName', v_name, 'sportName', v_sport, 'ratingLabel', v_label,
      'playerRatingScoreId', CASE WHEN p_type = 'reference_request_received' THEN v_request.player_rating_score_id END,
      'ratingSupported', CASE WHEN p_type <> 'reference_request_received' THEN v_request.rating_supported END,
      'responseMessage', CASE WHEN p_type <> 'reference_request_received' THEN v_request.response_message END);

  -- Court bookings ----------------------------------------------------------------
  ELSIF p_type LIKE 'booking\_%' THEN
    SELECT * INTO v_booking FROM public.booking WHERE id = p_target;
    IF NOT FOUND OR v_booking.status IS DISTINCT FROM 'cancelled' OR NOT (CASE p_type
         WHEN 'booking_cancelled_by_player' THEN v_booking.player_id = v_uid
         WHEN 'booking_cancelled_by_org' THEN v_booking.player_id = p_recipient AND v_booking.player_id <> v_uid
         ELSE false END) THEN
      RETURN NULL;
    END IF;
    SELECT coalesce(c.name, 'Court'), f.name INTO v_label, v_place
      FROM public.court c JOIN public.facility f ON f.id = c.facility_id WHERE c.id = v_booking.court_id;
    v_label := coalesce(v_label, CASE WHEN v_fr THEN 'un terrain' ELSE 'a court' END);
    SELECT name INTO v_org FROM public.organization WHERE id = v_booking.organization_id;
    IF p_type = 'booking_cancelled_by_player' THEN
      v_title := CASE WHEN v_fr THEN format('Réservation annulée par %s', v_name)
                      ELSE format('Booking cancelled by %s', v_name) END;
      v_body := CASE WHEN v_fr THEN format('%s a annulé sa réservation de %s le %s.', v_name, v_label, private.notice_day(v_booking.booking_date, true))
                     ELSE format('%s cancelled their booking for %s on %s.', v_name, v_label, private.notice_day(v_booking.booking_date, false)) END;
    ELSE
      v_title := CASE WHEN v_fr THEN 'Ta réservation a été annulée' ELSE 'Your booking was cancelled' END;
      v_body := CASE WHEN v_fr THEN format('%s a annulé ta réservation de %s le %s. Réserve un autre créneau.', v_org, v_label, private.notice_day(v_booking.booking_date, true))
                     ELSE format('%s cancelled your booking for %s on %s. Tap to rebook.', v_org, v_label, private.notice_day(v_booking.booking_date, false)) END;
    END IF;
    v_data := jsonb_build_object(
      'bookingId', p_target, 'organizationId', v_booking.organization_id, 'courtName', v_label, 'facilityName', v_place,
      'bookingDate', v_booking.booking_date, 'startTime', v_booking.start_time, 'endTime', v_booking.end_time,
      'playerName', CASE WHEN p_type = 'booking_cancelled_by_player' THEN v_name END);

  -- Games ---------------------------------------------------------------------------
  ELSE
    SELECT * INTO v_match FROM public.match WHERE id = p_target;
    IF NOT FOUND THEN
      RETURN NULL;
    END IF;
    v_host := v_match.created_by = v_uid;
    SELECT status::text INTO v_mine FROM public.match_participant WHERE match_id = p_target AND player_id = v_uid;
    SELECT status::text INTO v_theirs FROM public.match_participant WHERE match_id = p_target AND player_id = p_recipient;
    IF NOT coalesce(CASE p_type
         WHEN 'match_invitation' THEN v_host AND v_theirs = 'pending'
         WHEN 'match_join_request' THEN v_match.created_by = p_recipient AND v_mine IN ('requested', 'joined')
         WHEN 'match_join_accepted' THEN v_host AND v_theirs = 'joined'
         WHEN 'match_join_rejected' THEN v_host AND v_theirs = 'refused'
         WHEN 'match_player_joined' THEN v_mine = 'joined' AND (v_theirs = 'joined' OR v_match.created_by = p_recipient)
         WHEN 'player_left' THEN v_mine = 'left' AND (v_theirs = 'joined' OR v_match.created_by = p_recipient)
         WHEN 'player_kicked' THEN v_host AND v_theirs = 'kicked'
         WHEN 'match_spot_opened' THEN (v_host OR v_mine = 'left') AND v_theirs = 'waitlisted'
         WHEN 'match_updated' THEN v_host AND v_theirs = 'joined'
         WHEN 'match_cancelled' THEN v_host AND v_match.cancelled_at IS NOT NULL
         WHEN 'score_confirmation' THEN v_mine = 'joined' AND v_theirs = 'joined'
              AND EXISTS (SELECT 1 FROM public.match_result WHERE match_id = p_target)
         WHEN 'match_time_suggested' THEN v_match.created_by = p_recipient
         WHEN 'match_time_suggestion_accepted' THEN v_host
         WHEN 'match_time_suggestion_declined' THEN v_host
         ELSE false END, false) THEN
      RETURN NULL;
    END IF;

    IF p_type LIKE 'match\_time\_%' THEN
      SELECT to_char(suggested_start_time, 'HH24:MI'), note INTO v_new_time, v_note
        FROM public.match_time_suggestion
       WHERE match_id = p_target
         AND suggester_id = CASE WHEN p_type = 'match_time_suggested' THEN v_uid ELSE p_recipient END
         AND status = CASE p_type WHEN 'match_time_suggested' THEN 'pending'
                                  WHEN 'match_time_suggestion_accepted' THEN 'accepted' ELSE 'declined' END
       ORDER BY coalesce(resolved_at, created_at) DESC LIMIT 1;
      IF NOT FOUND THEN
        RETURN NULL;
      END IF;
    END IF;

    SELECT lower(name) INTO v_sport FROM public.sport WHERE id = v_match.sport_id;
    IF v_match.location_type IS DISTINCT FROM 'tbd' THEN
      SELECT coalesce((SELECT f.name FROM public.facility f WHERE f.id = v_match.facility_id), nullif(btrim(v_match.location_name), '')) INTO v_place;
    END IF;
    v_date := v_match.match_date;
    v_time := to_char(v_match.start_time, 'HH24:MI');
    -- A changed game is named by the day people knew.
    IF p_type = 'match_updated' THEN
      IF pg_catalog.pg_input_is_valid(v_in ->> 'matchDate', 'date') THEN v_date := (v_in ->> 'matchDate')::date; END IF;
      IF v_in ->> 'startTime' ~ '^([01][0-9]|2[0-3]):[0-5][0-9]' THEN v_time := left(v_in ->> 'startTime', 5); END IF;
    END IF;
    v_at := CASE WHEN v_place IS NULL THEN '' WHEN v_fr THEN ' à ' || v_place ELSE ' at ' || v_place END;
    SELECT greatest(0, CASE v_match.format WHEN 'doubles' THEN 4 ELSE 2 END - count(*)::int) INTO v_spots
      FROM public.match_participant WHERE match_id = p_target AND status = 'joined';
    v_data := jsonb_build_object('matchId', p_target, 'sportName', v_sport, 'matchDate', v_date);

    CASE p_type
      WHEN 'match_invitation' THEN
        v_title := CASE WHEN v_fr THEN format('%s t''invite à une partie de %s', v_name, v_sport)
                        ELSE format('%s invited you to a %s game', v_name, v_sport) END;
        v_body := CASE WHEN v_fr THEN format('%s veut jouer le %s à %s%s. Ça te dit?', v_name, private.notice_day(v_date, true), v_time, v_at)
                       ELSE format('%s wants to play on %s at %s%s. Tap to accept.', v_name, private.notice_day(v_date, false), v_time, v_at) END;
        v_data := v_data || jsonb_build_object('playerName', v_name, 'startTime', v_time, 'locationName', v_place);
      WHEN 'match_join_request' THEN
        v_title := CASE WHEN v_fr THEN format('%s veut rejoindre ta partie de %s', v_name, v_sport)
                        ELSE format('%s wants to join your %s game', v_name, v_sport) END;
        v_body := CASE WHEN v_fr THEN format('%s a demandé à rejoindre ta partie le %s. Examine et approuve.', v_name, private.notice_day(v_date, true))
                       ELSE format('%s asked to join your game on %s. Review and approve.', v_name, private.notice_day(v_date, false)) END;
        v_data := v_data || jsonb_build_object('playerName', v_name, 'playerAvatarUrl', v_avatar);
      WHEN 'match_join_accepted' THEN
        v_title := CASE WHEN v_fr THEN format('C''est confirmé, ta partie de %s arrive', v_sport)
                        ELSE format('You''re in! Your %s game is confirmed', v_sport) END;
        v_body := CASE WHEN v_fr THEN format('Ta partie le %s%s est confirmée. Ajoute-la à ton agenda pour ne pas l''oublier.', private.notice_day(v_date, true), v_at)
                       ELSE format('Your game on %s%s is confirmed. Add it to your calendar so you don''t forget.', private.notice_day(v_date, false), v_at) END;
        v_data := v_data || jsonb_build_object('startTime', v_time, 'locationName', v_place);
      WHEN 'match_join_rejected' THEN
        v_title := CASE WHEN v_fr THEN 'Ta demande n''a pas été approuvée' ELSE 'Request not approved this time' END;
        v_body := CASE WHEN v_fr THEN format('Ta demande pour la partie de %s le %s n''a pas été retenue cette fois. D''autres parties sont ouvertes près de chez toi.', v_sport, private.notice_day(v_date, true))
                       ELSE format('Your request for the %s game on %s wasn''t approved. Plenty of other games are open near you. Tap to browse.', v_sport, private.notice_day(v_date, false)) END;
      WHEN 'match_player_joined' THEN
        v_title := CASE WHEN v_fr THEN format('%s a rejoint ta partie', v_name) ELSE format('%s joined your game', v_name) END;
        v_body := CASE
          WHEN v_spots = 0 AND v_fr THEN format('%s a pris la dernière place. Ta partie de %s le %s est complète.', v_name, v_sport, private.notice_day(v_date, true))
          WHEN v_spots = 0 THEN format('%s took the last spot. Your %s game on %s is full.', v_name, v_sport, private.notice_day(v_date, false))
          WHEN v_fr THEN format('%s embarque pour ta partie de %s le %s. Encore %s à combler.', v_name, v_sport, private.notice_day(v_date, true), v_spots)
          ELSE format('%s is in for %s on %s. %s to go.', v_name, v_sport, private.notice_day(v_date, false), v_spots) END;
        v_data := v_data || jsonb_build_object('playerName', v_name, 'playerAvatarUrl', v_avatar, 'locationName', v_place, 'spotsLeft', v_spots::text,
          'locationAddress', v_match.location_address, 'latitude', v_match.custom_latitude, 'longitude', v_match.custom_longitude);
      WHEN 'player_left' THEN
        v_title := CASE WHEN v_fr THEN format('%s a quitté ta partie', v_name) ELSE format('%s left your game', v_name) END;
        v_body := CASE WHEN v_fr THEN format('%s s''est désisté de ta partie de %s. Encore %s à combler. Invite un ami?', v_name, v_sport, v_spots)
                       ELSE format('%s dropped out of your %s game, so %s now open. Invite a friend?', v_name, v_sport, v_spots) END;
        v_data := (v_data - 'matchDate') || jsonb_build_object('playerName', v_name, 'spotsLeft', v_spots::text);
      WHEN 'player_kicked' THEN
        v_title := CASE WHEN v_fr THEN 'Retiré d''une partie' ELSE 'Removed from a game' END;
        v_body := CASE WHEN v_fr THEN format('Tu as été retiré de la partie de %s le %s. Trouve-toi une autre partie près de chez toi.', v_sport, private.notice_day(v_date, true))
                       ELSE format('You were removed from the %s game on %s. Tap to find another game near you.', v_sport, private.notice_day(v_date, false)) END;
        v_data := v_data || jsonb_build_object('startTime', v_time);
      WHEN 'match_spot_opened' THEN
        v_title := CASE WHEN v_fr THEN format('Une place s''est libérée en %s', v_sport) ELSE format('A spot opened in a %s game', v_sport) END;
        v_body := CASE WHEN v_fr THEN format('Une place vient de se libérer le %s à %s%s. Prends-la vite!', private.notice_day(v_date, true), v_time, v_at)
                       ELSE format('A spot just opened on %s at %s%s. Tap to claim it before it''s gone.', private.notice_day(v_date, false), v_time, v_at) END;
        v_data := v_data || jsonb_build_object('startTime', v_time, 'locationName', v_place);
      WHEN 'match_updated' THEN
        v_priority := 'normal';
        v_title := CASE WHEN v_fr THEN 'Attention, ta partie a changé' ELSE 'Heads up: your game changed' END;
        v_body := CASE WHEN v_fr THEN format('Ta partie de %s le %s a été mise à jour. Va voir les nouveaux détails.', v_sport, private.notice_day(v_date, true))
                       ELSE format('Your %s game on %s was updated. Tap to see the new details.', v_sport, private.notice_day(v_date, false)) END;
        v_data := v_data || jsonb_build_object('startTime', v_time);
      WHEN 'match_cancelled' THEN
        v_priority := 'urgent';
        v_title := CASE WHEN v_fr THEN format('Ta partie de %s a été annulée', v_sport) ELSE format('Your %s game was cancelled', v_sport) END;
        v_body := CASE WHEN v_fr THEN format('La partie de %s le %s%s a été annulée. Trouve-toi une autre partie près de chez toi.', v_sport, private.notice_day(v_date, true), v_at)
                       ELSE format('The %s game on %s%s was cancelled. Tap to find another game near you.', v_sport, private.notice_day(v_date, false), v_at) END;
        v_data := v_data || jsonb_build_object('startTime', v_time, 'locationName', v_place);
      WHEN 'score_confirmation' THEN
        v_priority := 'normal';
        v_name := coalesce(v_first, v_name);
        v_title := CASE WHEN v_fr THEN 'Confirme le score de ta partie' ELSE 'Confirm the score from your game' END;
        v_body := CASE WHEN v_fr THEN format('%s a soumis un score pour ta partie de %s. Confirme-le ou conteste-le.', v_name, v_sport)
                       ELSE format('%s submitted a score for your %s game. Tap to confirm or dispute it.', v_name, v_sport) END;
        v_data := v_data || jsonb_build_object('playerName', v_name);
      WHEN 'match_time_suggested' THEN
        v_name := coalesce(v_display, v_first || coalesce(' ' || left(v_last, 1), ''), v_name);
        v_title := CASE WHEN v_fr THEN format('%s propose %s', v_name, v_new_time) ELSE format('%s suggested %s', v_name, v_new_time) END;
        v_body := CASE WHEN v_fr THEN format('%s ne peut pas jouer au %s le %s à l''heure prévue et propose plutôt %s. Accepte ou refuse sa proposition.', v_name, v_sport, private.notice_day(v_date, true), v_new_time)
                       ELSE format('%s can''t make %s on %s at the current time and suggested %s instead. Tap to accept or decline.', v_name, v_sport, private.notice_day(v_date, false), v_new_time) END;
        v_data := v_data || jsonb_build_object('playerName', v_name, 'suggestedStartTime', v_new_time, 'suggestionNote', v_note);
      WHEN 'match_time_suggestion_accepted' THEN
        v_title := CASE WHEN v_fr THEN 'Ta proposition a été acceptée' ELSE 'Your time change was accepted' END;
        v_body := CASE WHEN v_fr THEN format('Ta partie de %s le %s commence désormais à %s.', v_sport, private.notice_day(v_date, true), v_new_time)
                       ELSE format('Your %s game on %s now starts at %s.', v_sport, private.notice_day(v_date, false), v_new_time) END;
        v_data := v_data || jsonb_build_object('suggestedStartTime', v_new_time, 'hostName', v_name);
      ELSE
        v_priority := 'normal';
        v_title := CASE WHEN v_fr THEN 'Proposition refusée' ELSE 'Time change declined' END;
        v_body := CASE WHEN v_fr THEN format('Ta proposition pour la partie de %s le %s n''a pas été retenue. Tu peux quand même te joindre à l''heure originale.', v_sport, private.notice_day(v_date, true))
                       ELSE format('Your suggestion for the %s game on %s wasn''t accepted. You can still join at the original time.', v_sport, private.notice_day(v_date, false)) END;
        v_data := v_data || jsonb_build_object('hostName', v_name);
    END CASE;
  END IF;

  RETURN jsonb_build_object('user_id', p_recipient, 'type', p_type, 'target_id', p_target, 'title', v_title, 'body', v_body,
                            'payload', jsonb_strip_nulls(v_data), 'priority', v_priority, 'organization_id', v_booking.organization_id);
END;
$function$;
REVOKE ALL ON FUNCTION private.client_notice(uuid, text, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.client_notice(uuid, text, uuid, jsonb) TO authenticated, service_role;

-- To anyone but oneself, only the notice written by the server goes out.
CREATE OR REPLACE FUNCTION public.insert_notification(p_user_id uuid, p_type notification_type_enum, p_target_id uuid DEFAULT NULL::uuid, p_title text DEFAULT 'Notification'::text, p_body text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb, p_priority notification_priority_enum DEFAULT 'normal'::notification_priority_enum, p_scheduled_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_organization_id uuid DEFAULT NULL::uuid)
 RETURNS notification
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
  v_notice jsonb;
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin') THEN
    IF private.client_may_notify(p_user_id, p_type::text, p_target_id) AND p_user_id IS DISTINCT FROM auth.uid() THEN
      v_notice := private.client_notice(p_user_id, p_type::text, p_target_id, p_payload);
    END IF;
    IF v_notice IS NOT NULL THEN
      RETURN private.insert_notification_unchecked(
        p_user_id, p_type, p_target_id, v_notice->>'title', v_notice->>'body', v_notice->'payload',
        (v_notice->>'priority')::notification_priority_enum, NULL, NULL, (v_notice->>'organization_id')::uuid);
    ELSIF p_user_id IS DISTINCT FROM auth.uid() OR p_user_id IS NULL THEN
      RAISE WARNING 'insert_notification refused: type %, sender %', p_type, auth.uid();
      RETURN NULL;
    END IF;
  END IF;

  RETURN private.insert_notification_unchecked(
    p_user_id, p_type, p_target_id, p_title, p_body, p_payload, p_priority,
    p_scheduled_at, p_expires_at, p_organization_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.insert_notification(p_user_id uuid, p_type text, p_target_id uuid DEFAULT NULL::uuid, p_title text DEFAULT 'Notification'::text, p_body text DEFAULT NULL::text, p_payload jsonb DEFAULT '{}'::jsonb, p_priority text DEFAULT 'normal'::text, p_scheduled_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_expires_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS notification
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
  v_notice jsonb;
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin') THEN
    IF private.client_may_notify(p_user_id, p_type, p_target_id) AND p_user_id IS DISTINCT FROM auth.uid() THEN
      v_notice := private.client_notice(p_user_id, p_type, p_target_id, p_payload);
    END IF;
    IF v_notice IS NOT NULL THEN
      RETURN private.insert_notification_unchecked(
        p_user_id, p_type::notification_type_enum, p_target_id, v_notice->>'title', v_notice->>'body', v_notice->'payload',
        (v_notice->>'priority')::notification_priority_enum, NULL, NULL, (v_notice->>'organization_id')::uuid);
    ELSIF p_user_id IS DISTINCT FROM auth.uid() OR p_user_id IS NULL THEN
      RAISE WARNING 'insert_notification refused: type %, sender %', p_type, auth.uid();
      RETURN NULL;
    END IF;
  END IF;

  RETURN private.insert_notification_unchecked(
    p_user_id, p_type::notification_type_enum, p_target_id, p_title, p_body, p_payload,
    p_priority::notification_priority_enum, p_scheduled_at, p_expires_at, NULL);
END;
$function$;

CREATE OR REPLACE FUNCTION public.insert_notifications(p_notifications jsonb)
 RETURNS SETOF notification
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total integer;
  v_allowed jsonb;
BEGIN
  IF current_user NOT IN ('postgres', 'service_role', 'supabase_admin') THEN
    v_total := jsonb_array_length(COALESCE(p_notifications, '[]'::jsonb));
    SELECT COALESCE(jsonb_agg(w.notice) FILTER (WHERE w.notice IS NOT NULL), '[]'::jsonb) INTO v_allowed
    FROM jsonb_array_elements(COALESCE(p_notifications, '[]'::jsonb)) AS n
    CROSS JOIN LATERAL (
      SELECT CASE WHEN (n->>'user_id')::uuid = auth.uid() THEN n
                  ELSE private.client_notice((n->>'user_id')::uuid, n->>'type', (n->>'target_id')::uuid, n->'payload') END AS notice
    ) w
    WHERE private.client_may_notify((n->>'user_id')::uuid, n->>'type', (n->>'target_id')::uuid);

    IF jsonb_array_length(v_allowed) < v_total THEN
      RAISE WARNING 'insert_notifications refused % of %, sender %',
        v_total - jsonb_array_length(v_allowed), v_total, auth.uid();
    END IF;
    p_notifications := v_allowed;
  END IF;

  RETURN QUERY SELECT * FROM private.insert_notifications_unchecked(p_notifications);
END;
$function$;
