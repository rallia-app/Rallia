-- Leaving a league or a season, or being put out of one: the yes given to
-- coming weeks goes away, a removed player's paid entry is refunded, and a free
-- season can be left before the first yes.

-- >>> coming weeks >>>
CREATE OR REPLACE FUNCTION private.lt_drop_coming_weeks(p_season_ids uuid[], p_user_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_name text;
    v_rows jsonb;
BEGIN
    -- A week they already played in keeps its record.
    UPDATE session_presence sp
       SET status            = 'declined',
           waitlist_position = NULL,
           responded_at      = now(),
           version           = sp.version + 1,
           updated_at        = now()
      FROM sessions s
     WHERE s.id = sp.session_id
       AND s.season_id = ANY (p_season_ids)
       AND s.status = 'published'
       AND sp.user_id = p_user_id
       AND sp.status IN ('confirmed', 'waitlisted', 'pending')
       AND NOT EXISTS (
             SELECT 1 FROM session_matches m
              WHERE m.session_id = s.id
                AND m.status NOT IN ('pending', 'cancelled')
                AND p_user_id = ANY (m.team_a_user_ids || m.team_b_user_ids));

    -- Already on a sheet: the organizer picks a replacement, so the game stays.
    SELECT nullif(trim(first_name), '') INTO v_name FROM profile WHERE id = p_user_id;

    WITH games AS (
        SELECT s.*, se.league_id, l.organizer_id,
               m.team_a_user_ids || m.team_b_user_ids AS players
          FROM session_matches m
          JOIN sessions s ON s.id = m.session_id
          JOIN seasons  se ON se.id = s.season_id
          JOIN leagues  l ON l.id = se.league_id
         WHERE s.season_id = ANY (p_season_ids)
           AND s.status = 'published'
           AND m.status = 'pending'
           AND m.is_drill = false
           AND p_user_id = ANY (m.team_a_user_ids || m.team_b_user_ids)
    ), told AS (
        SELECT g.id, g.organizer_id AS user_id, true AS runs_it FROM games g
        UNION
        SELECT g.id, lm.user_id, true
          FROM games g JOIN league_members lm
            ON lm.league_id = g.league_id AND lm.role = 'co_organizer' AND lm.status = 'active'
        UNION
        SELECT g.id, u, false FROM games g, unnest(g.players) u WHERE g.sheet_published_at IS NOT NULL
    ), once AS (
        SELECT t.id, t.user_id, bool_or(t.runs_it) AS runs_it
          FROM told t
         WHERE t.user_id <> p_user_id
           AND NOT EXISTS (
                 SELECT 1 FROM notification n
                  WHERE n.user_id = t.user_id AND n.target_id = t.id
                    AND n.payload ->> 'leftUserId' = p_user_id::text)
         GROUP BY t.id, t.user_id
    )
    SELECT jsonb_agg(jsonb_build_object(
        'user_id', o.user_id,
        'type', 'session_published',
        'target_id', s.id,
        'title', CASE WHEN f.fr THEN 'Changement pour ' || s.name ELSE 'Change to ' || s.name END,
        'body', CASE
            WHEN o.runs_it AND f.fr THEN coalesce(v_name, 'Une personne') || ' ne jouera pas, mais une partie est déjà prévue. Choisis qui prend la place ou refais les parties.'
            WHEN o.runs_it THEN coalesce(v_name, 'A player') || ' won''t play, but a game is already planned. Pick a replacement or redo the games.'
            WHEN f.fr THEN coalesce(v_name, 'Une personne') || ' ne jouera pas ta partie prévue. L''organisateur peut choisir qui prend la place.'
            ELSE coalesce(v_name, 'A player') || ' won''t play your planned game. The organizer can pick a replacement.'
        END,
        'payload', jsonb_build_object(
            'entityKind', 'session', 'leagueId', se.league_id, 'seasonId', s.season_id,
            'sessionId', s.id, 'sessionName', s.name, 'scheduledAt', s.scheduled_at,
            'venueName', s.venue_name, 'leftUserId', p_user_id),
        'priority', 'high'))
      INTO v_rows
      FROM once o
      JOIN sessions s ON s.id = o.id
      JOIN seasons se ON se.id = s.season_id
      CROSS JOIN LATERAL (SELECT public.lt_user_is_fr(o.user_id) AS fr) f;

    IF v_rows IS NOT NULL THEN
        PERFORM insert_notifications(v_rows);
    END IF;
END;
$function$;
REVOKE ALL ON FUNCTION private.lt_drop_coming_weeks(uuid[], uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.tg_season_member_left()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' OR OLD.status IN ('enrolled', 'pending') THEN
        PERFORM private.lt_drop_coming_weeks(ARRAY[NEW.season_id], NEW.user_id);
    END IF;
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.tg_season_member_left() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tg_season_member_left ON public.season_members;
CREATE TRIGGER tg_season_member_left
    AFTER INSERT OR UPDATE OF status ON public.season_members
    FOR EACH ROW WHEN (NEW.status IN ('withdrawn', 'disqualified'))
    EXECUTE FUNCTION public.tg_season_member_left();

CREATE OR REPLACE FUNCTION public.tg_league_member_left()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM private.lt_drop_coming_weeks(
        ARRAY(SELECT id FROM seasons WHERE league_id = NEW.league_id AND status = 'open'),
        NEW.user_id);
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.tg_league_member_left() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tg_league_member_left ON public.league_members;
CREATE TRIGGER tg_league_member_left
    AFTER UPDATE OF status ON public.league_members
    FOR EACH ROW WHEN (OLD.status = 'active' AND NEW.status IN ('inactive', 'suspended'))
    EXECUTE FUNCTION public.tg_league_member_left();
-- <<< coming weeks <<<

CREATE OR REPLACE FUNCTION public.league_remove_member(p_member_id uuid, p_version_was integer)
 RETURNS league_members
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id uuid := auth.uid();
    v_member    league_members;
    v_league    leagues;
    v_row       league_members;
    v_paid      uuid;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_member FROM league_members WHERE id = p_member_id FOR UPDATE;
    IF v_member.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MEMBER_NOT_FOUND';
    END IF;

    IF NOT (public.is_league_organizer(v_member.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    SELECT * INTO v_league FROM leagues WHERE id = v_member.league_id;
    IF v_member.user_id = v_league.organizer_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CANNOT_REMOVE_ORGANIZER';
    END IF;
    IF v_member.user_id = v_caller_id THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'CANNOT_REMOVE_SELF';
    END IF;

    IF v_member.status NOT IN ('active', 'pending', 'suspended') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_REMOVABLE';
    END IF;
    IF v_member.version <> p_version_was THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
    END IF;

    UPDATE league_members
       SET status     = 'inactive',
           left_at    = now(),
           version    = version + 1,
           updated_at = now()
     WHERE id = v_member.id
    RETURNING * INTO v_row;

    -- Removing a queued player also removes them from the queue.
    DELETE FROM league_member_waitlist
     WHERE league_id = v_member.league_id AND user_id = v_member.user_id
       AND promoted_at IS NULL;

    -- They paid an open season: out of it too, which the refund job picks up.
    WITH gone AS (
        UPDATE season_members sm
           SET status       = 'disqualified',
               withdrawn_at = now(),
               version      = sm.version + 1,
               updated_at   = now()
          FROM seasons s
         WHERE s.id = sm.season_id
           AND s.league_id = v_member.league_id
           AND s.status = 'open'
           AND sm.user_id = v_member.user_id
           AND sm.status = 'enrolled'
           AND EXISTS (SELECT 1 FROM lt_registration_payment p
                        WHERE p.season_user_id = sm.id AND p.status = 'succeeded')
        RETURNING sm.season_id
    )
    SELECT season_id INTO v_paid FROM gone LIMIT 1;

    -- Payment sheet still open: no place left, a late payment is refunded whole.
    UPDATE season_members sm
       SET status = 'withdrawn', withdrawn_at = now(), version = sm.version + 1, updated_at = now()
      FROM seasons s
     WHERE s.id = sm.season_id AND s.league_id = v_member.league_id
       AND sm.user_id = v_member.user_id AND sm.status = 'payment_pending';

    IF v_paid IS NOT NULL THEN
        PERFORM insert_notifications(jsonb_build_array(jsonb_build_object(
            'user_id', v_member.user_id,
            'type', 'league_member_rejected',
            'target_id', v_member.league_id,
            'title', CASE WHEN public.lt_user_is_fr(v_member.user_id)
                          THEN 'Tu ne fais plus partie de la ligue' ELSE 'You''re no longer in the league' END,
            'body', CASE WHEN public.lt_user_is_fr(v_member.user_id)
                         THEN 'L''organisateur t''a retiré de ' || v_league.name || '. Ton inscription à la saison te sera remboursée.'
                         ELSE 'The organizer removed you from ' || v_league.name || '. Your season entry will be refunded.' END,
            'payload', jsonb_build_object('entityKind', 'league', 'leagueId', v_member.league_id, 'seasonId', v_paid),
            'priority', 'high')));
    END IF;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', v_row.id, 'remove_member', v_caller_id,
            jsonb_build_object('league_id', v_member.league_id, 'user_id', v_member.user_id,
                               'prev_status', v_member.status, 'refunded_season_id', v_paid));

    RETURN v_row;
END;
$function$

;
CREATE OR REPLACE FUNCTION public.season_withdraw(p_season_id uuid)
 RETURNS season_members
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_caller_id uuid := auth.uid();
    v_season    seasons;
    v_existing  season_members;
    v_row       season_members;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_season FROM seasons WHERE id = p_season_id;
    IF v_season.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_FOUND';
    END IF;

    IF v_season.status <> 'open' THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'SEASON_NOT_OPEN';
    END IF;

    SELECT * INTO v_existing
      FROM season_members
     WHERE season_id = p_season_id AND user_id = v_caller_id
     FOR UPDATE;

    -- A free season holds every member without a row, so leaving writes one.
    IF v_existing.id IS NULL AND v_season.entry_fee_cents = 0
       AND public.is_active_league_member(v_season.league_id) THEN
        INSERT INTO season_members (season_id, user_id, status, withdrawn_at)
        VALUES (p_season_id, v_caller_id, 'withdrawn', now())
        ON CONFLICT (season_id, user_id) DO NOTHING
        RETURNING * INTO v_row;
        IF v_row.id IS NULL THEN
            RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
        END IF;
        INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
        VALUES ('membership', v_row.id, 'withdraw', v_caller_id,
                jsonb_build_object('season_id', p_season_id, 'league_id', v_season.league_id,
                                   'prev_status', NULL));
        RETURN v_row;
    END IF;

    IF v_existing.id IS NULL OR v_existing.status NOT IN ('enrolled', 'pending') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ENROLLED';
    END IF;

    -- Live money on this enrolment: season_request_refund is the only exit.
    IF EXISTS (
        SELECT 1 FROM lt_registration_payment
         WHERE season_user_id = v_existing.id
           AND status = 'succeeded'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'REFUND_REQUIRED';
    END IF;

    UPDATE season_members
       SET status       = 'withdrawn',
           withdrawn_at = now(),
           version      = version + 1,
           updated_at   = now()
     WHERE id = v_existing.id
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', v_row.id, 'withdraw', v_caller_id,
            jsonb_build_object('season_id', p_season_id, 'league_id', v_season.league_id,
                               'prev_status', v_existing.status));

    RETURN v_row;
END;
$function$

;
