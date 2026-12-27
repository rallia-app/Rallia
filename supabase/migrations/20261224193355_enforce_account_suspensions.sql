-- ============================================================================
-- One suspension that really cuts access.
--   player_ban stays the record. A row that is active AND enforced means:
--     * sign-in, token refresh and every getUser() check refused (auth.users.banned_until)
--     * every API call from an already open session refused (PostgREST pre-request)
--     * new files and realtime chat messages refused (restrictive policies)
--     * hidden from player search, suggestions and game generation
--     * upcoming quick games cancelled or left, the other players told
--   Tournament and league games, registrations and payments are never touched.
--   Rows that existed before this migration are NOT enforced.
--
-- Emergency off switch for the per-request check:
--   ALTER ROLE authenticator RESET pgrst.db_pre_request; NOTIFY pgrst, 'reload config';
-- ============================================================================

ALTER TABLE public.player_ban
  ADD COLUMN enforced         boolean NOT NULL DEFAULT false,
  ADD COLUMN reason_code      text CHECK (reason_code IN (
    'harassment', 'cheating', 'inappropriate_content', 'spam',
    'impersonation', 'no_show', 'unsportsmanlike', 'other')),
  ADD COLUMN player_message   text CHECK (char_length(player_message) <= 500),
  ADD COLUMN hidden_sport_ids uuid[] NOT NULL DEFAULT '{}',
  ADD COLUMN games_cancelled  integer NOT NULL DEFAULT 0,
  ADD COLUMN games_left       integer NOT NULL DEFAULT 0;

-- Existing rows keep false; anything created from now on is enforced, including
-- bans created by an older version of the admin screens.
ALTER TABLE public.player_ban ALTER COLUMN enforced SET DEFAULT true;

COMMENT ON COLUMN public.player_ban.enforced IS
  'False for bans recorded before suspensions were enforced. Only active + enforced rows block access.';
COMMENT ON COLUMN public.player_ban.reason IS 'Internal. May quote a report: never show it to the player.';
COMMENT ON COLUMN public.player_ban.player_message IS 'Optional note shown to the suspended player, as typed.';

CREATE UNIQUE INDEX player_ban_one_enforced_per_player
  ON public.player_ban (player_id) WHERE is_active AND enforced;

-- The internal reason can quote the person who reported them. The suspended
-- player gets get_my_suspension() instead.
DROP POLICY "Players can view own ban" ON public.player_ban;

-- ---------------------------------------------------------------------------
-- Checks
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.is_account_suspended()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.player_ban b
     WHERE b.player_id = auth.uid() AND b.is_active AND b.enforced
       AND (b.expires_at IS NULL OR b.expires_at > now()));
$$;
REVOKE ALL ON FUNCTION public.is_account_suspended() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_account_suspended() TO authenticated, service_role;

CREATE FUNCTION public.get_my_suspension()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT jsonb_build_object(
           'reason_code', COALESCE(b.reason_code, 'other'),
           'message', b.player_message,
           'ends_at', b.expires_at)
    FROM public.player_ban b
   WHERE b.player_id = auth.uid() AND b.is_active AND b.enforced
     AND (b.expires_at IS NULL OR b.expires_at > now());
$$;
REVOKE ALL ON FUNCTION public.get_my_suspension() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_suspension() TO authenticated, service_role;

-- Runs before every API request, so it stays one probe of a tiny partial index.
CREATE FUNCTION public.refuse_suspended_accounts()
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.player_ban b
     WHERE b.player_id = v_uid AND b.is_active AND b.enforced
       AND (b.expires_at IS NULL OR b.expires_at > now())
  ) THEN
    RETURN;
  END IF;

  -- The app still has to be able to show the reason.
  IF current_setting('request.path', true) = '/rpc/get_my_suspension' THEN
    RETURN;
  END IF;

  RAISE SQLSTATE 'PGRST' USING
    MESSAGE = json_build_object(
      'code', 'ACCOUNT_SUSPENDED',
      'message', 'ACCOUNT_SUSPENDED',
      'details', NULL, 'hint', NULL)::text,
    DETAIL = json_build_object('status', 403, 'headers', json_build_object())::text;
END;
$$;
REVOKE ALL ON FUNCTION public.refuse_suspended_accounts() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.refuse_suspended_accounts() TO anon, authenticated, service_role;

ALTER ROLE authenticator SET pgrst.db_pre_request = 'public.refuse_suspended_accounts';
NOTIFY pgrst, 'reload config';

-- Storage and Realtime do not go through PostgREST.
CREATE POLICY suspended_accounts_no_realtime_messages ON public.message
  AS RESTRICTIVE FOR SELECT TO authenticated
  USING (NOT (SELECT public.is_account_suspended()));
CREATE POLICY suspended_accounts_no_upload ON storage.objects
  AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (NOT (SELECT public.is_account_suspended()));
CREATE POLICY suspended_accounts_no_file_update ON storage.objects
  AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (NOT (SELECT public.is_account_suspended()));
CREATE POLICY suspended_accounts_no_file_delete ON storage.objects
  AS RESTRICTIVE FOR DELETE TO authenticated
  USING (NOT (SELECT public.is_account_suspended()));

-- ---------------------------------------------------------------------------
-- A player could set their own account_status back to 'active'.
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.guard_profile_account_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF current_user IN ('service_role', 'postgres', 'supabase_admin') THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.account_status := 'active';
  ELSE
    NEW.account_status := OLD.account_status;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER guard_profile_account_status
  BEFORE INSERT OR UPDATE OF account_status ON public.profile
  FOR EACH ROW EXECUTE FUNCTION public.guard_profile_account_status();

-- ---------------------------------------------------------------------------
-- Upcoming quick games
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.upcoming_quick_games(p_player_id uuid)
RETURNS TABLE (match_id uuid, is_host boolean, participant_status public.match_participant_status_enum)
LANGUAGE sql
STABLE
SET search_path TO ''
AS $$
  SELECT m.id, m.created_by = p_player_id, mp.status
    FROM public.match m
    LEFT JOIN public.match_participant mp ON mp.match_id = m.id AND mp.player_id = p_player_id
   WHERE (m.created_by = p_player_id OR mp.status IN ('joined', 'pending', 'requested', 'waitlisted'))
     AND m.match_date >= current_date - 1
     AND m.cancelled_at IS NULL
     AND ((m.match_date + m.start_time) AT TIME ZONE COALESCE(NULLIF(m.timezone, ''), 'UTC')) > now()
     AND NOT EXISTS (SELECT 1 FROM public.tournament_matches tm WHERE tm.match_id = m.id)
     AND NOT EXISTS (SELECT 1 FROM public.session_matches sm WHERE sm.match_id = m.id)
     AND NOT EXISTS (SELECT 1 FROM public.lt_pairing_booking pb WHERE pb.match_id = m.id);
$$;

CREATE FUNCTION private.clear_upcoming_quick_games(
  p_player_id uuid, OUT cancelled integer, OUT left_games integer)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  g        record;
  m        record;
  r        record;
  v_name   text;
  v_spots  integer;
  v_fr     boolean;
  v_date   text;
  v_place  text;
  v_payload jsonb;
BEGIN
  cancelled := 0;
  left_games := 0;
  SELECT COALESCE(NULLIF(first_name, ''), NULLIF(display_name, '')) INTO v_name
    FROM public.profile WHERE id = p_player_id;

  UPDATE public.match_recurrence SET stopped_at = now(), updated_at = now()
   WHERE created_by = p_player_id AND stopped_at IS NULL;

  FOR g IN SELECT * FROM private.upcoming_quick_games(p_player_id) ORDER BY match_id LOOP
    SELECT mt.id, mt.match_date, mt.start_time, mt.format, mt.created_by,
           COALESCE(s.name, 'Rallia') AS sport_name,
           COALESCE(f.name, mt.location_name) AS place
      INTO m
      FROM public.match mt
      LEFT JOIN public.sport s ON s.id = mt.sport_id
      LEFT JOIN public.facility f ON f.id = mt.facility_id
     WHERE mt.id = g.match_id;

    IF g.is_host THEN
      UPDATE public.match SET cancelled_at = now() WHERE id = m.id AND cancelled_at IS NULL;
      CONTINUE WHEN NOT FOUND;
      cancelled := cancelled + 1;
    ELSE
      UPDATE public.match_participant
         SET status = CASE g.participant_status
                        WHEN 'pending' THEN 'declined'
                        WHEN 'requested' THEN 'cancelled'
                        ELSE 'left' END::public.match_participant_status_enum,
             updated_at = now()
       WHERE match_id = m.id AND player_id = p_player_id;
      -- Nobody was counting on a request, an invitation or a waitlist spot.
      CONTINUE WHEN g.participant_status <> 'joined';
      left_games := left_games + 1;
    END IF;

    SELECT CASE WHEN m.format = 'doubles' THEN 4 ELSE 2 END - count(*) INTO v_spots
      FROM public.match_participant WHERE match_id = m.id AND status = 'joined';

    FOR r IN
      SELECT player_id FROM public.match_participant
       WHERE match_id = m.id AND status = 'joined' AND player_id <> p_player_id
    LOOP
      v_fr := public.lt_user_is_fr(r.player_id);
      v_date := CASE WHEN v_fr THEN to_char(m.match_date, 'DD/MM') ELSE to_char(m.match_date, 'FMMon FMDD') END;
      v_place := CASE WHEN m.place IS NULL THEN '' WHEN v_fr THEN ' à ' || m.place ELSE ' at ' || m.place END;
      v_payload := jsonb_build_object(
        'matchId', m.id, 'matchDate', to_char(m.match_date, 'YYYY-MM-DD'),
        'startTime', to_char(m.start_time, 'HH24:MI'), 'sportName', m.sport_name,
        'locationName', m.place, 'playerName', v_name, 'spotsLeft', v_spots);

      INSERT INTO public.notification (user_id, type, target_id, title, body, payload, priority)
      SELECT r.player_id,
             CASE WHEN g.is_host THEN 'match_cancelled' ELSE 'player_left' END::public.notification_type_enum,
             m.id,
             CASE
               WHEN g.is_host AND v_fr THEN 'Ta partie de ' || lower(m.sport_name) || ' a été annulée'
               WHEN g.is_host THEN 'Your ' || lower(m.sport_name) || ' game was cancelled'
               WHEN v_fr THEN COALESCE(v_name, 'Un joueur') || ' a quitté ta partie'
               ELSE COALESCE(v_name, 'A player') || ' left your game' END,
             CASE
               WHEN g.is_host AND v_fr THEN 'La partie de ' || lower(m.sport_name) || ' du ' || v_date || v_place
                 || ' a été annulée. Trouve-toi une autre partie près de chez toi.'
               WHEN g.is_host THEN 'The ' || lower(m.sport_name) || ' game on ' || v_date || v_place
                 || ' was cancelled. Tap to find another game near you.'
               WHEN v_fr THEN 'Ta partie de ' || lower(m.sport_name) || ' du ' || v_date || v_place
                 || ' a maintenant une place libre. Invite un ami?'
               ELSE 'Your ' || lower(m.sport_name) || ' game on ' || v_date || v_place
                 || ' now has an open spot. Invite a friend?' END,
             v_payload,
             CASE WHEN g.is_host THEN 'urgent' ELSE 'high' END::public.notification_priority_enum;
    END LOOP;
  END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- Starting and ending a suspension
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.player_ban_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF NEW.is_active AND NEW.enforced
     AND EXISTS (SELECT 1 FROM public.admin a WHERE a.id = NEW.player_id) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'ADMIN_CANNOT_BE_SUSPENDED',
      HINT = 'Remove the admin role first.';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER player_ban_guard
  BEFORE INSERT OR UPDATE OF is_active, enforced, player_id ON public.player_ban
  FOR EACH ROW EXECUTE FUNCTION public.player_ban_guard();

CREATE FUNCTION public.player_ban_apply()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_was    boolean := TG_OP = 'UPDATE' AND OLD.is_active AND OLD.enforced;
  v_is     boolean := NEW.is_active AND NEW.enforced;
  v_sports uuid[];
  v_games  record;
  v_fr     boolean;
  v_until  text;
  v_reason text;
  v_message text := regexp_replace(NULLIF(btrim(NEW.player_message), ''), '([^.!?])$', '\1.');
BEGIN
  IF v_is AND (NOT v_was OR NEW.expires_at IS DISTINCT FROM OLD.expires_at) THEN
    UPDATE auth.users
       SET banned_until = COALESCE(NEW.expires_at, now() + interval '100 years'), updated_at = now()
     WHERE id = NEW.player_id;
  END IF;

  IF v_is AND NOT v_was THEN
    UPDATE public.profile SET account_status = 'suspended', is_active = false
     WHERE id = NEW.player_id AND account_status IS DISTINCT FROM 'deleted';
    UPDATE public.player SET expo_push_token = NULL WHERE id = NEW.player_id;

    WITH hidden AS (
      UPDATE public.player_sport SET is_active = false
       WHERE player_id = NEW.player_id AND is_active IS DISTINCT FROM false
      RETURNING sport_id)
    SELECT COALESCE(array_agg(sport_id), '{}') INTO v_sports FROM hidden;

    SELECT * INTO v_games FROM private.clear_upcoming_quick_games(NEW.player_id);

    UPDATE public.player_ban
       SET hidden_sport_ids = v_sports, games_cancelled = v_games.cancelled, games_left = v_games.left_games
     WHERE id = NEW.id;

    -- E-mail only: it expires from the in-app list, which they cannot open anyway.
    v_fr := public.lt_user_is_fr(NEW.player_id);
    v_until := to_char(NEW.expires_at AT TIME ZONE COALESCE(
      (SELECT NULLIF(p.timezone, '') FROM public.player p WHERE p.id = NEW.player_id), 'America/Toronto'), 'YYYY-MM-DD HH24:MI');
    v_reason := public.suspension_reason_label(COALESCE(NEW.reason_code, 'other'), v_fr);
    INSERT INTO public.notification (user_id, type, target_id, title, body, payload, priority, expires_at)
    VALUES (
      NEW.player_id, 'account_suspended', NEW.id,
      CASE WHEN v_fr THEN 'Ton compte Rallia est suspendu' ELSE 'Your Rallia account is suspended' END,
      CASE WHEN v_fr THEN
        'Raison : ' || v_reason || '. '
        || COALESCE(v_message || ' ', '')
        || COALESCE('Ton accès revient le ' || v_until || '. ', '')
        || CASE WHEN v_games.cancelled + v_games.left_games > 0
             THEN 'Tu as été retiré de tes parties à venir. ' ELSE '' END
        || 'Si tu penses que c''est une erreur, écris-nous à contact@rallia.ca.'
      ELSE
        'Reason: ' || v_reason || '. '
        || COALESCE(v_message || ' ', '')
        || COALESCE('Your access comes back on ' || v_until || '. ', '')
        || CASE WHEN v_games.cancelled + v_games.left_games > 0
             THEN 'You were taken out of your upcoming games. ' ELSE '' END
        || 'If you think this is a mistake, write to us at contact@rallia.ca.'
      END,
      jsonb_build_object('reasonCode', COALESCE(NEW.reason_code, 'other'), 'endsAt', NEW.expires_at),
      'high', now() + interval '1 hour');

  ELSIF v_was AND NOT v_is THEN
    UPDATE public.profile SET account_status = 'active', is_active = true
     WHERE id = NEW.player_id AND account_status = 'suspended';
    IF FOUND THEN
      UPDATE auth.users SET banned_until = NULL, updated_at = now() WHERE id = NEW.player_id;
      UPDATE public.player_sport SET is_active = true
       WHERE player_id = NEW.player_id AND sport_id = ANY (NEW.hidden_sport_ids);
    END IF;
  END IF;

  RETURN NULL;
END;
$$;
CREATE TRIGGER player_ban_apply
  AFTER INSERT OR UPDATE OF is_active, enforced, expires_at ON public.player_ban
  FOR EACH ROW EXECUTE FUNCTION public.player_ban_apply();

CREATE FUNCTION public.suspension_reason_label(p_code text, p_fr boolean)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO ''
AS $$
  SELECT CASE p_code
    WHEN 'harassment'            THEN CASE WHEN p_fr THEN 'harcèlement ou propos blessants' ELSE 'harassment or abusive language' END
    WHEN 'cheating'              THEN CASE WHEN p_fr THEN 'tricherie' ELSE 'cheating' END
    WHEN 'inappropriate_content' THEN CASE WHEN p_fr THEN 'contenu inapproprié' ELSE 'inappropriate content' END
    WHEN 'spam'                  THEN CASE WHEN p_fr THEN 'messages indésirables' ELSE 'spam' END
    WHEN 'impersonation'         THEN CASE WHEN p_fr THEN 'usurpation d''identité' ELSE 'impersonation' END
    WHEN 'no_show'               THEN CASE WHEN p_fr THEN 'absences répétées à des parties' ELSE 'repeated no-shows' END
    WHEN 'unsportsmanlike'       THEN CASE WHEN p_fr THEN 'comportement antisportif' ELSE 'unsportsmanlike conduct' END
    ELSE CASE WHEN p_fr THEN 'non-respect des règles de Rallia' ELSE 'not following Rallia''s rules' END
  END;
$$;
REVOKE ALL ON FUNCTION public.suspension_reason_label(text, boolean) FROM PUBLIC, anon, authenticated;

-- Access itself comes back at expires_at on its own; this restores the listing.
CREATE FUNCTION public.lift_expired_suspensions()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_count integer;
BEGIN
  UPDATE public.player_ban
     SET is_active = false, lifted_at = expires_at, lift_reason = 'expired'
   WHERE is_active AND enforced AND expires_at <= now();
  GET DIAGNOSTICS v_count = ROW_COUNT;
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.lift_expired_suspensions() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.lift_expired_suspensions() TO service_role;
SELECT cron.schedule('lift-expired-suspensions', '*/5 * * * *', 'SELECT public.lift_expired_suspensions();');

-- Every other e-mail goes through send-notification, which checks the status itself.
CREATE OR REPLACE FUNCTION public.get_morning_digest_eligible_users(p_local_hour integer DEFAULT NULL)
RETURNS TABLE (
  user_id                UUID,
  email                  TEXT,
  first_name             TEXT,
  preferred_locale       TEXT,
  lat                    DOUBLE PRECISION,
  lng                    DOUBLE PRECISION,
  max_travel_distance_km INT,
  sport_id               UUID,
  sport_name             TEXT,
  timezone               TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions, pg_catalog
AS $$
  SELECT
    p.id                                                      AS user_id,
    p.email,
    p.first_name,
    COALESCE(p.preferred_locale, 'en-US')                    AS preferred_locale,
    extensions.ST_Y(pl.location::extensions.geometry)        AS lat,
    extensions.ST_X(pl.location::extensions.geometry)        AS lng,
    COALESCE(pl.max_travel_distance, 25)                     AS max_travel_distance_km,
    ps.sport_id,
    s.name                                                   AS sport_name,
    z.tz                                                     AS timezone
  FROM profile p
  JOIN player pl       ON pl.id      = p.id
  JOIN player_sport ps ON ps.player_id = p.id
  JOIN sport s         ON s.id        = ps.sport_id
  CROSS JOIN LATERAL (
    SELECT public.resolve_timezone(pl.timezone, pl.market_id) AS tz
  ) z
  LEFT JOIN notification_preference np
    ON  np.user_id           = p.id
    AND np.notification_type = 'morning_digest'
    AND np.channel           = 'email'
  WHERE p.onboarding_completed = TRUE
    AND p.email IS NOT NULL
    AND p.account_status IS DISTINCT FROM 'suspended'
    AND pl.location IS NOT NULL
    AND (np.id IS NULL OR np.enabled = TRUE)
    AND (
      p.last_morning_digest_sent_at IS NULL
      OR (p.last_morning_digest_sent_at AT TIME ZONE z.tz)::date < (now() AT TIME ZONE z.tz)::date
    )
    AND (
      p_local_hour IS NULL
      OR EXTRACT(hour FROM now() AT TIME ZONE z.tz)::int = p_local_hour
    )
$$;

-- ---------------------------------------------------------------------------
-- Admin actions
-- ---------------------------------------------------------------------------
CREATE FUNCTION private.assert_moderator()
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.admin a
                  WHERE a.id = auth.uid() AND a.role IN ('super_admin', 'moderator')) THEN
    RAISE EXCEPTION 'Moderator access required' USING ERRCODE = '42501';
  END IF;
END;
$$;

CREATE FUNCTION public.admin_preview_suspension(p_player_ids uuid[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  PERFORM private.assert_moderator();
  RETURN (
    SELECT jsonb_build_object(
      'games_to_cancel', (SELECT count(*) FROM unnest(p_player_ids) p, private.upcoming_quick_games(p) g WHERE g.is_host),
      'games_to_leave',  (SELECT count(*) FROM unnest(p_player_ids) p, private.upcoming_quick_games(p) g
                           WHERE NOT g.is_host AND g.participant_status = 'joined'),
      'tournaments', COALESCE((
        SELECT jsonb_agg(DISTINCT t.name) FROM public.tournaments t
         WHERE t.status NOT IN ('completed', 'cancelled', 'archived')
           AND (t.organizer_id = ANY (p_player_ids) OR EXISTS (
             SELECT 1 FROM public.tournament_registrations tr
              WHERE tr.tournament_id = t.id AND tr.withdrawn_at IS NULL
                AND (tr.user_id = ANY (p_player_ids) OR tr.partner_user_id = ANY (p_player_ids))))), '[]'::jsonb),
      'leagues', COALESCE((
        SELECT jsonb_agg(DISTINCT l.name) FROM public.leagues l
         WHERE l.status <> 'closed'
           AND (l.organizer_id = ANY (p_player_ids) OR EXISTS (
             SELECT 1 FROM public.league_members lm
              WHERE lm.league_id = l.id AND lm.left_at IS NULL AND lm.user_id = ANY (p_player_ids)))), '[]'::jsonb),
      'admins', (SELECT count(*) FROM public.admin a WHERE a.id = ANY (p_player_ids))));
END;
$$;
REVOKE ALL ON FUNCTION public.admin_preview_suspension(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_preview_suspension(uuid[]) TO authenticated;

CREATE FUNCTION public.admin_suspend_players(
  p_player_ids     uuid[],
  p_reason_code    text,
  p_player_message text DEFAULT NULL,
  p_ends_at        timestamptz DEFAULT NULL,
  p_internal_note  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_player uuid;
  v_ban    public.player_ban;
  v_out    jsonb := '[]'::jsonb;
BEGIN
  PERFORM private.assert_moderator();
  IF p_ends_at IS NOT NULL AND p_ends_at <= now() THEN
    RAISE EXCEPTION 'SUSPENSION_END_IN_PAST' USING ERRCODE = '22023';
  END IF;
  IF COALESCE(array_length(p_player_ids, 1), 0) NOT BETWEEN 1 AND 50 THEN
    RAISE EXCEPTION 'BETWEEN_1_AND_50_PLAYERS' USING ERRCODE = '22023';
  END IF;

  FOR v_player IN SELECT DISTINCT unnest(p_player_ids) LOOP
    BEGIN
      INSERT INTO public.player_ban
        (player_id, banned_by_admin_id, reason, reason_code, player_message, ban_type, expires_at, enforced)
      VALUES
        (v_player, auth.uid(), COALESCE(NULLIF(btrim(p_internal_note), ''), p_reason_code), p_reason_code,
         NULLIF(btrim(p_player_message), ''),
         CASE WHEN p_ends_at IS NULL THEN 'permanent' ELSE 'temporary' END::public.ban_type_enum, p_ends_at, true)
      RETURNING * INTO v_ban;
      SELECT * INTO v_ban FROM public.player_ban WHERE id = v_ban.id;

      PERFORM public.log_admin_action(
        p_admin_id => auth.uid(),
        p_action_type => 'ban'::public.admin_action_type_enum,
        p_entity_type => 'player'::public.admin_entity_type_enum,
        p_entity_id => v_player,
        p_new_data => jsonb_build_object('ban_id', v_ban.id, 'reason_code', p_reason_code, 'ends_at', p_ends_at,
                                         'games_cancelled', v_ban.games_cancelled, 'games_left', v_ban.games_left));

      v_out := v_out || jsonb_build_object('player_id', v_player, 'ok', true, 'ban_id', v_ban.id,
        'games_cancelled', v_ban.games_cancelled, 'games_left', v_ban.games_left);
    EXCEPTION
      WHEN unique_violation THEN
        v_out := v_out || jsonb_build_object('player_id', v_player, 'ok', false, 'error', 'ALREADY_SUSPENDED');
      WHEN foreign_key_violation THEN
        v_out := v_out || jsonb_build_object('player_id', v_player, 'ok', false, 'error', 'NOT_A_PLAYER');
      WHEN insufficient_privilege THEN
        IF SQLERRM <> 'ADMIN_CANNOT_BE_SUSPENDED' THEN RAISE; END IF;
        v_out := v_out || jsonb_build_object('player_id', v_player, 'ok', false, 'error', 'ADMIN_CANNOT_BE_SUSPENDED');
    END;
  END LOOP;
  RETURN v_out;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_suspend_players(uuid[], text, text, timestamptz, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_suspend_players(uuid[], text, text, timestamptz, text) TO authenticated;

CREATE FUNCTION public.admin_lift_suspensions(p_player_ids uuid[], p_reason text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_player uuid;
  v_count  integer := 0;
BEGIN
  PERFORM private.assert_moderator();
  FOR v_player IN SELECT DISTINCT unnest(p_player_ids) LOOP
    UPDATE public.player_ban
       SET is_active = false, lifted_at = now(), lifted_by_admin_id = auth.uid(), lift_reason = p_reason
     WHERE player_id = v_player AND is_active;
    -- Suspended before suspensions were enforced: only the status to put back.
    UPDATE public.profile SET account_status = 'active', is_active = true
     WHERE id = v_player AND account_status = 'suspended';
    PERFORM public.log_admin_action(
      p_admin_id => auth.uid(),
      p_action_type => 'unban'::public.admin_action_type_enum,
      p_entity_type => 'player'::public.admin_entity_type_enum,
      p_entity_id => v_player,
      p_new_data => jsonb_build_object('reason', p_reason));
    v_count := v_count + 1;
  END LOOP;
  RETURN v_count;
END;
$$;
REVOKE ALL ON FUNCTION public.admin_lift_suspensions(uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_lift_suspensions(uuid[], text) TO authenticated;
