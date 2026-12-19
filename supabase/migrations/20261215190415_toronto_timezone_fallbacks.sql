-- Replace the America/Toronto pins that misbehave outside Eastern time.
-- Fallbacks now go through resolve_timezone / player_timezone (device zone,
-- then the market's, then Toronto).

-- New facilities without a time zone take their market's.
CREATE OR REPLACE FUNCTION public.set_market_id_from_location()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
BEGIN
  NEW.market_id := public.derive_market_id(NEW.location);
  IF NEW.timezone IS NULL THEN
    NEW.timezone := (SELECT m.timezone FROM public.market m WHERE m.id = NEW.market_id);
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.lt_format_date_fr(p_ts timestamptz, p_tz text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE WHEN extract(day FROM p_ts AT TIME ZONE p_tz)::int = 1
           THEN '1er' ELSE extract(day FROM p_ts AT TIME ZONE p_tz)::int::text END
    || ' ' ||
    (ARRAY['janvier','février','mars','avril','mai','juin','juillet','août',
           'septembre','octobre','novembre','décembre'])
    [extract(month FROM p_ts AT TIME ZONE p_tz)::int];
$$;

-- One-argument form kept for existing callers (Montreal events).
CREATE OR REPLACE FUNCTION public.lt_format_date_fr(p_ts timestamptz)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT public.lt_format_date_fr(p_ts, 'America/Toronto');
$$;

-- Session zone when the client sends none: venue, then league market or organizer.
CREATE OR REPLACE FUNCTION public.lt_session_default_timezone(p_season_id uuid, p_facility_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.resolve_timezone(
    (SELECT f.timezone FROM public.facility f WHERE f.id = COALESCE(p_facility_id, l.facility_id)),
    COALESCE(l.market_id, (SELECT p.market_id FROM public.player p WHERE p.id = auth.uid()))
  )
  FROM public.seasons s
  JOIN public.leagues l ON l.id = s.league_id
  WHERE s.id = p_season_id;
$$;

REVOKE EXECUTE ON FUNCTION public.lt_session_default_timezone(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lt_session_default_timezone(uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.create_casual_match(
  p_sport_id          uuid,
  p_slot_start        timestamptz,
  p_player_ids        uuid[],
  p_format            match_format_enum default 'singles',
  p_facility_id       uuid default null,
  p_duration_minutes  int  default 60,
  p_source_message_id uuid default null,
  p_option_index      int  default null,
  p_location_name     text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $fn$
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
      insert into public.match_participant (match_id, player_id, status)
      values (v_match_id, v_pid, 'joined')
      on conflict (match_id, player_id) do nothing;
    end if;
  end loop;

  -- Flip the organizer card to its "game created" state.
  if p_source_message_id is not null then
    update public.message
    set metadata = coalesce(metadata, '{}'::jsonb)
      || jsonb_build_object('created_match_id', v_match_id, 'confirmed_option_index', p_option_index)
    where id = p_source_message_id;
  end if;

  return v_match_id;
end;
$fn$;

CREATE OR REPLACE FUNCTION public.match_organizer_add_custom_option(
    p_message_id  uuid,
    p_slot_start  timestamptz,
    p_facility_id uuid DEFAULT NULL,
    p_place_name  text DEFAULT NULL
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $fn$
DECLARE
    v_caller   uuid := auth.uid();
    v_conv     uuid;
    v_meta     jsonb;
    v_parts    uuid[];
    v_place    text := nullif(btrim(coalesce(p_place_name, '')), '');
    v_fac_name text;
    v_fac_tz   text;
    v_key      text;
    v_idx      int;
    v_opt      jsonb;
    v_local    timestamp;
    v_actor    text;
BEGIN
    IF v_caller IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    -- Row-lock the card: two players proposing at once must not clobber each
    -- other's append (the whole options array is rewritten below).
    SELECT m.conversation_id, m.metadata INTO v_conv, v_meta
      FROM message m
     WHERE m.id = p_message_id
       AND m.message_type = 'match_organizer'
       AND m.deleted_at IS NULL
     FOR UPDATE;

    IF v_conv IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_NOT_FOUND';
    END IF;

    SELECT array_agg(value::uuid) INTO v_parts
      FROM jsonb_array_elements_text(v_meta->'participant_ids');

    IF v_parts IS NULL OR NOT (v_caller = ANY(v_parts)) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_A_PARTICIPANT';
    END IF;

    IF COALESCE(v_meta->>'created_match_id', '') <> ''
       OR COALESCE(v_meta->>'confirmed_option_index', '') <> '' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CARD_ALREADY_SETTLED';
    END IF;

    IF p_slot_start IS NULL OR p_slot_start <= now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SLOT_IN_PAST';
    END IF;

    IF p_facility_id IS NOT NULL THEN
        SELECT f.name, f.timezone INTO v_fac_name, v_fac_tz
          FROM facility f WHERE f.id = p_facility_id;
        IF v_fac_name IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'FACILITY_NOT_FOUND';
        END IF;
    END IF;

    -- Same identity formula match_organizer_options uses, so proposing a slot
    -- the engine already offered at the same facility dedupes onto that option
    -- (and just records the vote) instead of listing it twice.
    v_key := md5(
        extract(epoch FROM p_slot_start)::text || '|' ||
        COALESCE(p_facility_id::text, v_place, 'none')
    );

    SELECT (ord - 1) INTO v_idx
      FROM jsonb_array_elements(COALESCE(v_meta->'options', '[]'::jsonb))
           WITH ORDINALITY AS x(o, ord)
     WHERE o->>'option_key' = v_key
     LIMIT 1;

    IF v_idx IS NULL THEN
        v_local := p_slot_start AT TIME ZONE COALESCE(v_fac_tz, public.player_timezone(v_caller));

        -- free_count stays NULL on purpose: the engine never vetted this slot,
        -- so the card must not claim "you are both free".
        v_opt := jsonb_build_object(
            'slot_start',      p_slot_start,
            'day_label',       lower(to_char(v_local, 'FMDay')),
            'hour_of_day',     extract(hour FROM v_local)::int,
            'facility_id',     p_facility_id,
            'facility_name',   COALESCE(v_fac_name, v_place),
            'court_name',      NULL,
            'court_count',     0,
            'price_cents',     NULL,
            'court_confirmed', false,
            'tier',            'custom',
            'distance_km',     NULL,
            'free_count',      NULL,
            'option_key',      v_key,
            'place_name',      v_place,
            'proposed_by',     v_caller
        );

        v_idx  := jsonb_array_length(COALESCE(v_meta->'options', '[]'::jsonb));
        v_meta := (v_meta - 'no_overlap')
                  || jsonb_build_object(
                       'options',
                       COALESCE(v_meta->'options', '[]'::jsonb) || jsonb_build_array(v_opt)
                     );

        UPDATE message
           SET metadata   = v_meta,
               content    = 'Suggestions d''heures pour jouer - Suggested times to play',
               updated_at = now()
         WHERE id = p_message_id;
    END IF;

    -- Proposing a slot IS a thumbs-up for it.
    INSERT INTO match_time_vote (message_id, player_id, option_index)
    VALUES (p_message_id, v_caller, v_idx)
    ON CONFLICT DO NOTHING;

    -- Deliberately NOT silent, unlike the ambient availability refresh: a human
    -- proposing a time is exactly the moment the opponent should be pinged.
    SELECT COALESCE(first_name, 'Un joueur') INTO v_actor
      FROM profile WHERE id = v_caller;

    INSERT INTO message (conversation_id, sender_id, content, status, message_type, metadata)
    VALUES (
        v_conv,
        COALESCE(
            (SELECT id FROM player WHERE id = 'a11a0000-0000-4000-8000-000000000001'::uuid),
            v_caller
        ),
        -- Plain-text fallback only; the client renders this from
        -- metadata.system_note + actor_name in the viewer's own locale.
        v_actor || ' a propose un autre moment',
        'sent', 'user',
        jsonb_build_object(
            'system_note', 'custom_option_added',
            'actor_name',  v_actor
        )
    );

    RETURN v_idx;
END;
$fn$;

CREATE OR REPLACE FUNCTION public.session_create(
    p_season_id          uuid,
    p_name               text,
    p_scheduled_at       timestamptz,
    p_timezone           text          DEFAULT NULL,
    p_duration_minutes   smallint      DEFAULT 90,
    p_facility_id        uuid          DEFAULT NULL,
    p_venue_name         text          DEFAULT NULL,
    p_capacity           smallint      DEFAULT NULL,
    p_rounds             smallint      DEFAULT 1,
    p_pairing_mode       pairing_mode  DEFAULT 'by_rank',
    p_play_window_ends_at timestamptz  DEFAULT NULL
)
RETURNS sessions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_id    uuid := auth.uid();
    v_season       seasons;
    v_league       leagues;
    v_formats      entry_format[];
    v_match_format match_format;
    v_tz           text;
    v_row          sessions;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_season FROM seasons WHERE id = p_season_id;
    IF v_season.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = v_season.league_id;

    IF NOT (public.is_league_organizer(v_season.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    -- A paused league takes no new sessions; in-flight ones still play out.
    IF v_league.status <> 'active' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'LEAGUE_NOT_ACTIVE';
    END IF;

    IF v_season.status <> 'open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_OPEN';
    END IF;

    IF length(coalesce(trim(p_name), '')) = 0 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_NAME';
    END IF;

    IF p_scheduled_at IS NULL OR p_scheduled_at <= now() THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_SCHEDULE';
    END IF;

    -- A window that ends before it opens is not a window. The table CHECK says
    -- the same thing; this one names the parameter the organizer got wrong.
    IF p_play_window_ends_at IS NOT NULL AND p_play_window_ends_at <= p_scheduled_at THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_PLAY_WINDOW';
    END IF;

    -- Formats / match format inherit the season's frozen rules.
    v_formats := COALESCE(
        (SELECT array_agg(value::entry_format)
           FROM jsonb_array_elements_text(v_season.rules -> 'formatsAllowed')),
        ARRAY['singles']::entry_format[]
    );
    v_match_format := NULLIF(v_season.rules ->> 'matchFormat', '')::match_format;

    v_tz := COALESCE(NULLIF(p_timezone, ''), public.lt_session_default_timezone(p_season_id, p_facility_id));

    INSERT INTO sessions (
        season_id, name, scheduled_at, duration_minutes, timezone,
        facility_id, venue_name, capacity, rounds,
        formats_allowed, match_format, pairing_mode, status,
        play_window_ends_at
    )
    VALUES (
        p_season_id, p_name, p_scheduled_at, COALESCE(p_duration_minutes, 90), v_tz,
        COALESCE(p_facility_id, v_league.facility_id),
        COALESCE(p_venue_name, v_league.venue_name),
        p_capacity, COALESCE(p_rounds, 1),
        v_formats, v_match_format, COALESCE(p_pairing_mode, 'by_rank'), 'draft',
        p_play_window_ends_at
    )
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES (
        'session', v_row.id, 'create', v_caller_id,
        jsonb_build_object(
            'season_id', p_season_id,
            'name', v_row.name,
            'scheduled_at', v_row.scheduled_at,
            'play_window_ends_at', v_row.play_window_ends_at
        )
    );

    RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.session_create_series(
    p_season_id        uuid,
    p_name             text,
    p_first_at         timestamptz,
    p_repeat_every_days integer,
    p_occurrences      integer,
    p_timezone         text DEFAULT NULL,
    p_duration_minutes smallint DEFAULT 90,
    p_facility_id      uuid DEFAULT NULL,
    p_venue_name       text DEFAULT NULL,
    p_capacity         smallint DEFAULT NULL,
    p_rounds           smallint DEFAULT 1,
    p_pairing_mode     pairing_mode DEFAULT 'by_rank',
    p_window_days      smallint DEFAULT NULL
)
RETURNS SETOF sessions
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_season      seasons;
    v_tz          text := COALESCE(NULLIF(p_timezone, ''), public.lt_session_default_timezone(p_season_id, p_facility_id), 'UTC');
    v_first_local timestamp;
    v_last_at     timestamptz;
    v_at          timestamptz;
    i             integer;
BEGIN
    -- Weekly, every two weeks, every four weeks. Anything else would need a
    -- real recurrence rule (nth weekday, month ends), which nobody has asked
    -- for and which the season window makes largely pointless.
    IF p_repeat_every_days NOT IN (7, 14, 28) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_RECURRENCE';
    END IF;
    IF p_occurrences IS NULL OR p_occurrences NOT BETWEEN 2 AND 26 THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_OCCURRENCES';
    END IF;

    -- A window longer than the gap would overlap the next occurrence, leaving
    -- members owing games to two sessions on the same days.
    IF p_window_days IS NOT NULL
       AND (p_window_days < 1 OR p_window_days > p_repeat_every_days) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_PLAY_WINDOW';
    END IF;

    BEGIN
        v_first_local := p_first_at AT TIME ZONE v_tz;
    EXCEPTION WHEN OTHERS THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'INVALID_TIMEZONE';
    END;

    SELECT * INTO v_season FROM seasons WHERE id = p_season_id;
    IF v_season.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
    END IF;
    IF NOT (public.is_league_organizer(v_season.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    -- The last one has to land inside the season. end_date is a date, so the
    -- comparison is against the end of that day.
    v_last_at := (v_first_local
                  + ((p_occurrences - 1) * p_repeat_every_days) * interval '1 day')
                 AT TIME ZONE v_tz;
    IF v_last_at >= (v_season.end_date + 1)::timestamptz THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SERIES_EXCEEDS_SEASON';
    END IF;

    FOR i IN 0..(p_occurrences - 1) LOOP
        -- Calendar-day arithmetic on the LOCAL timestamp: 18:00 stays 18:00 on
        -- both sides of a DST transition.
        v_at := (v_first_local + (i * p_repeat_every_days) * interval '1 day')
                AT TIME ZONE v_tz;
        RETURN QUERY
        SELECT * FROM public.session_create(
            p_season_id, p_name, v_at, p_timezone, p_duration_minutes,
            p_facility_id, p_venue_name, p_capacity, p_rounds, p_pairing_mode,
            CASE WHEN p_window_days IS NULL THEN NULL
                 ELSE v_at + (p_window_days * interval '1 day') END);
    END LOOP;

    RETURN;
END;
$$;

CREATE OR REPLACE FUNCTION public.process_tournament_closing_soon_fanout(p_batch_size int DEFAULT 250)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  c_max_attempts constant int := 5;
  v_job record;
  v_t record;
  v_spots integer;
  v_batch_count integer := 0;
  v_last uuid;
  v_tz text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('tournament_closing_soon_fanout')) THEN
    RETURN 0;
  END IF;

  SELECT * INTO v_job
  FROM public.tournament_closing_fanout_job
  WHERE status = 'pending'
  ORDER BY id
  LIMIT 1;

  IF v_job IS NULL THEN
    RETURN 0;
  END IF;

  IF v_job.attempts >= c_max_attempts THEN
    UPDATE public.tournament_closing_fanout_job
       SET status = 'error', last_error = 'max attempts reached', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  SELECT t.*, sp.name AS sport_name INTO v_t
  FROM public.tournaments t
  JOIN public.sport sp ON sp.id = t.sport_id
  WHERE t.id = v_job.tournament_id;

  -- Gone, no longer open, or past the deadline: close the job quietly.
  IF v_t IS NULL
     OR v_t.status <> 'registration_open'
     OR v_t.registration_closes_at IS NULL
     OR v_t.registration_closes_at <= now()
  THEN
    UPDATE public.tournament_closing_fanout_job
       SET status = 'done', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  v_tz := public.resolve_timezone(
    (SELECT f.timezone FROM public.facility f WHERE f.id = v_t.facility_id), v_t.market_id);

  SELECT GREATEST(0, v_t.max_participants - count(*)) INTO v_spots
  FROM public.tournament_registrations tr
  WHERE tr.tournament_id = v_t.id
    AND tr.status IN ('registered', 'pending', 'payment_pending');

  -- Full draw: nothing to sell.
  IF v_spots <= 0 THEN
    UPDATE public.tournament_closing_fanout_job
       SET status = 'done', updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END IF;

  BEGIN
    WITH batch AS (
      SELECT n.user_id
      FROM public.notification n
      WHERE n.type = 'tournament_registration_open'
        AND n.target_id = v_t.id
        AND (v_job.last_player_id IS NULL OR n.user_id > v_job.last_player_id)
        AND n.user_id != v_t.organizer_id
        AND NOT EXISTS (
          SELECT 1 FROM public.tournament_registrations tr
          WHERE tr.tournament_id = v_t.id AND tr.user_id = n.user_id
        )
        AND NOT EXISTS (
          SELECT 1 FROM public.notification n2
          WHERE n2.user_id = n.user_id
            AND n2.type = 'tournament_registration_closing_soon'
            AND n2.target_id = v_t.id
        )
      ORDER BY n.user_id
      LIMIT p_batch_size
    ),
    ins AS (
      INSERT INTO public.notification (user_id, type, title, body, payload, target_id, priority)
      SELECT
        b.user_id,
        'tournament_registration_closing_soon',
        CASE WHEN public.lt_user_is_fr(b.user_id)
          THEN 'Dernière chance · ' || v_t.name
          ELSE 'Last chance · ' || v_t.name
        END,
        CASE WHEN public.lt_user_is_fr(b.user_id)
          THEN 'Les inscriptions ferment le '
            || public.lt_format_date_fr(v_t.registration_closes_at, v_tz)
            || '. Il reste ' || v_spots
            || CASE WHEN v_spots = 1 THEN ' place' ELSE ' places' END
            || '. Inscris-toi vite!'
          ELSE 'Registration closes '
            || to_char(v_t.registration_closes_at AT TIME ZONE v_tz, 'FMMon DD')
            || '. ' || v_spots
            || CASE WHEN v_spots = 1 THEN ' spot' ELSE ' spots' END
            || ' left. Tap to register.'
        END,
        jsonb_build_object(
          'tournamentId', v_t.id,
          'tournamentName', v_t.name,
          'sportName', COALESCE(v_t.sport_name, ''),
          'spotsLeft', v_spots,
          'closesAt', v_t.registration_closes_at
        ),
        v_t.id,
        'high'
      FROM batch b
      RETURNING user_id
    )
    SELECT count(*),
           (SELECT i2.user_id FROM ins i2 ORDER BY i2.user_id DESC LIMIT 1)
      INTO v_batch_count, v_last
      FROM ins;

    IF v_batch_count < p_batch_size THEN
      UPDATE public.tournament_closing_fanout_job
         SET status = 'done',
             notified_count = notified_count + COALESCE(v_batch_count, 0),
             last_player_id = COALESCE(v_last, last_player_id),
             updated_at = now()
       WHERE id = v_job.id;
    ELSE
      UPDATE public.tournament_closing_fanout_job
         SET notified_count = notified_count + v_batch_count,
             last_player_id = v_last,
             updated_at = now()
       WHERE id = v_job.id;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    UPDATE public.tournament_closing_fanout_job
       SET attempts = attempts + 1, last_error = SQLERRM, updated_at = now()
     WHERE id = v_job.id;
    RETURN 0;
  END;

  RETURN COALESCE(v_batch_count, 0);
END;
$$;
