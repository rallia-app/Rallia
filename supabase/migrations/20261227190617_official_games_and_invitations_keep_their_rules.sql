-- Official games keep their players, votes keep their date, a suspension outlives leaving,
-- invitations have a daily limit and a private fee rate stays private.

CREATE FUNCTION public.stamp_match_time_vote()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write() THEN
    NEW.created_at := now();
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.stamp_match_time_vote() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER stamp_match_time_vote BEFORE INSERT ON public.match_time_vote
  FOR EACH ROW EXECUTE FUNCTION public.stamp_match_time_vote();

CREATE OR REPLACE FUNCTION public.lt_regenerate_system_organizer_card(p_tournament_match_id uuid, p_actor_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tm            tournament_matches;
    v_t             tournaments;
    v_conv          uuid;
    v_msg           uuid;
    v_meta          jsonb;
    v_participants  uuid[];
    v_n             int;
    v_old_keys      text[];
    v_new_options   jsonb;
    v_final         jsonb;
    v_pinned        jsonb;
    v_has_mutual    boolean;
    v_actor_name    text;
    v_changed       boolean;
    v_vote_snapshot jsonb;
BEGIN
    -- A signed-in caller only ever acts as themselves.
    p_actor_id := COALESCE(auth.uid(), p_actor_id);

    SELECT * INTO v_tm FROM tournament_matches WHERE id = p_tournament_match_id;
    IF v_tm.id IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT c.id INTO v_conv FROM conversation c
     WHERE c.tournament_match_id = p_tournament_match_id;
    IF v_conv IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT m.id, m.metadata INTO v_msg, v_meta
      FROM message m
     WHERE m.conversation_id = v_conv
       AND m.message_type = 'match_organizer'
       AND m.metadata->>'posted_by' = 'system'
       AND m.deleted_at IS NULL
     LIMIT 1;
    IF v_msg IS NULL THEN
        RETURN NULL;
    END IF;

    SELECT array_agg(value::uuid) INTO v_participants
      FROM jsonb_array_elements_text(v_meta->'participant_ids');
    v_n := COALESCE(array_length(v_participants, 1), 0);
    IF v_n < 2 THEN
        RETURN v_msg;
    END IF;

    -- Authorization before anything else: a non-participant must be rejected
    -- outright, not silently no-op'd by a later early return.
    IF p_actor_id IS NOT NULL AND NOT (p_actor_id = ANY(v_participants)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    -- Never rewrite a card that already produced a game.
    IF COALESCE(v_meta->>'created_match_id', '') <> ''
       OR COALESCE(v_meta->>'confirmed_option_index', '') <> '' THEN
        RETURN v_msg;
    END IF;

    SELECT * INTO v_t FROM tournaments WHERE id = v_tm.tournament_id;

    -- option_key by old positional index (1-based array, 0-based option_index).
    SELECT array_agg(o->>'option_key' ORDER BY ord)
      INTO v_old_keys
      FROM jsonb_array_elements(v_meta->'options') WITH ORDINALITY AS x(o, ord);

    -- Fresh engine run, same shape and chronological order as the poster.
    SELECT jsonb_agg(jsonb_build_object(
               'slot_start',      o.slot_start,
               'day_label',       o.day_label,
               'hour_of_day',     o.hour_of_day,
               'facility_id',     o.facility_id,
               'facility_name',   o.facility_name,
               'court_name',      o.court_name,
               'court_count',     COALESCE(o.court_count, 0),
               'price_cents',     o.price_cents,
               'court_confirmed', o.court_confirmed,
               'court_state',     o.court_state,
               'fav_count',       o.fav_count,
               'tier',            CASE WHEN o.tier = 'bookable' THEN 'bookable' ELSE 'usually_free' END,
               'distance_km',     o.distance_km,
               'free_count',      o.free_count,
               'option_key',      o.option_key
           ) ORDER BY o.slot_start),
           bool_or(o.free_count >= v_n)
      INTO v_new_options, v_has_mutual
      FROM public.match_organizer_options(v_participants, v_t.sport_id, 14, 10,
                                         public.lt_phase_grid_avail(v_tm.id)) o;

    IF v_new_options IS NULL OR v_has_mutual IS NOT TRUE THEN
        v_new_options := '[]'::jsonb;
    END IF;

    -- Pin the two kinds of option a fresh engine run cannot reproduce:
    --   * a VOTED option the engine no longer returns, flagged stale, so
    --     nobody's agreement silently disappears (someone booked that court);
    --   * every CUSTOM option, which a human proposed and the engine never
    --     emits, voted or not. Without this a refresh deletes the one option a
    --     zero-overlap pair actually agreed on.
    SELECT COALESCE(jsonb_agg(pinned ORDER BY ord), '[]'::jsonb)
      INTO v_pinned
      FROM (
        SELECT DISTINCT ON (o->>'option_key')
               CASE WHEN o->>'tier' = 'custom'
                      THEN o
                    ELSE o || jsonb_build_object('stale', true)
               END AS pinned,
               ord
          FROM jsonb_array_elements(v_meta->'options') WITH ORDINALITY AS x(o, ord)
         WHERE (
                 o->>'tier' = 'custom'
                 OR EXISTS (
                      SELECT 1 FROM match_time_vote v
                       WHERE v.message_id = v_msg
                         AND v.option_index = (ord - 1)
                    )
               )
           AND NOT EXISTS (
                 SELECT 1 FROM jsonb_array_elements(v_new_options) n
                  WHERE n->>'option_key' = o->>'option_key'
               )
         ORDER BY o->>'option_key', ord
      ) s;

    -- Merge pinned options in by DATE rather than appending them, or a custom
    -- proposal for tomorrow sits under engine slots two weeks out. Safe to
    -- reorder here because the vote re-anchoring below maps option_key onto
    -- whatever index each option ends up at.
    SELECT COALESCE(jsonb_agg(e ORDER BY (e->>'slot_start')::timestamptz), '[]'::jsonb)
      INTO v_final
      FROM jsonb_array_elements(v_new_options || v_pinned) e;

    -- Re-anchor votes: capture (player, option_key), wipe, re-insert at the new
    -- index for the same key. Keys absent from v_final cannot occur (voted keys
    -- are pinned above), but the join drops them defensively rather than
    -- re-pointing them at an unrelated slot.
    --
    -- Three separate statements on purpose. Doing the DELETE as a data-modifying
    -- CTE of the INSERT loses every vote: both see the same snapshot, so
    -- re-inserting (message, player, index) collides with the row being deleted
    -- in that same command and ON CONFLICT DO NOTHING silently drops it.
    SELECT COALESCE(
             jsonb_agg(jsonb_build_object('p', v.player_id,
                                          'k', v_old_keys[v.option_index + 1],
                                          'at', v.created_at)),
             '[]'::jsonb)
      INTO v_vote_snapshot
      FROM match_time_vote v
     WHERE v.message_id = v_msg;

    DELETE FROM match_time_vote WHERE message_id = v_msg;

    INSERT INTO match_time_vote (message_id, player_id, option_index, created_at)
    SELECT v_msg, (e->>'p')::uuid, ni.idx, min((e->>'at')::timestamptz)
      FROM jsonb_array_elements(v_vote_snapshot) e
      JOIN (
            SELECT n->>'option_key' AS okey, (ord - 1)::smallint AS idx
              FROM jsonb_array_elements(v_final) WITH ORDINALITY AS y(n, ord)
           ) ni ON ni.okey = e->>'k'
     WHERE e->>'k' IS NOT NULL
     GROUP BY 2, 3
    ON CONFLICT DO NOTHING;

    v_changed := (COALESCE(v_meta->'options', '[]'::jsonb) <> v_final);

    v_meta := v_meta
            - 'no_overlap'
            || jsonb_build_object(
                 'options',              v_final,
                 'options_generated_at', to_jsonb(now()),
                 'funnel',               COALESCE(v_t.scheduling_funnel_enabled, false)
               );
    IF jsonb_array_length(v_final) = 0 THEN
        v_meta := v_meta || jsonb_build_object('no_overlap', true);
    END IF;

    UPDATE message
       SET metadata   = v_meta,
           content    = CASE WHEN jsonb_array_length(v_final) = 0
                          THEN 'Aucune plage commune · No shared times yet'
                          ELSE 'Suggestions d''heures pour jouer · Suggested times to play'
                        END,
           updated_at = now()
     WHERE id = v_msg;

    -- Tell the thread why the card changed. A silent swap reads as a bug to the
    -- player who did not do the editing.
    IF v_changed AND p_actor_id IS NOT NULL THEN
        SELECT COALESCE(first_name, 'Un joueur') INTO v_actor_name
          FROM profile WHERE id = p_actor_id;

        INSERT INTO message (conversation_id, sender_id, content, status, message_type, metadata)
        VALUES (
            v_conv,
            COALESCE(
                (SELECT id FROM player WHERE id = 'a11a0000-0000-4000-8000-000000000001'::uuid),
                p_actor_id
            ),
            -- Plain-text fallback only. The client renders this from
            -- metadata.system_note + actor_name in the viewer's own locale.
            v_actor_name || ' a mis à jour ses disponibilités',
            'sent', 'user',
            jsonb_build_object(
                'silent',      true,
                'system_note', 'availability_updated',
                'actor_name',  v_actor_name
            )
        );
    END IF;

    RETURN v_msg;
END;
$function$;

CREATE FUNCTION private.pairing_players(p_tournament_match_id uuid, p_session_match_id uuid)
RETURNS uuid[]
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT array_agg(DISTINCT u.id) FROM (
    SELECT unnest(ARRAY[r.user_id, r.partner_user_id]) AS id
      FROM public.tournament_matches tm
      JOIN public.tournament_registrations r ON r.id IN (tm.player1_registration_id, tm.player2_registration_id)
     WHERE tm.id = p_tournament_match_id
    UNION ALL
    SELECT unnest(sm.team_a_user_ids || sm.team_b_user_ids)
      FROM public.session_matches sm
     WHERE sm.id = p_session_match_id
  ) u WHERE u.id IS NOT NULL
$$;
REVOKE ALL ON FUNCTION private.pairing_players(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- NULL when the game is not an official one.
CREATE FUNCTION private.official_game_players(p_match_id uuid)
RETURNS uuid[]
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT private.pairing_players(
    (SELECT tm.id FROM public.tournament_matches tm WHERE tm.match_id = p_match_id LIMIT 1),
    (SELECT sm.id FROM public.session_matches sm WHERE sm.match_id = p_match_id LIMIT 1))
$$;
REVOKE ALL ON FUNCTION private.official_game_players(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.official_game_players(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.create_casual_match(p_sport_id uuid, p_slot_start timestamp with time zone, p_player_ids uuid[], p_format match_format_enum DEFAULT 'singles'::match_format_enum, p_facility_id uuid DEFAULT NULL::uuid, p_duration_minutes integer DEFAULT 60, p_source_message_id uuid DEFAULT NULL::uuid, p_option_index integer DEFAULT NULL::integer, p_location_name text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_caller       uuid := auth.uid();
  v_match_id     uuid;
  v_existing     uuid;
  v_pid          uuid;
  v_tz           text;
  v_local_start  timestamp;
  v_conv_id      uuid;
  v_conv_tm_id   uuid;
  v_conv_sm_id   uuid;
  v_conv_match   uuid;
  v_official     uuid[];
  v_place        text := nullif(btrim(coalesce(p_location_name, '')), '');
begin
  if v_caller is null then
    raise exception using errcode = 'P0001', message = 'NOT_AUTHENTICATED';
  end if;

  -- Idempotency: if this organizer card already produced a match, return it.
  if p_source_message_id is not null then
    perform 1 from public.message where id = p_source_message_id for update;
    select (metadata ->> 'created_match_id')::uuid into v_existing
    from public.message where id = p_source_message_id;
    if v_existing is not null then
      return v_existing;
    end if;
  end if;

  -- A card that plans an official game only plans it for its own players.
  if p_source_message_id is not null then
    select private.pairing_players(c.tournament_match_id, c.session_match_id) into v_official
      from public.message m
      join public.conversation c on c.id = m.conversation_id
     where m.id = p_source_message_id and c.match_id is null;
    if v_official is not null and exists (
         select 1 from unnest(v_official) as o(pid)
           full join (select distinct x.pid from unnest(coalesce(p_player_ids, '{}') || v_caller) as x(pid)) g on g.pid = o.pid
          where o.pid is null or g.pid is null) then
      raise exception using errcode = 'P0001', message = 'PARTICIPANTS_MISMATCH';
    end if;
  end if;

  -- Seating someone needs their vote for this exact time, on a card of a chat
  -- everyone is in. lt_funnel_book_mutual_option checks its own agreement.
  if exists (select 1 from unnest(p_player_ids) as u(pid) where u.pid <> v_caller)
     and coalesce(current_setting('rallia.agreed_option', true), '') <> 'on'
     and not exists (
       select 1
         from public.message m
         join public.conversation_participant me on me.conversation_id = m.conversation_id and me.player_id = v_caller
        where m.id = p_source_message_id
          and m.message_type = 'match_organizer'
          and (m.metadata -> 'options' -> p_option_index ->> 'slot_start')::timestamptz = p_slot_start
          and not exists (
            select 1 from unnest(p_player_ids) as u(pid)
             where not exists (select 1 from public.match_time_vote v
                                where v.message_id = m.id and v.player_id = u.pid and v.option_index = p_option_index)
                or not exists (select 1 from public.conversation_participant cp
                                where cp.conversation_id = m.conversation_id and cp.player_id = u.pid))
     ) then
    raise exception using errcode = 'P0001', message = 'OPTION_NOT_AGREED';
  end if;

  -- Resolve the facility's local wall-clock from the absolute instant.
  if p_facility_id is not null then
    select f.timezone into v_tz from public.facility f where f.id = p_facility_id;
  end if;
  v_tz := coalesce(v_tz, public.player_timezone(v_caller));
  v_local_start := p_slot_start at time zone v_tz;

  insert into public.match (
    sport_id, created_by, match_date, start_time, end_time, timezone,
    format, facility_id, location_type, location_name,
    join_mode, visibility, visible_in_groups, visible_in_communities
  ) values (
    p_sport_id, v_caller,
    v_local_start::date, v_local_start::time,
    (v_local_start + make_interval(mins => coalesce(p_duration_minutes, 60)))::time,
    v_tz, p_format, p_facility_id,
    case when p_facility_id is not null then 'facility'::location_type_enum
         when v_place is not null       then 'custom'::location_type_enum
         else 'tbd'::location_type_enum end,
    case when p_facility_id is null then v_place else null end,
    'direct', 'private', false, false
  )
  returning id into v_match_id;

  -- If posted from a tournament ROUND chat or a league session PAIRING chat,
  -- make that chat THE match chat (set match_id BEFORE the opponent join below,
  -- so sync_match_chat_participant reuses it rather than creating a second
  -- conversation) and attach the new match to the bracket round / pairing.
  if p_source_message_id is not null then
    select m.conversation_id, c.tournament_match_id, c.session_match_id, c.match_id
      into v_conv_id, v_conv_tm_id, v_conv_sm_id, v_conv_match
    from public.message m
    join public.conversation c on c.id = m.conversation_id
    where m.id = p_source_message_id;

    if v_conv_match is null and (v_conv_tm_id is not null or v_conv_sm_id is not null) then
      update public.conversation set match_id = v_match_id, updated_at = now()
      where id = v_conv_id;

      if v_conv_tm_id is not null then
        perform public.tournament_attach_match_pre_play(v_conv_tm_id, v_match_id);
      else
        perform public.session_attach_match_pre_play(v_conv_sm_id, v_match_id);
      end if;
    end if;
  end if;

  -- Host (caller) is added by the create_host_participant trigger; add the rest.
  foreach v_pid in array coalesce(p_player_ids, array[]::uuid[]) loop
    if v_pid <> v_caller then
      -- Rebooking a cancelled official game links it only after this insert,
      -- so tell the block guard here. Both players must be in that chat.
      perform set_config('rallia.official_game',
        case when (v_conv_tm_id is not null or v_conv_sm_id is not null)
              and (select count(*) from public.conversation_participant cp
                    where cp.conversation_id = v_conv_id
                      and cp.player_id in (v_caller, v_pid)) = 2
             then 'on' else '' end, true);
      insert into public.match_participant (match_id, player_id, status)
      values (v_match_id, v_pid, 'joined')
      on conflict (match_id, player_id) do nothing;
    end if;
  end loop;
  perform set_config('rallia.official_game', '', true);

  -- Flip the organizer card to its "game created" state.
  if p_source_message_id is not null then
    update public.message
    set metadata = coalesce(metadata, '{}'::jsonb)
      || jsonb_build_object('created_match_id', v_match_id, 'confirmed_option_index', p_option_index)
    where id = p_source_message_id;
  end if;

  return v_match_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.guard_match_participant_write()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_game record;
  v_old public.match_participant_status_enum;
  v_over boolean;
  v_self boolean;
  v_host boolean;
  v_official uuid[];
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;

  v_self := NEW.player_id = v_uid;

  IF TG_OP = 'UPDATE' THEN
    IF NEW.match_id IS DISTINCT FROM OLD.match_id THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
    IF NEW.player_id IS DISTINCT FROM OLD.player_id THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
    v_old := OLD.status;
    NEW.is_host := OLD.is_host;
    NEW.showed_up := OLD.showed_up;
    NEW.was_late := OLD.was_late;
    NEW.star_rating := OLD.star_rating;
    NEW.aggregated_at := OLD.aggregated_at;
    NEW.has_paid := OLD.has_paid;
    NEW.payment_intent_id := OLD.payment_intent_id;
    IF NOT v_self THEN
      NEW.match_outcome := OLD.match_outcome;
      NEW.feedback_completed := OLD.feedback_completed;
      NEW.cancellation_reason := OLD.cancellation_reason;
      NEW.cancellation_notes := OLD.cancellation_notes;
    END IF;
    IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
      IF OLD.status NOT IN ('joined', 'pending', 'requested', 'waitlisted') THEN
        NEW.updated_at := OLD.updated_at;
      END IF;
      RETURN NEW;
    END IF;
    NEW.updated_at := now();
  END IF;

  SELECT m.created_by, m.join_mode, m.cancelled_at, m.closed_at, m.preferred_opponent_gender, m.match_date,
         ((m.match_date + m.end_time + CASE WHEN m.end_time < m.start_time THEN interval '1 day' ELSE interval '0' END)
            AT TIME ZONE COALESCE(m.timezone, 'UTC')) AS ends_at,
         (now() AT TIME ZONE COALESCE(m.timezone, 'UTC'))::date AS today
    INTO v_game
    FROM public.match m
   WHERE m.id = NEW.match_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
  END IF;

  -- The draw decides who plays an official game.
  IF NEW.status IN ('pending', 'requested', 'waitlisted', 'joined') THEN
    v_official := private.official_game_players(NEW.match_id);
    IF v_official IS NOT NULL AND NOT (NEW.player_id = ANY (v_official)) THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
  END IF;

  v_host := v_game.created_by = v_uid;
  v_over := v_game.cancelled_at IS NOT NULL OR v_game.ends_at < now();

  IF TG_OP = 'INSERT' THEN
    NEW.is_host := COALESCE(NEW.is_host, false) AND v_self AND v_host;
    NEW.showed_up := NULL;
    NEW.was_late := NULL;
    NEW.star_rating := NULL;
    NEW.aggregated_at := NULL;
    NEW.checked_in_at := NULL;
    NEW.check_in_verified := false;
    NEW.has_paid := false;
    NEW.payment_intent_id := NULL;

    -- Logging a game already played: created closed, with everyone in it.
    IF v_host AND NEW.status = 'joined' AND v_game.closed_at IS NOT NULL
       AND v_game.cancelled_at IS NULL AND v_game.match_date <= v_game.today THEN
      RETURN NEW;
    END IF;
  END IF;

  IF v_self AND NOT v_host THEN
    IF NEW.status IN ('left', 'declined') THEN
      -- A place in a game that is over stays, with what it counts for.
      IF v_old = 'joined' AND v_game.ends_at < now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
      END IF;
      RETURN NEW;
    END IF;
    IF NEW.status IS NULL OR NEW.status NOT IN ('requested', 'waitlisted', 'joined') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
    IF v_over THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
    IF v_game.preferred_opponent_gender IS NOT NULL
       AND private.my_gender() IS DISTINCT FROM v_game.preferred_opponent_gender THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'GENDER_MISMATCH';
    END IF;
    IF NEW.status = 'joined' AND v_game.join_mode = 'request' AND v_old IS DISTINCT FROM 'pending' THEN
      RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
    END IF;
    RETURN NEW;
  END IF;

  IF v_host THEN
    IF NEW.status = 'joined' AND NOT v_self AND v_old = 'requested' THEN
      IF v_over THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
      END IF;
      RETURN NEW;
    END IF;
    IF NEW.status = 'joined' AND v_self AND NOT v_over THEN
      RETURN NEW;
    END IF;
    IF NEW.status = 'left' AND v_self THEN
      RETURN NEW;
    END IF;
    IF NEW.status = 'pending' AND NOT v_self
       AND (TG_OP = 'INSERT' OR v_old IN ('declined', 'left', 'refused', 'cancelled')) THEN
      RETURN NEW;
    END IF;
    IF NEW.status IN ('refused', 'kicked', 'cancelled') AND NOT v_self AND TG_OP = 'UPDATE'
       AND NOT (v_old = 'joined' AND v_game.ends_at < now()) THEN
      RETURN NEW;
    END IF;
  END IF;

  RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MATCH_UNAVAILABLE';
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

    -- Leaving does not end a suspension: the organizer does, or its end date.
    IF v_existing.status = 'inactive' AND v_existing.suspended_at IS NOT NULL
       AND COALESCE(v_existing.suspended_until, 'infinity') > now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SUSPENSION_STANDS';
    END IF;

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

CREATE OR REPLACE FUNCTION public.league_join_via_invite(p_token text)
 RETURNS league_members
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id      uuid := auth.uid();
    v_league_id      uuid;
    v_league         leagues;
    v_link           league_invite_links;
    v_is_player_link boolean;
    v_existing       league_members;
    v_row            league_members;
    v_active_count   integer;
    v_position       integer;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT league_id INTO v_league_id
      FROM league_invite_links WHERE token = p_token;
    IF v_league_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    -- League before link, matching every other league RPC's lock order.
    SELECT * INTO v_league FROM leagues WHERE id = v_league_id FOR UPDATE;
    IF v_league.id IS NULL OR v_league.status = 'closed' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    SELECT * INTO v_link FROM league_invite_links WHERE token = p_token FOR UPDATE;
    IF v_link.id IS NULL
       OR v_link.revoked_at IS NOT NULL
       OR (v_link.expires_at IS NOT NULL AND v_link.expires_at <= now())
       OR (v_link.max_uses IS NOT NULL AND v_link.uses >= v_link.max_uses) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITE_INVALID';
    END IF;

    IF v_league.status <> 'active' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_NOT_ACTIVE';
    END IF;

    IF v_league.organizer_id = v_caller_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_MEMBER';
    END IF;

    v_is_player_link := (v_link.kind = 'player');

    -- A player link is re-validated at redeem: the league may have gone
    -- private or switched to invite_only after the link was shared.
    IF v_is_player_link
       AND (v_league.visibility <> 'public'
            OR v_league.join_mode = 'invite_only') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SHARING_NOT_AVAILABLE';
    END IF;

    SELECT * INTO v_existing
      FROM league_members
     WHERE league_id = v_league_id AND user_id = v_caller_id
     FOR UPDATE;

    -- Leaving does not end a suspension: the organizer does, or its end date.
    IF v_existing.status = 'inactive' AND v_existing.suspended_at IS NOT NULL
       AND COALESCE(v_existing.suspended_until, 'infinity') > now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SUSPENSION_STANDS';
    END IF;

    -- Idempotent re-tap: already in (or seat held) → hand back the existing row.
    IF v_existing.id IS NOT NULL AND v_existing.status IN ('active', 'suspended') THEN
        RETURN v_existing;
    END IF;

    IF v_existing.id IS NOT NULL AND v_existing.status = 'pending' THEN
        IF v_is_player_link AND v_existing.invited_by IS NULL THEN
            -- Their self-request already stands; a player link adds nothing.
            RETURN v_existing;
        END IF;
        -- An organizer link admits a pending request/invite on the spot, and a
        -- player link resolves a personal invite exactly like tapping Join —
        -- league_join's accept-invite branch handles the latter below.
        IF NOT v_is_player_link THEN
            PERFORM public.assert_caller_plays_sport(v_league.sport_id);

            -- A pending hold can mean "queued because the league is full"; the
            -- cap binds this admission like it binds league_approve_member.
            SELECT count(*) INTO v_active_count
              FROM league_members
             WHERE league_id = v_league_id AND status IN ('active', 'suspended');
            IF v_league.member_capacity IS NOT NULL
               AND v_active_count >= v_league.member_capacity THEN
                RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_FULL';
            END IF;

            UPDATE league_members
               SET status      = 'active',
                   approved_at = now(),
                   left_at     = NULL,
                   version     = version + 1,
                   updated_at  = now()
             WHERE id = v_existing.id
            RETURNING * INTO v_row;

            UPDATE league_member_waitlist
               SET promoted_at = now()
             WHERE league_id = v_league_id AND user_id = v_caller_id AND promoted_at IS NULL;
        ELSE
            v_row := public.league_join(v_league_id);
        END IF;

    ELSIF v_is_player_link THEN
        -- The whole point of the delegation: join_mode mapping, rating band,
        -- reputation gate, capacity and waitlist all come from the one live
        -- league_join, so this path can never silently drift from it.
        v_row := public.league_join(v_league_id);

    ELSE
        -- Organizer link, fresh joiner: skeleton key past join_mode and the
        -- rating/reputation gates, but never past a full roster.
        PERFORM public.assert_caller_plays_sport(v_league.sport_id);

        SELECT count(*) INTO v_active_count
          FROM league_members
         WHERE league_id = v_league_id AND status IN ('active', 'suspended');

        IF v_league.member_capacity IS NOT NULL
           AND v_active_count >= v_league.member_capacity THEN

            IF NOT COALESCE(v_league.waitlist_enabled, false) THEN
                RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_FULL';
            END IF;

            -- Queue them, same shape as league_join's waitlist block.
            IF NOT EXISTS (
                SELECT 1 FROM league_member_waitlist
                 WHERE league_id = v_league_id AND user_id = v_caller_id AND promoted_at IS NULL
            ) THEN
                SELECT COALESCE(max(position), 0) + 1 INTO v_position
                  FROM league_member_waitlist
                 WHERE league_id = v_league_id AND promoted_at IS NULL;

                INSERT INTO league_member_waitlist (league_id, user_id, position)
                VALUES (v_league_id, v_caller_id, v_position)
                ON CONFLICT (league_id, user_id) DO UPDATE
                   SET position = EXCLUDED.position, joined_at = now(), promoted_at = NULL;
            END IF;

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
                VALUES (v_league_id, v_caller_id, 'member', 'pending')
                RETURNING * INTO v_row;
            END IF;
        ELSE
            IF v_existing.id IS NOT NULL THEN
                UPDATE league_members
                   SET status      = 'active',
                       approved_at = now(),
                       left_at     = NULL,
                       version     = version + 1,
                       updated_at  = now()
                 WHERE id = v_existing.id
                RETURNING * INTO v_row;
            ELSE
                INSERT INTO league_members (league_id, user_id, role, status, approved_at)
                VALUES (v_league_id, v_caller_id, 'member', 'active', now())
                RETURNING * INTO v_row;
            END IF;

            UPDATE league_member_waitlist
               SET promoted_at = now()
             WHERE league_id = v_league_id AND user_id = v_caller_id AND promoted_at IS NULL;
        END IF;
    END IF;

    UPDATE league_invite_links SET uses = uses + 1 WHERE id = v_link.id;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'membership', v_row.id,
        CASE WHEN v_is_player_link THEN 'join_via_player_invite' ELSE 'join_via_invite' END,
        v_caller_id,
        jsonb_build_object(
            'league_id', v_league_id,
            'link_id', v_link.id,
            'link_kind', v_link.kind,
            'shared_by', v_link.created_by,
            'previous_status', v_existing.status,
            'status', v_row.status
        )
    );

    RETURN v_row;
END;
$function$;

-- Counts leagues and tournaments together. Super admins are not limited.
CREATE FUNCTION private.event_invitations_left(p_organizer uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  c_daily_limit constant integer := 50;
BEGIN
  IF private.is_super_admin() THEN
    RETURN 2147483647;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('event_invitation:' || p_organizer::text, 0));
  RETURN c_daily_limit - (SELECT count(*) FROM public.leagues_tournaments_audit a
                           WHERE a.actor_id = p_organizer AND a.action IN ('invite_member', 'invite_player')
                             AND a.occurred_at > now() - interval '24 hours');
END;
$$;
REVOKE ALL ON FUNCTION private.event_invitations_left(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.league_invite_members(p_league_id uuid, p_user_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id    uuid := auth.uid();
    v_league       leagues;
    v_active_count integer;
    v_inviter_name text;
    v_uid          uuid;
    v_existing     league_members;
    v_member_id    uuid;
    v_invited      integer := 0;
    v_left         integer;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = p_league_id FOR UPDATE;
    IF v_league.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_NOT_FOUND';
    END IF;

    IF NOT (public.is_league_organizer(p_league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    IF v_league.status <> 'active' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_NOT_ACTIVE';
    END IF;

    v_left := private.event_invitations_left(v_caller_id);

    SELECT first_name INTO v_inviter_name FROM profile WHERE id = v_caller_id;

    SELECT count(*) INTO v_active_count
      FROM league_members WHERE league_id = p_league_id AND status = 'active';

    FOREACH v_uid IN ARRAY p_user_ids LOOP
        CONTINUE WHEN v_uid IS NULL OR v_uid = v_caller_id;
        EXIT WHEN v_league.member_capacity IS NOT NULL
                  AND v_active_count >= v_league.member_capacity
                  AND NOT COALESCE(v_league.waitlist_enabled, false);

        -- Must play the league's sport.
        CONTINUE WHEN NOT EXISTS (
            SELECT 1 FROM player_sport ps
             WHERE ps.player_id = v_uid AND ps.sport_id = v_league.sport_id AND ps.is_active = true
        );

        SELECT * INTO v_existing
          FROM league_members WHERE league_id = p_league_id AND user_id = v_uid;

        -- Already active / pending / suspended → don't double-invite.
        CONTINUE WHEN v_existing.id IS NOT NULL
                      AND v_existing.status IN ('active', 'pending', 'suspended');

        -- Send what the day still allows; refuse when nothing could be sent.
        IF v_invited >= v_left THEN
            EXIT WHEN v_invited > 0;
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITATION_LIMIT_REACHED';
        END IF;

        IF v_existing.id IS NOT NULL THEN
            -- Reactivate a former (inactive) row as a fresh invite.
            UPDATE league_members
               SET status      = 'pending',
                   role        = 'member',
                   invited_by  = v_caller_id,
                   approved_at = NULL,
                   approved_by = NULL,
                   left_at     = NULL,
                   suspended_at     = NULL,
                   suspended_until  = NULL,
                   suspended_reason = NULL,
                   version     = version + 1,
                   updated_at  = now()
             WHERE id = v_existing.id
            RETURNING id INTO v_member_id;
        ELSE
            INSERT INTO league_members (league_id, user_id, role, status, invited_by)
            VALUES (p_league_id, v_uid, 'member', 'pending', v_caller_id)
            RETURNING id INTO v_member_id;
        END IF;

        v_invited := v_invited + 1;

        PERFORM insert_notification(
            v_uid,
            'league_invitation',
            p_league_id,
            CASE WHEN public.lt_user_is_fr(v_uid) THEN 'Invitation à une ligue' ELSE 'League invitation' END,
            CASE WHEN public.lt_user_is_fr(v_uid)
                 THEN COALESCE(v_inviter_name, 'Un organisateur') || ' t''invite à '
                      || COALESCE(v_league.name, 'une ligue') || '. Ça te dit?'
                 ELSE COALESCE(v_inviter_name, 'An organizer') || ' invited you to '
                      || COALESCE(v_league.name, 'a league') || '. Tap to accept.'
            END,
            jsonb_build_object('entityKind', 'league', 'leagueId', p_league_id,
                               'leagueName', v_league.name, 'invitedBy', v_caller_id),
            'high'
        );

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES ('membership', v_member_id, 'invite_member', v_caller_id,
                jsonb_build_object('league_id', p_league_id, 'invitee', v_uid));
    END LOOP;

    RETURN v_invited;
END;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_invite_players(p_tournament_id uuid, p_user_ids uuid[])
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id    uuid := auth.uid();
    v_tournament   tournaments;
    v_active_count integer;
    v_inviter_name text;
    v_uid          uuid;
    v_existing     tournament_registrations;
    v_reg_id       uuid;
    v_invited      integer := 0;
    v_left         integer;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_tournament FROM tournaments WHERE id = p_tournament_id FOR UPDATE;
    IF v_tournament.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_NOT_FOUND';
    END IF;

    IF NOT public.is_tournament_organizer(p_tournament_id) AND NOT public.is_admin() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    IF v_tournament.status <> 'registration_open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'TOURNAMENT_REG_CLOSED';
    END IF;

    v_left := private.event_invitations_left(v_caller_id);

    SELECT first_name INTO v_inviter_name FROM profile WHERE id = v_caller_id;

    SELECT count(*) INTO v_active_count
      FROM tournament_registrations
     WHERE tournament_id = p_tournament_id
       AND status IN ('registered', 'pending');

    FOREACH v_uid IN ARRAY p_user_ids LOOP
        CONTINUE WHEN v_uid IS NULL OR v_uid = v_caller_id;
        EXIT WHEN v_active_count >= v_tournament.max_participants;

        -- Must play the sport.
        CONTINUE WHEN NOT EXISTS (
            SELECT 1 FROM player_sport ps
             WHERE ps.player_id = v_uid
               AND ps.sport_id  = v_tournament.sport_id
               AND ps.is_active = true
        );

        -- Already an active partner on another entry → leave alone.
        CONTINUE WHEN EXISTS (
            SELECT 1 FROM tournament_registrations r
             WHERE r.tournament_id   = p_tournament_id
               AND r.partner_user_id = v_uid
               AND r.status IN ('registered', 'pending', 'waitlisted')
        );

        -- Their own captain row (UNIQUE per tournament + user), if any.
        SELECT * INTO v_existing
          FROM tournament_registrations
         WHERE tournament_id = p_tournament_id AND user_id = v_uid;

        -- Active (already in/invited) or organizer-removed (terminal) → skip.
        CONTINUE WHEN v_existing.id IS NOT NULL
                      AND v_existing.status IN ('registered', 'pending', 'waitlisted', 'disqualified');

        -- Send what the day still allows; refuse when nothing could be sent.
        IF v_invited >= v_left THEN
            EXIT WHEN v_invited > 0;
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVITATION_LIMIT_REACHED';
        END IF;

        IF v_existing.id IS NOT NULL THEN
            -- Reactivate a withdrawn/revoked row as a fresh invite.
            UPDATE tournament_registrations
               SET status          = 'pending',
                   invited_by      = v_caller_id,
                   partner_user_id = NULL,
                   withdrawn_at    = NULL,
                   approved_at     = NULL,
                   version         = version + 1,
                   updated_at      = now()
             WHERE id = v_existing.id
            RETURNING id INTO v_reg_id;
        ELSE
            INSERT INTO tournament_registrations (tournament_id, user_id, status, invited_by)
            VALUES (p_tournament_id, v_uid, 'pending', v_caller_id)
            RETURNING id INTO v_reg_id;
        END IF;

        v_active_count := v_active_count + 1;
        v_invited      := v_invited + 1;

        PERFORM insert_notification(
            v_uid,
            'tournament_invitation',
            p_tournament_id,
            CASE WHEN public.lt_user_is_fr(v_uid) THEN 'Invitation à un tournoi' ELSE 'Tournament invitation' END,
            CASE WHEN public.lt_user_is_fr(v_uid)
              THEN COALESCE(v_inviter_name, 'Un organisateur') || ' t''invite à ' || COALESCE(v_tournament.name, 'un tournoi') || '. Ça te dit?'
              ELSE COALESCE(v_inviter_name, 'An organizer') || ' invited you to ' || COALESCE(v_tournament.name, 'a tournament') || '. Tap to accept.'
            END,
            jsonb_build_object('tournamentId', p_tournament_id, 'tournamentName', v_tournament.name, 'invitedBy', v_caller_id),
            'high'
        );

        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES ('registration', v_reg_id, 'invite_player', v_caller_id,
                jsonb_build_object('tournament_id', p_tournament_id, 'invitee', v_uid));
    END LOOP;

    RETURN v_invited;
END;
$function$;

CREATE OR REPLACE FUNCTION private.service_fee_policy(p_organizer_id uuid, p_event_pct_bps integer DEFAULT NULL::integer, p_event_flat_cents integer DEFAULT NULL::integer, p_event_cap_cents integer DEFAULT NULL::integer)
 RETURNS TABLE(pct_bps integer, flat_cents integer, cap_cents integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT
        COALESCE(p_event_pct_bps,    ofo.pct_bps,    d.pct_bps),
        COALESCE(p_event_flat_cents, ofo.flat_cents, d.flat_cents),
        COALESCE(p_event_cap_cents,  ofo.cap_cents,  d.cap_cents)
    FROM public.platform_service_fee_default d
    LEFT JOIN public.organizer_fee_override ofo ON ofo.organizer_id = p_organizer_id;
$function$;
REVOKE ALL ON FUNCTION private.service_fee_policy(uuid, integer, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.service_fee_policy(uuid, integer, integer, integer) TO authenticated, service_role;

-- Runs with the caller's rights: the fee functions ask about anyone, a person only about themselves.
CREATE OR REPLACE FUNCTION public.resolve_service_fee_policy(p_organizer_id uuid, p_event_pct_bps integer DEFAULT NULL::integer, p_event_flat_cents integer DEFAULT NULL::integer, p_event_cap_cents integer DEFAULT NULL::integer)
 RETURNS TABLE(pct_bps integer, flat_cents integer, cap_cents integer)
 LANGUAGE sql
 STABLE SECURITY INVOKER
 SET search_path TO ''
AS $function$
  SELECT f.pct_bps, f.flat_cents, f.cap_cents
    FROM private.service_fee_policy(p_organizer_id, p_event_pct_bps, p_event_flat_cents, p_event_cap_cents) f
   WHERE NOT private.is_client_write() OR p_organizer_id = (SELECT auth.uid());
$function$;
REVOKE ALL ON FUNCTION public.resolve_service_fee_policy(uuid, integer, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_service_fee_policy(uuid, integer, integer, integer) TO authenticated, service_role;
