-- Demo accounts (organizer demo kit, App Store review login) are excluded
-- from every count, ranking, invite list and broadcast audience.

ALTER TABLE public.profile
  ADD COLUMN IF NOT EXISTS is_demo boolean NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS profile_is_demo_idx
  ON public.profile (id) WHERE is_demo;

CREATE OR REPLACE FUNCTION public.guard_profile_is_demo()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if current_user in ('service_role', 'postgres', 'supabase_admin') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.is_demo := false;
  else
    new.is_demo := old.is_demo;
  end if;
  return new;
end;
$function$;

DROP TRIGGER IF EXISTS guard_profile_is_demo ON public.profile;
CREATE TRIGGER guard_profile_is_demo
  BEFORE INSERT OR UPDATE OF is_demo ON public.profile
  FOR EACH ROW EXECUTE FUNCTION public.guard_profile_is_demo();

UPDATE public.profile
   SET is_demo = true
 WHERE (email LIKE '%@rallia.invalid' OR email = 'demo@rallia.ca')
   AND NOT is_demo;

CREATE OR REPLACE FUNCTION public.milestone_1000_reached()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$ select count(*) >= 1000 from public.profile where not is_demo $function$;

CREATE OR REPLACE FUNCTION public.enroll_player_in_global_announcement()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF EXISTS (SELECT 1 FROM public.profile d WHERE d.id = NEW.id AND d.is_demo) THEN
    RETURN NEW;
  END IF;
  INSERT INTO public.conversation_participant (conversation_id, player_id)
  VALUES ('a11a0002-0000-4000-8000-000000000001', NEW.id)
  ON CONFLICT (conversation_id, player_id) DO NOTHING;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_broadcast_recipients(p_sport_ids uuid[] DEFAULT NULL::uuid[], p_locales text[] DEFAULT NULL::text[], p_city text DEFAULT NULL::text, p_province text DEFAULT NULL::text, p_country text DEFAULT NULL::text, p_active_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_inactive_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_joined_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_joined_before timestamp with time zone DEFAULT NULL::timestamp with time zone, p_subscription text DEFAULT NULL::text, p_genders text[] DEFAULT NULL::text[], p_min_age integer DEFAULT NULL::integer, p_max_age integer DEFAULT NULL::integer)
 RETURNS TABLE(user_id uuid, email text, first_name text, preferred_locale text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY

  SELECT
    p.id                                        AS user_id,
    p.email,
    p.first_name,
    COALESCE(p.preferred_locale::text, 'en-US') AS preferred_locale
  FROM public.profile p
  LEFT JOIN public.player pl ON pl.id = p.id
  WHERE p.onboarding_completed = TRUE
    AND p.email IS NOT NULL
    AND p.email_status = 'ok'
    AND NOT p.is_demo
    AND (p.account_status IS NULL OR p.account_status = 'active')
    -- Locale (multi)
    AND (p_locales IS NULL OR p.preferred_locale::text = ANY(p_locales))
    -- Location
    AND (p_city IS NULL OR pl.city ILIKE p_city)
    AND (p_province IS NULL OR pl.province ILIKE p_province)
    AND (p_country IS NULL OR pl.country ILIKE p_country)
    -- Activity window
    AND (p_active_since IS NULL OR p.last_active_at >= p_active_since)
    AND (p_inactive_before IS NULL OR p.last_active_at < p_inactive_before)
    -- Signup window
    AND (p_joined_since IS NULL OR p.created_at >= p_joined_since)
    AND (p_joined_before IS NULL OR p.created_at < p_joined_before)
    -- Demographics
    AND (p_genders IS NULL OR pl.gender::text = ANY(p_genders))
    AND (
      p_min_age IS NULL
      OR (p.birth_date IS NOT NULL
          AND p.birth_date <= (CURRENT_DATE - make_interval(years => p_min_age)))
    )
    AND (
      p_max_age IS NULL
      OR (p.birth_date IS NOT NULL
          AND p.birth_date > (CURRENT_DATE - make_interval(years => p_max_age + 1)))
    )
    -- Sport (multi, OR)
    AND (
      p_sport_ids IS NULL OR EXISTS (
        SELECT 1 FROM public.player_sport ps
        WHERE ps.player_id = p.id AND ps.sport_id = ANY(p_sport_ids)
      )
    )
    -- Subscription state
    AND (
      p_subscription IS NULL
      OR (p_subscription = 'subscribers' AND EXISTS (
            SELECT 1 FROM public.player_subscription sub
            WHERE sub.player_id = p.id AND sub.status = 'active'))
      OR (p_subscription = 'non_subscribers' AND NOT EXISTS (
            SELECT 1 FROM public.player_subscription sub
            WHERE sub.player_id = p.id AND sub.status = 'active'))
    )
    -- Consent
    AND NOT EXISTS (
      SELECT 1 FROM public.notification_preference np
      WHERE np.user_id           = p.id
        AND np.notification_type = 'admin_broadcast'
        AND np.channel           = 'email'
        AND np.enabled           = FALSE
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sport_ranked_board(p_sport_id uuid, p_month date)
 RETURNS TABLE(player_id uuid, rank integer, games integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH scored AS (
    SELECT
      q.player_id,
      count(*)::int AS games
    FROM public.qualifying_played_game q
    WHERE q.sport_id = p_sport_id
      AND q.match_date >= p_month
      AND q.match_date < (p_month + interval '1 month')::date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = q.player_id AND d.is_demo)
    GROUP BY q.player_id
  )
  SELECT
    s.player_id,
    rank() OVER (ORDER BY s.games DESC, s.player_id)::int AS rank,
    s.games
  FROM scored s;
$function$;

CREATE OR REPLACE FUNCTION public.tournament_ranked_board(p_sport_id uuid, p_season_id uuid, p_level_filter text DEFAULT NULL::text, p_rating_score_id uuid DEFAULT NULL::uuid, p_board text DEFAULT 'singles'::text)
 RETURNS TABLE(rank integer, user_id uuid, points integer, events_played integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH eligible AS (
        SELECT DISTINCT trp.user_id
          FROM tournament_ranking_points trp
          LEFT JOIN player_sport ps
                 ON ps.player_id = trp.user_id AND ps.sport_id = p_sport_id
          LEFT JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
          LEFT JOIN rating_score rs         ON rs.id  = prs.rating_score_id
         WHERE trp.sport_id = p_sport_id
           AND trp.board    = p_board
           AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = trp.user_id AND d.is_demo)
           AND CASE WHEN p_season_id IS NULL
                    THEN trp.earned_at > now() - public.lt_ranking_window()
                    ELSE trp.season_id = p_season_id
               END
           AND (p_level_filter IS NULL
                OR public.lt_rating_skill_bucket(rs.skill_level) = p_level_filter)
           AND (p_rating_score_id IS NULL
                OR prs.rating_score_id = p_rating_score_id)
    ),
    ranked AS (
        SELECT trp.user_id,
               trp.points,
               row_number() OVER (PARTITION BY trp.user_id
                                  ORDER BY trp.points DESC, trp.id) AS rn,
               count(*)     OVER (PARTITION BY trp.user_id)         AS events_played
          FROM tournament_ranking_points trp
          JOIN eligible e ON e.user_id = trp.user_id
         WHERE trp.sport_id = p_sport_id
           AND trp.board    = p_board
           AND CASE WHEN p_season_id IS NULL
                    THEN trp.earned_at > now() - public.lt_ranking_window()
                    ELSE trp.season_id = p_season_id
               END
    ),
    agg AS (
        SELECT user_id,
               sum(points) FILTER (WHERE rn <= 8)::int AS points,
               max(events_played)::int                 AS events_played
          FROM ranked
         GROUP BY user_id
    )
    SELECT
        rank() OVER (ORDER BY points DESC, events_played ASC, user_id)::int AS rank,
        user_id,
        points,
        events_played
      FROM agg;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_invite_candidates(p_match_id uuid, p_limit integer DEFAULT 20, p_offset integer DEFAULT 0, p_reasons text[] DEFAULT NULL::text[])
 RETURNS TABLE(id uuid, first_name text, last_name text, display_name text, profile_picture_url text, city text, gender text, rating_label text, rating_value double precision, badge_status text, reputation_tier text, reputation_score numeric, reputation_is_public boolean, distance_meters double precision, compat_score numeric, available_at_slot boolean, responds_fast boolean, active_recently boolean, played_together boolean, same_rating boolean, favorite_facility boolean, total_count bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
  v_caller uuid := auth.uid();
  v_m record;
  v_point extensions.geography;
  v_day text;
  v_hour int;
  v_start_hour int;
  v_end_hour int;
  v_hours_total int;
  v_end_time time;
  v_gate_rating_score_id uuid;
  v_gate_rating_value double precision;
  v_host_badge badge_status_enum;
BEGIN
  IF v_caller IS NULL THEN
    RETURN;
  END IF;

  SELECT m.*, f.location AS fac_location
    INTO v_m
    FROM match m
    LEFT JOIN facility f ON f.id = m.facility_id
   WHERE m.id = p_match_id;

  -- Host-only surface.
  IF v_m IS NULL OR v_m.created_by != v_caller THEN
    RETURN;
  END IF;

  -- Match point: facility, else custom coords, else the host's own location.
  IF v_m.fac_location IS NOT NULL THEN
    v_point := v_m.fac_location;
  ELSIF v_m.custom_latitude IS NOT NULL AND v_m.custom_longitude IS NOT NULL THEN
    v_point := extensions.ST_SetSRID(
      extensions.ST_MakePoint(v_m.custom_longitude, v_m.custom_latitude), 4326
    )::extensions.geography;
  ELSE
    SELECT p.location INTO v_point FROM player p WHERE p.id = v_caller;
  END IF;

  v_day := CASE EXTRACT(isodow FROM v_m.match_date)::int
    WHEN 1 THEN 'monday' WHEN 2 THEN 'tuesday' WHEN 3 THEN 'wednesday'
    WHEN 4 THEN 'thursday' WHEN 5 THEN 'friday' WHEN 6 THEN 'saturday'
    WHEN 7 THEN 'sunday' END;
  v_hour := EXTRACT(hour FROM v_m.start_time)::int;

  -- Every clock hour the game actually touches, not just the one it starts in:
  -- a 17:00-18:30 game needs the player free at 17 AND 18. The -1 minute keeps
  -- an exact 17:00-18:00 game from demanding hour 18.
  v_end_time := COALESCE(v_m.end_time, v_m.start_time + interval '90 minutes');
  v_start_hour := EXTRACT(hour FROM v_m.start_time)::int;
  v_end_hour := EXTRACT(hour FROM (v_end_time - interval '1 minute'))::int;
  IF v_end_hour < v_start_hour THEN
    v_end_hour := v_start_hour;  -- guards a game crossing midnight
  END IF;
  v_hours_total := v_end_hour - v_start_hour + 1;

  -- Gate rating: explicit match minimum, else the host's active rating.
  IF v_m.min_rating_score_id IS NOT NULL THEN
    v_gate_rating_score_id := v_m.min_rating_score_id;
    SELECT rs.value INTO v_gate_rating_value
      FROM rating_score rs WHERE rs.id = v_m.min_rating_score_id;
  ELSE
    SELECT prs.rating_score_id, rs.value
      INTO v_gate_rating_score_id, v_gate_rating_value
      FROM player_sport hps
      JOIN player_rating_score prs ON prs.id = hps.active_rating_score_id
      JOIN rating_score rs ON rs.id = prs.rating_score_id
     WHERE hps.player_id = v_caller AND hps.sport_id = v_m.sport_id
     LIMIT 1;
  END IF;

  SELECT prs.badge_status INTO v_host_badge
    FROM player_sport hps
    JOIN player_rating_score prs ON prs.id = hps.active_rating_score_id
   WHERE hps.player_id = v_caller AND hps.sport_id = v_m.sport_id
   LIMIT 1;

  RETURN QUERY
  WITH blocked_ids AS (
    SELECT b.blocked_player_id AS pid FROM player_block b WHERE b.player_id = v_caller
    UNION
    SELECT b.player_id AS pid FROM player_block b WHERE b.blocked_player_id = v_caller
  ),

  -- Bounded candidate pool BEFORE scoring: near the match, or a favorite of
  -- its facility, or someone the host already played with.
  pool AS (
    SELECT
      p.id AS pid,
      p.location,
      p.max_travel_distance,
      p.gender AS p_gender,
      ps.preferred_match_type,
      ps.preferred_match_duration,
      CASE WHEN v_point IS NOT NULL AND p.location IS NOT NULL
        THEN extensions.ST_Distance(p.location, v_point)
      END AS dist_m,
      -- Sport-scoped: favoriting a venue for another sport says nothing about
      -- whether they play THIS sport there.
      EXISTS (
        SELECT 1 FROM player_favorite_facility pff
        WHERE pff.player_id = p.id
          AND v_m.facility_id IS NOT NULL
          AND pff.facility_id = v_m.facility_id
          AND (pff.sport_id IS NULL OR pff.sport_id = v_m.sport_id)
      ) AS fav_facility
    FROM player p
    JOIN player_sport ps
      ON ps.player_id = p.id AND ps.sport_id = v_m.sport_id AND ps.is_active
    WHERE p.id != v_caller
      AND p.id NOT IN (SELECT b.pid FROM blocked_ids b)
      AND NOT EXISTS (SELECT 1 FROM profile dp WHERE dp.id = p.id AND dp.is_demo)
      AND NOT EXISTS (
        SELECT 1 FROM match_participant mp
        WHERE mp.match_id = p_match_id AND mp.player_id = p.id
      )
      AND (
        v_m.preferred_opponent_gender IS NULL
        OR p.gender = v_m.preferred_opponent_gender
      )
      AND (
        (
          v_point IS NOT NULL
          AND p.location IS NOT NULL
          AND extensions.ST_DWithin(
                p.location, v_point,
                LEAST(COALESCE(p.max_travel_distance, 25), 25) * 1000)
        )
        OR EXISTS (
          SELECT 1 FROM player_favorite_facility pff2
          WHERE pff2.player_id = p.id
            AND v_m.facility_id IS NOT NULL
            AND pff2.facility_id = v_m.facility_id
            AND (pff2.sport_id IS NULL OR pff2.sport_id = v_m.sport_id)
        )
        OR EXISTS (
          SELECT 1
          FROM match_participant me
          JOIN match pm ON pm.id = me.match_id
          JOIN match_participant other
            ON other.match_id = me.match_id AND other.player_id = p.id
           AND other.status = 'joined'
          WHERE me.player_id = v_caller AND me.status = 'joined'
            AND pm.cancelled_at IS NULL AND pm.match_date < CURRENT_DATE
        )
      )
    ORDER BY dist_m ASC NULLS LAST
    LIMIT 300
  ),

  effective_rating AS (
    SELECT prs.player_id,
           prs.rating_score_id,
           rs.value::double precision AS rating_value,
           rs.label::text AS rating_label,
           prs.badge_status
    FROM player_sport eps
    JOIN player_rating_score prs ON prs.id = eps.active_rating_score_id
    JOIN rating_score rs ON rs.id = prs.rating_score_id
    WHERE eps.sport_id = v_m.sport_id
      AND eps.player_id IN (SELECT po.pid FROM pool po)
  ),

  -- Responsiveness over invites the player actually had a fair chance to
  -- answer (90d). Exclusions follow specs/responsiveness/README.md §2, whose
  -- prod pull showed the metric is meaningless without them:
  --   * auto-generated invites (5.0% response rate vs 32.9% human) would make
  --     every player look unresponsive;
  --   * non-responses on games the HOST later cancelled aren't the invitee's
  --     fault (63% of ignored human invites);
  --   * self-requests (requested_at set) are not invites at all.
  -- 'kicked' counts as responded: the host removed them after they joined.
  responsiveness AS (
    SELECT mp.player_id,
           COUNT(*) AS received,
           COUNT(*) FILTER (
             WHERE mp.responded_at IS NOT NULL
                OR mp.status IN ('joined','declined','left','refused','kicked')
           ) AS responded,
           COUNT(*) FILTER (WHERE mp.status = 'joined') AS accepted
    FROM match_participant mp
    JOIN match m2 ON m2.id = mp.match_id
    WHERE mp.player_id IN (SELECT po.pid FROM pool po)
      AND mp.created_at >= now() - INTERVAL '90 days'
      AND mp.is_host = FALSE
      AND m2.created_by != mp.player_id
      AND mp.status NOT IN ('cancelled', 'requested', 'waitlisted')
      AND mp.requested_at IS NULL
      AND COALESCE(m2.is_auto_generated, false) = false
      AND NOT (
        m2.cancelled_at IS NOT NULL
        AND mp.responded_at IS NULL
        AND mp.status NOT IN ('joined','declined','left','refused','kicked')
      )
      AND (m2.match_date < CURRENT_DATE OR mp.created_at < now() - INTERVAL '3 days')
    GROUP BY mp.player_id
  ),

  -- Pair history, host-centric subset of the JFY history CTE.
  pair_matches AS (
    SELECT other.player_id AS pid,
           SUM(CASE
                 WHEN pm.match_date >= CURRENT_DATE - 90  THEN 1.0
                 WHEN pm.match_date >= CURRENT_DATE - 180 THEN 0.5
                 WHEN pm.match_date >= CURRENT_DATE - 365 THEN 0.25
                 ELSE 0.0
               END) AS pair_weight,
           COUNT(*) AS pair_count
    FROM match_participant me
    JOIN match pm ON pm.id = me.match_id
    JOIN match_participant other
      ON other.match_id = me.match_id
     AND other.player_id != v_caller
     AND other.status = 'joined'
    WHERE me.player_id = v_caller AND me.status = 'joined'
      AND pm.cancelled_at IS NULL AND pm.match_date < CURRENT_DATE
      AND other.player_id IN (SELECT po.pid FROM pool po)
    GROUP BY other.player_id
  ),
  pair_feedback AS (
    SELECT mf.opponent_id AS pid,
           SUM(CASE
                 WHEN fm.match_date >= CURRENT_DATE - 90  THEN 1.0
                 WHEN fm.match_date >= CURRENT_DATE - 180 THEN 0.5
                 WHEN fm.match_date >= CURRENT_DATE - 365 THEN 0.25
                 ELSE 0.0
               END * ((mf.star_rating - 3)::numeric / 2.0)
              ) FILTER (WHERE mf.star_rating IS NOT NULL) AS star_signed_weighted,
           SUM(CASE
                 WHEN fm.match_date >= CURRENT_DATE - 90  THEN 1.0
                 WHEN fm.match_date >= CURRENT_DATE - 180 THEN 0.5
                 WHEN fm.match_date >= CURRENT_DATE - 365 THEN 0.25
                 ELSE 0.0
               END) FILTER (WHERE mf.star_rating IS NOT NULL) AS star_weight_sum,
           COUNT(*) FILTER (WHERE mf.showed_up = FALSE) AS no_shows,
           COUNT(*) FILTER (WHERE mf.was_late = TRUE) AS lates,
           COUNT(*) AS fb_events
    FROM match_feedback mf
    JOIN match fm ON fm.id = mf.match_id
    WHERE mf.reviewer_id = v_caller
      AND mf.opponent_id IN (SELECT po.pid FROM pool po)
    GROUP BY mf.opponent_id
  ),

  -- Venue familiarity: games actually played at the match's facility in the
  -- last 180 days. Favoriting is the explicit signal, this is the revealed one
  -- (plenty of regulars never tap the heart).
  venue_history AS (
    SELECT mp.player_id, COUNT(*) AS plays_here
    FROM match_participant mp
    JOIN match vm ON vm.id = mp.match_id
    WHERE mp.player_id IN (SELECT po.pid FROM pool po)
      AND mp.status = 'joined'
      AND vm.facility_id IS NOT NULL
      AND vm.facility_id = v_m.facility_id
      AND vm.cancelled_at IS NULL
      AND vm.match_date >= CURRENT_DATE - 180
      AND vm.match_date < CURRENT_DATE
    GROUP BY mp.player_id
  ),

  scored AS (
    SELECT
      po.pid,
      po.dist_m,
      po.fav_facility,
      COALESCE(vh.plays_here, 0) AS plays_here,
      -- Neutral when the game has no facility yet: nobody can be a regular at
      -- a venue that hasn't been chosen.
      CASE
        WHEN v_m.facility_id IS NULL THEN 0.5
        WHEN po.fav_facility THEN 1.0
        WHEN COALESCE(vh.plays_here, 0) >= 2 THEN 0.7
        WHEN COALESCE(vh.plays_here, 0) = 1 THEN 0.45
        ELSE 0.15
      END AS score_facility,
      er.rating_score_id,
      er.rating_value,
      er.rating_label,
      er.badge_status,
      -- reason primitives
      -- How many of the game's hours their declared schedule covers. Stale
      -- declarations (unconfirmed for 60d) are treated as no data rather than
      -- as fact, matching the freshness gate the play-rhythm nudge uses.
      (
        SELECT count(*)
        FROM generate_series(v_start_hour, v_end_hour) AS h
        WHERE EXISTS (
          SELECT 1 FROM player_availability pa
          WHERE pa.player_id = po.pid AND pa.is_active
            AND pa.day::text = v_day AND pa.hour_of_day = h
            AND COALESCE(pa.last_confirmed_at, pa.updated_at) >= now() - interval '14 days'
        )
      ) AS avail_hours,
      EXISTS (
        SELECT 1 FROM player_availability pa2
        WHERE pa2.player_id = po.pid AND pa2.is_active
          AND COALESCE(pa2.last_confirmed_at, pa2.updated_at) >= now() - interval '14 days'
      ) AS has_avail_rows,
      -- Already committed to something overlapping this game's window: they
      -- are not free, whatever their weekly schedule says.
      EXISTS (
        SELECT 1
        FROM match_participant cmp
        JOIN match cm ON cm.id = cmp.match_id
        WHERE cmp.player_id = po.pid
          AND cmp.status IN ('joined', 'requested', 'pending', 'waitlisted')
          AND cm.cancelled_at IS NULL
          AND cm.id <> p_match_id
          AND cm.match_date = v_m.match_date
          AND cm.start_time < v_end_time
          AND COALESCE(cm.end_time, cm.start_time + interval '90 minutes') > v_m.start_time
      ) AS has_conflict,
      COALESCE(r.received, 0) AS resp_received,
      CASE
        WHEN COALESCE(r.received, 0) >= 3 THEN
          LEAST(1.0::numeric, GREATEST(0.0::numeric,
            0.7 * (r.responded::numeric / NULLIF(r.received, 0))
          + 0.3 * (CASE WHEN r.responded > 0 THEN r.accepted::numeric / r.responded ELSE 0.5 END)))
        ELSE 0.5::numeric
      END AS score_responsiveness,
      public.player_activity_score(po.pid)::numeric AS score_activity,
      CASE
        WHEN v_gate_rating_value IS NULL OR er.rating_value IS NULL THEN 0.5
        WHEN ABS(v_gate_rating_value - er.rating_value) = 0    THEN 1.0
        WHEN ABS(v_gate_rating_value - er.rating_value) <= 0.5 THEN 0.7
        WHEN ABS(v_gate_rating_value - er.rating_value) <= 1.0 THEN 0.3
        ELSE 0.0
      END
      * CASE
          WHEN v_host_badge IS NULL THEN
            CASE er.badge_status WHEN 'certified' THEN 0.5 WHEN 'self_declared' THEN 0.5 WHEN 'disputed' THEN 0.3 ELSE 0.5 END
          WHEN v_host_badge = 'certified' THEN
            CASE er.badge_status WHEN 'certified' THEN 1.0 WHEN 'self_declared' THEN 0.6 WHEN 'disputed' THEN 0.3 ELSE 0.5 END
          WHEN v_host_badge = 'self_declared' THEN
            CASE er.badge_status WHEN 'certified' THEN 0.6 WHEN 'self_declared' THEN 0.4 WHEN 'disputed' THEN 0.2 ELSE 0.5 END
          WHEN v_host_badge = 'disputed' THEN
            CASE er.badge_status WHEN 'certified' THEN 0.3 WHEN 'self_declared' THEN 0.2 WHEN 'disputed' THEN 0.1 ELSE 0.3 END
          ELSE 0.5
        END AS score_skill,
      CASE
        WHEN v_m.player_expectation IS NULL OR v_m.player_expectation = 'both' THEN
          CASE WHEN po.preferred_match_type IS NULL THEN 0.7 ELSE 0.8 END
        WHEN po.preferred_match_type IS NULL THEN 0.5
        WHEN po.preferred_match_type::text = v_m.player_expectation::text THEN 1.0
        WHEN po.preferred_match_type = 'both' THEN 0.7
        ELSE 0.0
      END AS score_match_type,
      CASE
        WHEN v_m.duration IS NULL OR po.preferred_match_duration IS NULL THEN 0.5
        WHEN v_m.duration::text = po.preferred_match_duration::text THEN 1.0
        WHEN (v_m.duration::text, po.preferred_match_duration::text) IN
             (('30','60'),('60','30'),('60','90'),('90','60'),('90','120'),('120','90')) THEN 0.5
        WHEN (v_m.duration::text, po.preferred_match_duration::text) IN
             (('30','90'),('90','30'),('60','120'),('120','60')) THEN 0.3
        ELSE 0.2
      END AS score_duration,
      CASE
        WHEN COALESCE(prep.is_public, FALSE) = FALSE THEN 0.5
        ELSE COALESCE(prep.reputation_score, 50.0) / 100.0
      END AS score_reputation,
      prep.reputation_tier,
      prep.reputation_score AS rep_score_raw,
      COALESCE(prep.is_public, FALSE) AS rep_public,
      CASE
        WHEN po.dist_m IS NOT NULL THEN
          GREATEST(0.0, 1.0 - po.dist_m / (LEAST(COALESCE(po.max_travel_distance, 25), 25) * 1000.0))
        WHEN po.fav_facility THEN 0.7
        ELSE 0.3
      END AS score_proximity,
      COALESCE(pmh.pair_weight, 0) AS pair_weight,
      COALESCE(pmh.pair_count, 0) AS pair_count,
      pf.star_signed_weighted,
      pf.star_weight_sum,
      COALESCE(pf.no_shows, 0) AS no_shows,
      COALESCE(pf.lates, 0) AS lates,
      COALESCE(pf.fb_events, 0) AS fb_events,
      EXISTS (
        SELECT 1 FROM player_favorite pfav
        WHERE pfav.player_id = v_caller AND pfav.favorite_player_id = po.pid
      ) AS host_favorited
    FROM pool po
    LEFT JOIN effective_rating er ON er.player_id = po.pid
    LEFT JOIN responsiveness r ON r.player_id = po.pid
    LEFT JOIN player_reputation prep ON prep.player_id = po.pid
    LEFT JOIN pair_matches pmh ON pmh.pid = po.pid
    LEFT JOIN pair_feedback pf ON pf.pid = po.pid
    LEFT JOIN venue_history vh ON vh.player_id = po.pid
  ),

  final AS (
    SELECT
      s.*,
      LEAST(1.5, GREATEST(0.0,
        ( 0.25 * (CASE
            WHEN s.has_conflict THEN 0.0
            WHEN NOT s.has_avail_rows THEN 0.4
            ELSE s.avail_hours::numeric / GREATEST(v_hours_total, 1)
          END)
        + 0.18 * s.score_skill
        + 0.17 * s.score_responsiveness
        + 0.10 * s.score_match_type
        + 0.08 * s.score_facility
        + 0.07 * s.score_activity
        + 0.06 * s.score_proximity
        + 0.05 * s.score_duration
        + 0.04 * s.score_reputation
        )
        + GREATEST(-0.5, LEAST(0.5,
            (CASE WHEN s.pair_count = 0 AND s.fb_events = 0 AND NOT s.host_favorited THEN 0
             ELSE
               LEAST(0.40, s.pair_weight * 0.10)
             + CASE WHEN s.star_weight_sum IS NOT NULL AND s.star_weight_sum > 0
                 THEN GREATEST(-0.30, LEAST(0.30, (s.star_signed_weighted / s.star_weight_sum) * 0.30))
                 ELSE 0 END
             + CASE WHEN s.host_favorited THEN 0.15 ELSE 0 END
             - LEAST(0.40, s.no_shows * 0.25)
             - LEAST(0.10, s.lates * 0.05)
            END)))
        - (CASE WHEN s.badge_status = 'disputed'::badge_status_enum THEN 0.15 ELSE 0.0 END)
      ))::numeric(8,4) AS compat
    FROM scored s
  )

  SELECT
    f.pid,
    COALESCE(pr.first_name, ''),
    COALESCE(pr.last_name, ''),
    pr.display_name,
    pr.profile_picture_url,
    pl.city,
    pl.gender::text,
    f.rating_label,
    f.rating_value,
    f.badge_status::text,
    f.reputation_tier::text,
    f.rep_score_raw,
    f.rep_public,
    f.dist_m,
    f.compat,
    (NOT f.has_conflict AND v_hours_total > 0 AND f.avail_hours = v_hours_total),
    (f.resp_received >= 3 AND f.score_responsiveness >= 0.7),
    -- 1.0 is the 7-day bucket: the UI says "Active this week", so the flag has
    -- to mean this week (0.85 was the 14-day bucket).
    (f.score_activity >= 1.0),
    (f.pair_count >= 1),
    (v_gate_rating_score_id IS NOT NULL AND f.rating_score_id = v_gate_rating_score_id),
    (f.fav_facility OR f.plays_here >= 2),
    COUNT(*) OVER ()
  FROM final f
  JOIN profile pr ON pr.id = f.pid
  JOIN player pl ON pl.id = f.pid
  WHERE p_reasons IS NULL OR cardinality(p_reasons) = 0 OR (
        (NOT ('played_together'   = ANY(p_reasons)) OR f.pair_count >= 1)
    AND (NOT ('available_at_slot' = ANY(p_reasons))
         OR (NOT f.has_conflict AND v_hours_total > 0 AND f.avail_hours = v_hours_total))
    AND (NOT ('responds_fast'     = ANY(p_reasons))
         OR (f.resp_received >= 3 AND f.score_responsiveness >= 0.7))
    AND (NOT ('active_recently'   = ANY(p_reasons)) OR f.score_activity >= 1.0)
    AND (NOT ('same_rating'       = ANY(p_reasons))
         OR (v_gate_rating_score_id IS NOT NULL AND f.rating_score_id = v_gate_rating_score_id))
    AND (NOT ('favorite_facility' = ANY(p_reasons)) OR (f.fav_facility OR f.plays_here >= 2))
    AND (NOT ('nearby'            = ANY(p_reasons))
         OR (f.dist_m IS NOT NULL AND f.dist_m < 5000))
  )
  ORDER BY f.compat DESC, f.dist_m ASC NULLS LAST
  LIMIT GREATEST(p_limit, 0)
  OFFSET GREATEST(p_offset, 0);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_compatible_players(p_player_id uuid, p_sport_id uuid, p_rating_tolerance numeric DEFAULT 1.0, p_max_results integer DEFAULT 10)
 RETURNS TABLE(player_id uuid, display_name text, rating_value numeric, rating_difference numeric, facility_id uuid, facility_name character varying)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_player_rating NUMERIC;
  v_player_city TEXT;
BEGIN
  -- Get the requesting player's rating for this sport
  SELECT rs.value INTO v_player_rating
  FROM player_rating_score prs
  JOIN rating_score rs ON rs.id = prs.rating_score_id
  JOIN rating_system rsys ON rsys.id = rs.rating_system_id
  WHERE prs.player_id = p_player_id
    AND rsys.sport_id = p_sport_id
  LIMIT 1;

  -- Get player's city for proximity matching
  SELECT pl.city INTO v_player_city
  FROM player pl
  WHERE pl.id = p_player_id;

  -- Default rating if not set
  IF v_player_rating IS NULL THEN
    v_player_rating := 3.5;
  END IF;

  RETURN QUERY
  SELECT
    sub.player_id,
    sub.display_name,
    sub.rating_value::NUMERIC,
    sub.rating_difference::NUMERIC,
    sub.facility_id,
    sub.facility_name
  FROM (
    SELECT DISTINCT ON (p.id)
      p.id AS player_id,
      pr.display_name,
      COALESCE(rs.value, 3.5)::NUMERIC AS rating_value,
      ABS(COALESCE(rs.value, 3.5) - v_player_rating)::NUMERIC AS rating_difference,
      pff.facility_id,
      f.name AS facility_name
    FROM player p
    JOIN profile pr ON pr.id = p.id
    JOIN player_sport ps ON ps.player_id = p.id AND ps.sport_id = p_sport_id
    LEFT JOIN player_rating_score prs ON prs.player_id = p.id
    LEFT JOIN rating_score rs ON rs.id = prs.rating_score_id
    LEFT JOIN rating_system rsys ON rsys.id = rs.rating_system_id AND rsys.sport_id = p_sport_id
    LEFT JOIN player_favorite_facility pff ON pff.player_id = p.id AND pff.sport_id = p_sport_id
    LEFT JOIN facility f ON f.id = pff.facility_id
    WHERE p.id != p_player_id
      AND ps.is_active = TRUE
      AND NOT pr.is_demo
      AND ABS(COALESCE(rs.value, 3.5) - v_player_rating) <= p_rating_tolerance
      AND (v_player_city IS NULL OR p.city IS NULL OR p.city = v_player_city)
    ORDER BY p.id, ABS(COALESCE(rs.value, 3.5) - v_player_rating) ASC
  ) sub
  ORDER BY sub.rating_difference ASC, RANDOM()
  LIMIT p_max_results;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_players_by_play_style(p_sport_id uuid, p_play_style play_style_enum)
 RETURNS TABLE(player_id uuid, play_style play_style_enum, play_attributes play_attribute_enum[])
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    ps.player_id,
    ps.preferred_play_style,
    ps.preferred_play_attributes
  FROM player_sport ps
  WHERE ps.sport_id = p_sport_id
    AND ps.preferred_play_style = p_play_style
    AND ps.is_active = TRUE
    AND NOT EXISTS (SELECT 1 FROM profile d WHERE d.id = ps.player_id AND d.is_demo);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_players_by_play_attributes(p_sport_id uuid, p_play_attributes play_attribute_enum[])
 RETURNS TABLE(player_id uuid, play_style play_style_enum, play_attributes play_attribute_enum[], matching_attributes integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    ps.player_id,
    ps.preferred_play_style,
    ps.preferred_play_attributes,
    -- Count how many attributes match
    COALESCE(
      array_length(
        ARRAY(
          SELECT UNNEST(ps.preferred_play_attributes)
          INTERSECT
          SELECT UNNEST(p_play_attributes)
        ),
        1
      ),
      0
    ) AS matching_attributes
  FROM player_sport ps
  WHERE ps.sport_id = p_sport_id
    AND ps.preferred_play_attributes && p_play_attributes -- Has at least one matching attribute
    AND ps.is_active = TRUE
    AND NOT EXISTS (SELECT 1 FROM profile d WHERE d.id = ps.player_id AND d.is_demo)
  ORDER BY matching_attributes DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.generate_daily_analytics_snapshot()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  tennis_id uuid;
  pickleball_id uuid;
  target_date date := CURRENT_DATE - INTERVAL '1 day';
BEGIN
  -- Get sport IDs
  SELECT id INTO tennis_id FROM sport WHERE slug = 'tennis' LIMIT 1;
  SELECT id INTO pickleball_id FROM sport WHERE slug = 'pickleball' LIMIT 1;

  -- ============ GLOBAL METRICS ============
  
  -- Total users
  INSERT INTO analytics_snapshot (snapshot_date, metric_type, metric_name, metric_value)
  SELECT target_date, 'users', 'total_users', COUNT(*)
  FROM profile
  WHERE NOT is_demo
  ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
  DO UPDATE SET metric_value = EXCLUDED.metric_value;

  -- DAU (Daily Active Users)
  INSERT INTO analytics_snapshot (snapshot_date, metric_type, metric_name, metric_value)
  SELECT target_date, 'users', 'dau', COUNT(DISTINCT id)
  FROM player
  WHERE last_seen_at >= target_date AND last_seen_at < target_date + INTERVAL '1 day'
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)
  ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
  DO UPDATE SET metric_value = EXCLUDED.metric_value;

  -- New users that day
  INSERT INTO analytics_snapshot (snapshot_date, metric_type, metric_name, metric_value)
  SELECT target_date, 'users', 'new_users', COUNT(*)
  FROM profile
  WHERE created_at::date = target_date
    AND NOT is_demo
  ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
  DO UPDATE SET metric_value = EXCLUDED.metric_value;

  -- Onboarding completion count
  INSERT INTO analytics_snapshot (snapshot_date, metric_type, metric_name, metric_value)
  SELECT target_date, 'onboarding', 'completed', COUNT(*)
  FROM profile
  WHERE onboarding_completed = true 
    AND updated_at::date = target_date
    AND NOT is_demo
  ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
  DO UPDATE SET metric_value = EXCLUDED.metric_value;

  -- ============ TENNIS METRICS ============
  IF tennis_id IS NOT NULL THEN
    -- Tennis players total
    INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
    SELECT target_date, tennis_id, 'players', 'total', COUNT(DISTINCT player_id)
    FROM player_sport_profile
    WHERE sport_id = tennis_id
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_sport_profile.player_id AND d.is_demo)
    ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
    DO UPDATE SET metric_value = EXCLUDED.metric_value;

    -- Tennis matches created
    INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
    SELECT target_date, tennis_id, 'matches', 'created', COUNT(*)
    FROM match
    WHERE sport_id = tennis_id AND created_at::date = target_date
    ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
    DO UPDATE SET metric_value = EXCLUDED.metric_value;

    -- Tennis matches completed
    INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
    SELECT target_date, tennis_id, 'matches', 'completed', COUNT(*)
    FROM match
    WHERE sport_id = tennis_id 
      AND (status = 'completed' OR closed_at IS NOT NULL)
      AND COALESCE(closed_at, updated_at)::date = target_date
    ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
    DO UPDATE SET metric_value = EXCLUDED.metric_value;
  END IF;

  -- ============ PICKLEBALL METRICS ============
  IF pickleball_id IS NOT NULL THEN
    -- Pickleball players total
    INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
    SELECT target_date, pickleball_id, 'players', 'total', COUNT(DISTINCT player_id)
    FROM player_sport_profile
    WHERE sport_id = pickleball_id
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_sport_profile.player_id AND d.is_demo)
    ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
    DO UPDATE SET metric_value = EXCLUDED.metric_value;

    -- Pickleball matches created
    INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
    SELECT target_date, pickleball_id, 'matches', 'created', COUNT(*)
    FROM match
    WHERE sport_id = pickleball_id AND created_at::date = target_date
    ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
    DO UPDATE SET metric_value = EXCLUDED.metric_value;

    -- Pickleball matches completed
    INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
    SELECT target_date, pickleball_id, 'matches', 'completed', COUNT(*)
    FROM match
    WHERE sport_id = pickleball_id 
      AND (status = 'completed' OR closed_at IS NOT NULL)
      AND COALESCE(closed_at, updated_at)::date = target_date
    ON CONFLICT (snapshot_date, sport_id, metric_type, metric_name) 
    DO UPDATE SET metric_value = EXCLUDED.metric_value;
  END IF;

  -- Log completion
  RAISE NOTICE 'Analytics snapshot generated for %', target_date;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_realtime_user_count()
 RETURNS TABLE(total_users bigint, active_today bigint, active_week bigint, active_month bigint, new_today bigint, new_week bigint)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
  RETURN QUERY
  SELECT
    (SELECT COUNT(*) FROM profile WHERE NOT is_demo)::bigint as total_users,
    (SELECT COUNT(DISTINCT id) FROM player WHERE last_seen_at >= CURRENT_DATE AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo))::bigint as active_today,
    (SELECT COUNT(DISTINCT id) FROM player WHERE last_seen_at >= CURRENT_DATE - INTERVAL '7 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo))::bigint as active_week,
    (SELECT COUNT(DISTINCT id) FROM player WHERE last_seen_at >= CURRENT_DATE - INTERVAL '30 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo))::bigint as active_month,
    (SELECT COUNT(*) FROM profile WHERE created_at >= CURRENT_DATE AND NOT is_demo)::bigint as new_today,
    (SELECT COUNT(*) FROM profile WHERE created_at >= CURRENT_DATE - INTERVAL '7 days' AND NOT is_demo)::bigint as new_week;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_user_demographics()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
WITH
-- Primary sport + active rating per player (one row per player).
primary_sport AS (
  SELECT DISTINCT ON (ps.player_id)
    ps.player_id,
    s.name AS sport_name,
    rs.value AS rating_value,
    rs.label AS rating_label,
    rs.skill_level::text AS skill_level
  FROM player_sport ps
  JOIN sport s ON s.id = ps.sport_id
  LEFT JOIN player_rating_score prs ON prs.id = ps.active_rating_score_id
  LEFT JOIN rating_score rs ON rs.id = prs.rating_score_id
  WHERE ps.is_primary
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
  ORDER BY ps.player_id, ps.updated_at DESC
),
-- Distinct past games actually played (joined participant, match date in the past).
games AS (
  SELECT mp.player_id, count(DISTINCT mp.match_id) AS games
  FROM match_participant mp
  JOIN match m ON m.id = mp.match_id
  WHERE mp.status = 'joined' AND m.match_date < current_date
  GROUP BY mp.player_id
)
SELECT jsonb_build_object(
  'generated_at', now(),
  'totals', (
    SELECT jsonb_build_object(
      'profiles', (SELECT count(*) FROM profile WHERE NOT is_demo),
      'players', (SELECT count(*) FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'onboarded', (SELECT count(*) FROM profile WHERE onboarding_completed AND NOT is_demo),
      'active_today', (SELECT count(*) FROM player WHERE last_seen_at >= current_date AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'active_week', (SELECT count(*) FROM player WHERE last_seen_at >= current_date - interval '7 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'active_month', (SELECT count(*) FROM player WHERE last_seen_at >= current_date - interval '30 days' AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)),
      'new_week', (SELECT count(*) FROM profile WHERE created_at >= now() - interval '7 days' AND NOT is_demo),
      'new_month', (SELECT count(*) FROM profile WHERE created_at >= now() - interval '30 days' AND NOT is_demo)
    )
  ),
  'signups_by_week', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('week', week, 'count', n) ORDER BY week), '[]'::jsonb)
    FROM (
      SELECT to_char(date_trunc('week', created_at), 'YYYY-MM-DD') AS week, count(*) AS n
      FROM profile
      WHERE created_at >= date_trunc('week', now()) - interval '15 weeks'
        AND NOT is_demo
      GROUP BY 1
    ) w
  ),
  'age_bands', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY sort), '[]'::jsonb)
    FROM (
      SELECT bucket, min(sort) AS sort, count(*) AS n FROM (
        SELECT
          CASE
            WHEN pr.birth_date IS NULL THEN 'Unknown'
            WHEN date_part('year', age(pr.birth_date)) < 25 THEN '18-24'
            WHEN date_part('year', age(pr.birth_date)) < 35 THEN '25-34'
            WHEN date_part('year', age(pr.birth_date)) < 45 THEN '35-44'
            WHEN date_part('year', age(pr.birth_date)) < 55 THEN '45-54'
            WHEN date_part('year', age(pr.birth_date)) < 65 THEN '55-64'
            ELSE '65+'
          END AS bucket,
          CASE
            WHEN pr.birth_date IS NULL THEN 99
            WHEN date_part('year', age(pr.birth_date)) < 25 THEN 1
            WHEN date_part('year', age(pr.birth_date)) < 35 THEN 2
            WHEN date_part('year', age(pr.birth_date)) < 45 THEN 3
            WHEN date_part('year', age(pr.birth_date)) < 55 THEN 4
            WHEN date_part('year', age(pr.birth_date)) < 65 THEN 5
            ELSE 6
          END AS sort
        FROM player p JOIN profile pr ON pr.id = p.id
        WHERE NOT pr.is_demo
      ) a GROUP BY bucket
    ) x
  ),
  'gender', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(gender::text, 'unknown') AS bucket, count(*) AS n FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo) GROUP BY 1) g
  ),
  'locale', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (
      SELECT COALESCE(pr.preferred_locale::text, 'unknown') AS bucket, count(*) AS n
      FROM player p JOIN profile pr ON pr.id = p.id WHERE NOT pr.is_demo GROUP BY 1
    ) l
  ),
  'geography', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('zone', zone, 'count', n) ORDER BY sort), '[]'::jsonb)
    FROM (
      SELECT zone, min(sort) AS sort, count(*) AS n FROM (
        SELECT
          CASE
            WHEN postal_code IS NULL THEN 'Unknown'
            WHEN upper(left(postal_code, 1)) = 'H' THEN 'Montréal Island'
            WHEN upper(left(postal_code, 1)) = 'J' THEN 'Greater Montréal (off-island)'
            ELSE 'Other'
          END AS zone,
          CASE
            WHEN postal_code IS NULL THEN 99
            WHEN upper(left(postal_code, 1)) = 'H' THEN 1
            WHEN upper(left(postal_code, 1)) = 'J' THEN 2
            ELSE 3
          END AS sort
        FROM player
        WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)
      ) z GROUP BY zone
    ) g
  ),
  'top_cities', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('city', city, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (
      SELECT initcap(trim(city)) AS city, count(*) AS n
      FROM player
      WHERE city IS NOT NULL AND trim(city) <> ''
        AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo)
      GROUP BY initcap(trim(city))
      ORDER BY n DESC
      LIMIT 8
    ) c
  ),
  'sports', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sport', sport_name, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT sport_name, count(*) AS n FROM primary_sport GROUP BY sport_name) s
  ),
  'skill_levels', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sport', sport_name, 'skill', skill, 'count', n) ORDER BY sport_name, sort), '[]'::jsonb)
    FROM (
      SELECT sport_name, skill, min(sort) AS sort, count(*) AS n FROM (
        SELECT sport_name,
          COALESCE(skill_level, 'unrated') AS skill,
          CASE skill_level WHEN 'beginner' THEN 1 WHEN 'intermediate' THEN 2 WHEN 'advanced' THEN 3 ELSE 9 END AS sort
        FROM primary_sport
      ) sk GROUP BY sport_name, skill
    ) x
  ),
  'rating_histogram', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('sport', sport_name, 'label', rating_label, 'value', rating_value, 'count', n) ORDER BY sport_name, rating_value), '[]'::jsonb)
    FROM (
      SELECT sport_name, rating_label, rating_value, count(*) AS n
      FROM primary_sport
      WHERE rating_value IS NOT NULL
      GROUP BY sport_name, rating_label, rating_value
    ) r
  ),
  'match_type', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(preferred_match_type::text, 'unset') AS bucket, count(*) AS n FROM player_sport WHERE is_primary AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_sport.player_id AND d.is_demo) GROUP BY 1) m
  ),
  'match_duration', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY bucket), '[]'::jsonb)
    FROM (SELECT COALESCE(preferred_match_duration::text, 'unset') AS bucket, count(*) AS n FROM player_sport WHERE is_primary AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_sport.player_id AND d.is_demo) GROUP BY 1) d
  ),
  'playing_hand', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(playing_hand::text, 'unknown') AS bucket, count(*) AS n FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo) GROUP BY 1) h
  ),
  'games_played', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('bucket', bucket, 'count', n) ORDER BY sort), '[]'::jsonb)
    FROM (
      SELECT bucket, min(sort) AS sort, count(*) AS n FROM (
        SELECT
          CASE
            WHEN COALESCE(g.games, 0) = 0 THEN '0'
            WHEN g.games <= 2 THEN '1-2'
            WHEN g.games <= 5 THEN '3-5'
            WHEN g.games <= 10 THEN '6-10'
            ELSE '11+'
          END AS bucket,
          CASE
            WHEN COALESCE(g.games, 0) = 0 THEN 0
            WHEN g.games <= 2 THEN 1
            WHEN g.games <= 5 THEN 2
            WHEN g.games <= 10 THEN 3
            ELSE 4
          END AS sort
        FROM player p LEFT JOIN games g ON g.player_id = p.id
        WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
      ) gp GROUP BY bucket
    ) x
  ),
  'engagement', (
    SELECT jsonb_build_object(
      'ever_checked_in', (SELECT count(DISTINCT player_id) FROM player_weekly_checkin WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_weekly_checkin.player_id AND d.is_demo)),
      'active_streaks', (SELECT count(DISTINCT player_id) FROM player_streak WHERE current_streak > 0 AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_streak.player_id AND d.is_demo)),
      'avg_active_streak', (SELECT COALESCE(round(avg(current_streak), 1), 0) FROM player_streak WHERE current_streak > 0 AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_streak.player_id AND d.is_demo)),
      'max_streak', (SELECT COALESCE(max(longest_streak), 0) FROM player_streak WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_streak.player_id AND d.is_demo)),
      'have_fav_facility', (SELECT count(DISTINCT player_id) FROM player_favorite_facility WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_favorite_facility.player_id AND d.is_demo)),
      'have_availability', (SELECT count(DISTINCT player_id) FROM player_availability WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_availability.player_id AND d.is_demo)),
      'auto_invite_on', (SELECT count(*) FROM player_check_in_preferences WHERE auto_invite_players AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_check_in_preferences.player_id AND d.is_demo))
    )
  ),
  'acquisition', (
    SELECT COALESCE(jsonb_agg(jsonb_build_object('channel', channel, 'count', n) ORDER BY n DESC), '[]'::jsonb)
    FROM (SELECT COALESCE(acquisition_channel, 'unknown') AS channel, count(*) AS n FROM profile WHERE NOT is_demo GROUP BY 1) a
  ),
  'referred', (
    SELECT jsonb_build_object(
      'referred', (SELECT count(*) FROM profile WHERE referred_by IS NOT NULL AND NOT is_demo),
      'not_referred', (SELECT count(*) FROM profile WHERE referred_by IS NULL AND NOT is_demo)
    )
  )
);
$function$;


CREATE OR REPLACE FUNCTION public.get_user_growth_trend(p_start_date date, p_end_date date, p_interval text DEFAULT 'day'::text)
 RETURNS TABLE(period date, new_users bigint, cumulative_users bigint, growth_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  WITH date_series AS (
    SELECT generate_series(
      p_start_date,
      p_end_date,
      CASE p_interval
        WHEN 'week' THEN '1 week'::interval
        WHEN 'month' THEN '1 month'::interval
        ELSE '1 day'::interval
      END
    )::date AS period_date
  ),
  period_users AS (
    SELECT 
      CASE p_interval
        WHEN 'week' THEN date_trunc('week', p.created_at)::date
        WHEN 'month' THEN date_trunc('month', p.created_at)::date
        ELSE p.created_at::date
      END AS period_date,
      COUNT(*) AS new_count
    FROM player p
    WHERE p.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
    GROUP BY 1
  ),
  cumulative AS (
    SELECT 
      ds.period_date,
      COALESCE(pu.new_count, 0) AS new_users,
      SUM(COALESCE(pu.new_count, 0)) OVER (ORDER BY ds.period_date) AS cumulative_users
    FROM date_series ds
    LEFT JOIN period_users pu ON pu.period_date = ds.period_date
  )
  SELECT 
    c.period_date AS period,
    c.new_users::bigint AS new_users,
    c.cumulative_users::bigint AS cumulative_users,
    CASE 
      WHEN LAG(c.cumulative_users) OVER (ORDER BY c.period_date) > 0 
      THEN ROUND(
        ((c.cumulative_users - LAG(c.cumulative_users) OVER (ORDER BY c.period_date))::numeric / 
         LAG(c.cumulative_users) OVER (ORDER BY c.period_date)::numeric) * 100, 2
      )
      ELSE 0
    END AS growth_rate
  FROM cumulative c
  ORDER BY c.period_date;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_engagement_distribution()
 RETURNS TABLE(engagement_level text, user_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_users bigint;
BEGIN
  SELECT COUNT(*) INTO total_users FROM player WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player.id AND d.is_demo);
  
  RETURN QUERY
  WITH user_activity AS (
    SELECT 
      p.id,
      COUNT(DISTINCT msg.id) AS messages_sent,
      COUNT(DISTINCT mp.id) AS matches_participated,
      CASE
        WHEN COUNT(DISTINCT msg.id) > 50 OR COUNT(DISTINCT mp.id) > 10 THEN 'power_user'
        WHEN COUNT(DISTINCT msg.id) > 10 OR COUNT(DISTINCT mp.id) > 3 THEN 'active'
        WHEN COUNT(DISTINCT msg.id) > 0 OR COUNT(DISTINCT mp.id) > 0 THEN 'casual'
        ELSE 'inactive'
      END AS engagement_level
    FROM player p
    LEFT JOIN message msg ON msg.sender_id = p.id AND msg.created_at > NOW() - INTERVAL '30 days'
    LEFT JOIN match_participant mp ON mp.player_id = p.id AND mp.created_at > NOW() - INTERVAL '30 days'
    WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
    GROUP BY p.id
  )
  SELECT 
    ua.engagement_level::text,
    COUNT(*)::bigint AS user_count,
    CASE WHEN total_users > 0 
      THEN ROUND((COUNT(*)::numeric / total_users::numeric) * 100, 2)
      ELSE 0 
    END AS percentage
  FROM user_activity ua
  GROUP BY ua.engagement_level
  ORDER BY 
    CASE ua.engagement_level
      WHEN 'power_user' THEN 1
      WHEN 'active' THEN 2
      WHEN 'casual' THEN 3
      ELSE 4
    END;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_feature_adoption(p_start_date date, p_end_date date)
 RETURNS TABLE(feature_name text, users_count bigint, adoption_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_users bigint;
BEGIN
  -- Get total active users in period
  SELECT COUNT(DISTINCT p.id) INTO total_users
  FROM player p
  WHERE p.created_at::date <= p_end_date
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo);
  
  RETURN QUERY
  SELECT * FROM (
    -- Match Creation
    SELECT 
      'match_creation'::text AS feature_name,
      COUNT(DISTINCT m.created_by)::bigint AS users_count,
      CASE WHEN total_users > 0 
        THEN ROUND((COUNT(DISTINCT m.created_by)::numeric / total_users::numeric) * 100, 2)
        ELSE 0 
      END AS adoption_rate
    FROM match m
    WHERE m.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = m.created_by AND d.is_demo)
    
    UNION ALL
    
    -- Messaging
    SELECT 
      'messaging'::text,
      COUNT(DISTINCT msg.sender_id)::bigint,
      CASE WHEN total_users > 0 
        THEN ROUND((COUNT(DISTINCT msg.sender_id)::numeric / total_users::numeric) * 100, 2)
        ELSE 0 
      END
    FROM message msg
    WHERE msg.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = msg.sender_id AND d.is_demo)
    
    UNION ALL
    
    -- Player Directory (favorites)
    SELECT 
      'player_directory'::text,
      COUNT(DISTINCT pf.player_id)::bigint,
      CASE WHEN total_users > 0 
        THEN ROUND((COUNT(DISTINCT pf.player_id)::numeric / total_users::numeric) * 100, 2)
        ELSE 0 
      END
    FROM player_favorite pf
    WHERE pf.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = pf.player_id AND d.is_demo)
    
    UNION ALL
    
    -- Networks/Groups
    SELECT 
      'networks'::text,
      COUNT(DISTINCT nm.player_id)::bigint,
      CASE WHEN total_users > 0 
        THEN ROUND((COUNT(DISTINCT nm.player_id)::numeric / total_users::numeric) * 100, 2)
        ELSE 0 
      END
    FROM network_member nm
    WHERE nm.joined_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = nm.player_id AND d.is_demo)
    
    UNION ALL
    
    -- Rating Verification
    SELECT 
      'rating_verification'::text,
      COUNT(DISTINCT rp.player_rating_score_id)::bigint,
      CASE WHEN total_users > 0 
        THEN ROUND((COUNT(DISTINCT rp.player_rating_score_id)::numeric / total_users::numeric) * 100, 2)
        ELSE 0 
      END
    FROM rating_proof rp
    WHERE rp.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.player_rating_score prs JOIN public.profile d ON d.id = prs.player_id WHERE prs.id = rp.player_rating_score_id AND d.is_demo)
    
    UNION ALL
    
    -- Match Sharing
    SELECT 
      'match_sharing'::text,
      COUNT(DISTINCT ms.shared_by)::bigint,
      CASE WHEN total_users > 0 
        THEN ROUND((COUNT(DISTINCT ms.shared_by)::numeric / total_users::numeric) * 100, 2)
        ELSE 0 
      END
    FROM match_share ms
    WHERE ms.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ms.shared_by AND d.is_demo)
  ) features
  ORDER BY adoption_rate DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_retention_cohort(p_cohort_weeks integer DEFAULT 12)
 RETURNS TABLE(cohort_week date, week_number integer, retained_users bigint, retention_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  WITH cohort_users AS (
    -- Get users grouped by registration week
    SELECT 
      date_trunc('week', p.created_at)::date AS registration_week,
      p.id AS player_id
    FROM player p
    WHERE p.created_at >= NOW() - (p_cohort_weeks || ' weeks')::interval
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
  ),
  activity_weeks AS (
    -- Track activity per week
    SELECT 
      cu.registration_week,
      cu.player_id,
      EXTRACT(WEEK FROM m.created_at) - EXTRACT(WEEK FROM cu.registration_week) AS weeks_since_registration
    FROM cohort_users cu
    LEFT JOIN match_participant mp ON mp.player_id = cu.player_id
    LEFT JOIN match m ON m.id = mp.match_id
    WHERE m.created_at IS NULL OR m.created_at >= cu.registration_week
  ),
  cohort_size AS (
    SELECT 
      registration_week,
      COUNT(DISTINCT player_id) AS total_users
    FROM cohort_users
    GROUP BY registration_week
  )
  SELECT 
    cs.registration_week AS cohort_week,
    COALESCE(aw.weeks_since_registration, 0)::int AS week_number,
    COUNT(DISTINCT aw.player_id) AS retained_users,
    ROUND((COUNT(DISTINCT aw.player_id)::numeric / NULLIF(cs.total_users, 0)) * 100, 2) AS retention_rate
  FROM cohort_size cs
  LEFT JOIN activity_weeks aw ON aw.registration_week = cs.registration_week
  WHERE aw.weeks_since_registration >= 0 AND aw.weeks_since_registration < p_cohort_weeks
  GROUP BY cs.registration_week, aw.weeks_since_registration, cs.total_users
  ORDER BY cs.registration_week DESC, aw.weeks_since_registration;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_onboarding_funnel(p_days integer DEFAULT 30)
 RETURNS TABLE(screen_name text, total_views bigint, completions bigint, completion_rate numeric, avg_time_seconds numeric)
 LANGUAGE plpgsql
 STABLE
AS $function$
BEGIN
  RETURN QUERY
  SELECT
    oa.screen_name,
    COUNT(*)::bigint as total_views,
    COUNT(*) FILTER (WHERE oa.completed = true)::bigint as completions,
    ROUND(
      (COUNT(*) FILTER (WHERE oa.completed = true)::numeric / NULLIF(COUNT(*), 0) * 100), 
      2
    ) as completion_rate,
    ROUND(AVG(oa.time_spent_seconds)::numeric, 2) as avg_time_seconds
  FROM onboarding_analytics oa
  WHERE oa.entered_at >= CURRENT_DATE - p_days
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = oa.player_id AND d.is_demo)
  GROUP BY oa.screen_name
  ORDER BY 
    CASE oa.screen_name
      WHEN 'welcome' THEN 1
      WHEN 'personal_info' THEN 2
      WHEN 'sport_selection' THEN 3
      WHEN 'skill_level' THEN 4
      WHEN 'availability' THEN 5
      WHEN 'location' THEN 6
      WHEN 'complete' THEN 7
      ELSE 8
    END;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_onboarding_funnel(p_start_date date, p_end_date date)
 RETURNS TABLE(step_name text, users_count bigint, completion_rate numeric, avg_time_seconds numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  WITH funnel_steps AS (
    -- Step 1: Account Created
    SELECT 
      'account_created' AS step,
      1 AS step_order,
      COUNT(*) AS user_count,
      NULL::numeric AS avg_time
    FROM player p
    WHERE p.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
    
    UNION ALL
    
    -- Step 2: Email Verified (check profile table)
    SELECT 
      'email_verified' AS step,
      2 AS step_order,
      COUNT(DISTINCT p.id) AS user_count,
      AVG(EXTRACT(EPOCH FROM (pr.updated_at - p.created_at)))::numeric AS avg_time
    FROM player p
    JOIN profile pr ON pr.id = p.id
    WHERE p.created_at::date BETWEEN p_start_date AND p_end_date
      AND pr.email_verified = true
      AND NOT pr.is_demo
    
    UNION ALL
    
    -- Step 3: Profile Completed (has basic info filled)
    SELECT 
      'profile_completed' AS step,
      3 AS step_order,
      COUNT(DISTINCT p.id) AS user_count,
      NULL::numeric AS avg_time
    FROM player p
    JOIN profile pr ON pr.id = p.id
    WHERE p.created_at::date BETWEEN p_start_date AND p_end_date
      AND pr.first_name IS NOT NULL
      AND pr.last_name IS NOT NULL
      AND pr.birth_date IS NOT NULL
      AND NOT pr.is_demo
    
    UNION ALL
    
    -- Step 4: Sport Added (has at least one sport)
    SELECT 
      'sport_added' AS step,
      4 AS step_order,
      COUNT(DISTINCT ps.player_id) AS user_count,
      NULL::numeric AS avg_time
    FROM player_sport ps
    JOIN player p ON p.id = ps.player_id
    WHERE p.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
    
    UNION ALL
    
    -- Step 5: First Match (participated in at least one match)
    SELECT 
      'first_match' AS step,
      5 AS step_order,
      COUNT(DISTINCT mp.player_id) AS user_count,
      NULL::numeric AS avg_time
    FROM match_participant mp
    JOIN player p ON p.id = mp.player_id
    WHERE p.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
  ),
  total_created AS (
    SELECT COALESCE(user_count, 0) AS total
    FROM funnel_steps
    WHERE step = 'account_created'
  )
  SELECT 
    fs.step::text AS step_name,
    fs.user_count AS users_count,
    CASE 
      WHEN tc.total > 0 THEN ROUND((fs.user_count::numeric / tc.total::numeric) * 100, 2)
      ELSE 0
    END AS completion_rate,
    ROUND(fs.avg_time, 0) AS avg_time_seconds
  FROM funnel_steps fs
  CROSS JOIN total_created tc
  ORDER BY fs.step_order;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_sport_distribution(p_start_date date DEFAULT NULL::date, p_end_date date DEFAULT NULL::date)
 RETURNS TABLE(sport_id uuid, sport_name text, user_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total bigint;
BEGIN
  -- Get total count first
  SELECT COUNT(DISTINCT ps.player_id) INTO v_total
  FROM player_sport ps
  JOIN player p ON p.id = ps.player_id
  WHERE (p_start_date IS NULL OR p.created_at::date >= p_start_date)
    AND (p_end_date IS NULL OR p.created_at::date <= p_end_date)
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo);
    
  RETURN QUERY
  SELECT 
    s.id AS sport_id,
    s.name AS sport_name,
    COUNT(DISTINCT ps.player_id) AS user_count,
    CASE 
      WHEN v_total > 0 
      THEN ROUND((COUNT(DISTINCT ps.player_id)::numeric / v_total::numeric) * 100, 2)
      ELSE 0
    END AS percentage
  FROM sport s
  LEFT JOIN player_sport ps ON ps.sport_id = s.id
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
  LEFT JOIN player p ON p.id = ps.player_id
  WHERE (p_start_date IS NULL OR p.created_at::date >= p_start_date)
    AND (p_end_date IS NULL OR p.created_at::date <= p_end_date)
  GROUP BY s.id, s.name
  ORDER BY COUNT(DISTINCT ps.player_id) DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_sport_distribution()
 RETURNS TABLE(sport_id uuid, sport_name text, player_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  WITH sport_counts AS (
    SELECT 
      s.id,
      s.name::text AS s_name,
      COUNT(DISTINCT ps.player_id) AS p_count
    FROM sport s
    LEFT JOIN player_sport ps ON ps.sport_id = s.id AND ps.is_active = true
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
    WHERE s.is_active = true
    GROUP BY s.id, s.name
  ),
  total AS (
    SELECT COALESCE(SUM(p_count), 0) AS total_players FROM sport_counts
  )
  SELECT 
    sc.id AS sport_id,
    sc.s_name AS sport_name,
    sc.p_count AS player_count,
    CASE 
      WHEN t.total_players > 0 
      THEN ROUND((sc.p_count::numeric / t.total_players::numeric) * 100, 2)
      ELSE 0::numeric
    END AS percentage
  FROM sport_counts sc
  CROSS JOIN total t
  ORDER BY sc.p_count DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_sport_popularity()
 RETURNS TABLE(sport_id uuid, sport_name text, player_count bigint, match_count bigint, active_last_30_days bigint, percentage numeric, growth_percent numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE 
  total_players bigint;
BEGIN
  SELECT COALESCE(COUNT(DISTINCT ps.player_id), 0) INTO total_players
  FROM player_sport ps WHERE ps.is_active = true
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo);
  
  RETURN QUERY
  WITH current_period AS (
    SELECT 
      s.id,
      s.name::text AS s_name,
      COUNT(DISTINCT ps.player_id) AS p_count,
      COUNT(DISTINCT m.id) AS m_count,
      COUNT(DISTINCT CASE WHEN m.created_at > NOW() - INTERVAL '30 days' THEN m.id END) AS active_30
    FROM sport s
    LEFT JOIN player_sport ps ON ps.sport_id = s.id AND ps.is_active = true
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
    LEFT JOIN match m ON m.sport_id = s.id
    WHERE s.is_active = true
    GROUP BY s.id, s.name
  ),
  previous_period AS (
    SELECT 
      s.id,
      COUNT(DISTINCT ps.player_id) AS prev_count
    FROM sport s
    LEFT JOIN player_sport ps ON ps.sport_id = s.id 
      AND ps.is_active = true
      AND ps.created_at < NOW() - INTERVAL '30 days'
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
    WHERE s.is_active = true
    GROUP BY s.id
  )
  SELECT 
    cp.id AS sport_id,
    cp.s_name AS sport_name,
    cp.p_count AS player_count,
    cp.m_count AS match_count,
    cp.active_30 AS active_last_30_days,
    CASE 
      WHEN total_players > 0 
      THEN ROUND((cp.p_count::numeric / total_players::numeric) * 100, 2)
      ELSE 0::numeric
    END AS percentage,
    CASE 
      WHEN COALESCE(pp.prev_count, 0) > 0 
      THEN ROUND(((cp.p_count - COALESCE(pp.prev_count, 0))::numeric / pp.prev_count::numeric) * 100, 2)
      ELSE 0::numeric
    END AS growth_percent
  FROM current_period cp
  LEFT JOIN previous_period pp ON pp.id = cp.id
  ORDER BY cp.p_count DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_sport_activity_comparison(p_start_date date DEFAULT ((CURRENT_DATE - '30 days'::interval))::date, p_end_date date DEFAULT CURRENT_DATE)
 RETURNS TABLE(sport_id uuid, sport_name text, total_matches bigint, matches_completed bigint, unique_players bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    s.id AS sport_id,
    s.name::text AS sport_name,
    COUNT(DISTINCT m.id)::bigint AS total_matches,
    COUNT(DISTINCT m.id) FILTER (WHERE m.closed_at IS NOT NULL)::bigint AS matches_completed,
    COUNT(DISTINCT mp.player_id)::bigint AS unique_players
  FROM sport s
  LEFT JOIN match m ON m.sport_id = s.id 
    AND m.created_at::date BETWEEN p_start_date AND p_end_date
  LEFT JOIN match_participant mp ON mp.match_id = m.id
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = mp.player_id AND d.is_demo)
  WHERE s.is_active = true
  GROUP BY s.id, s.name
  ORDER BY total_matches DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_sport_growth_trends(p_start_date date DEFAULT ((CURRENT_DATE - '30 days'::interval))::date, p_end_date date DEFAULT CURRENT_DATE, p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(trend_date date, sport_id uuid, sport_name text, new_players bigint, new_matches bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  WITH date_series AS (
    SELECT d::date AS series_date
    FROM generate_series(p_start_date::timestamp, p_end_date::timestamp, '1 day'::interval) AS d
  ),
  daily_data AS (
    SELECT 
      ds.series_date,
      s.id AS s_id,
      s.name::text AS s_name,
      COUNT(DISTINCT ps.id) FILTER (WHERE ps.created_at::date = ds.series_date) AS daily_players,
      COUNT(DISTINCT m.id) FILTER (WHERE m.created_at::date = ds.series_date) AS daily_matches
    FROM date_series ds
    CROSS JOIN sport s
    LEFT JOIN player_sport ps ON ps.sport_id = s.id 
      AND ps.created_at::date BETWEEN p_start_date AND p_end_date
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = ps.player_id AND d.is_demo)
    LEFT JOIN match m ON m.sport_id = s.id 
      AND m.created_at::date BETWEEN p_start_date AND p_end_date
    WHERE s.is_active = true
      AND (p_sport_id IS NULL OR s.id = p_sport_id)
    GROUP BY ds.series_date, s.id, s.name
  )
  SELECT 
    dd.series_date AS trend_date,
    dd.s_id AS sport_id,
    dd.s_name AS sport_name,
    COALESCE(dd.daily_players, 0)::bigint AS new_players,
    COALESCE(dd.daily_matches, 0)::bigint AS new_matches
  FROM daily_data dd
  ORDER BY dd.series_date, dd.s_name;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_rating_distribution(p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(rating_label text, player_count bigint, certified_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_players bigint;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin(auth.uid()) THEN
    RAISE EXCEPTION 'admin only' USING ERRCODE = '42501';
  END IF;
  SELECT COUNT(DISTINCT prs.player_id) INTO total_players
  FROM player_rating_score prs
  JOIN rating_score rs ON rs.id = prs.rating_score_id
  JOIN rating_system rsys ON rsys.id = rs.rating_system_id
  WHERE (p_sport_id IS NULL OR rsys.sport_id = p_sport_id)
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = prs.player_id AND d.is_demo);
  
  RETURN QUERY
  SELECT 
    rs.label::text AS rating_label,
    COUNT(DISTINCT prs.player_id)::bigint AS player_count,
    COUNT(DISTINCT prs.player_id) FILTER (WHERE prs.is_certified)::bigint AS certified_count,
    CASE WHEN total_players > 0 
      THEN ROUND((COUNT(DISTINCT prs.player_id)::numeric / total_players::numeric) * 100, 2)
      ELSE 0 
    END AS percentage
  FROM rating_score rs
  JOIN rating_system rsys ON rsys.id = rs.rating_system_id
  LEFT JOIN player_rating_score prs ON prs.rating_score_id = rs.id
    AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = prs.player_id AND d.is_demo)
  WHERE (p_sport_id IS NULL OR rsys.sport_id = p_sport_id)
    AND rsys.is_active = true
  GROUP BY rs.label, rs.value
  ORDER BY rs.value;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_certification_funnel()
 RETURNS TABLE(step_name text, users_count bigint, completion_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_with_ratings bigint;
BEGIN
  SELECT COUNT(DISTINCT player_id) INTO total_with_ratings FROM player_rating_score
  WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_rating_score.player_id AND d.is_demo);
  
  RETURN QUERY
  WITH funnel_data AS (
    -- Self-Declared (all with ratings)
    SELECT 
      'self_declared'::text AS sname,
      total_with_ratings::bigint AS ucount,
      100.00::numeric AS crate,
      1 AS sort_order
    
    UNION ALL
    
    -- Proof Submitted
    SELECT 
      'proof_submitted'::text,
      COUNT(DISTINCT prs.player_id)::bigint,
      CASE WHEN total_with_ratings > 0 
        THEN ROUND((COUNT(DISTINCT prs.player_id)::numeric / total_with_ratings::numeric) * 100, 2)
        ELSE 0 
      END,
      2
    FROM player_rating_score prs
    WHERE EXISTS (SELECT 1 FROM rating_proof rp WHERE rp.player_rating_score_id = prs.id)
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = prs.player_id AND d.is_demo)
    
    UNION ALL
    
    -- Proof Approved
    SELECT 
      'proof_approved'::text,
      COUNT(DISTINCT prs.player_id)::bigint,
      CASE WHEN total_with_ratings > 0 
        THEN ROUND((COUNT(DISTINCT prs.player_id)::numeric / total_with_ratings::numeric) * 100, 2)
        ELSE 0 
      END,
      3
    FROM player_rating_score prs
    WHERE prs.approved_proofs_count > 0
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = prs.player_id AND d.is_demo)
    
    UNION ALL
    
    -- Peer Verified
    SELECT 
      'peer_verified'::text,
      COUNT(DISTINCT prs.player_id)::bigint,
      CASE WHEN total_with_ratings > 0 
        THEN ROUND((COUNT(DISTINCT prs.player_id)::numeric / total_with_ratings::numeric) * 100, 2)
        ELSE 0 
      END,
      4
    FROM player_rating_score prs
    WHERE prs.peer_evaluation_count > 0
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = prs.player_id AND d.is_demo)
    
    UNION ALL
    
    -- Fully Certified
    SELECT 
      'fully_certified'::text,
      COUNT(DISTINCT prs.player_id)::bigint,
      CASE WHEN total_with_ratings > 0 
        THEN ROUND((COUNT(DISTINCT prs.player_id)::numeric / total_with_ratings::numeric) * 100, 2)
        ELSE 0 
      END,
      5
    FROM player_rating_score prs
    WHERE prs.is_certified = true
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = prs.player_id AND d.is_demo)
  )
  SELECT 
    fd.sname AS step_name,
    fd.ucount AS users_count,
    fd.crate AS completion_rate
  FROM funnel_data fd
  ORDER BY fd.sort_order;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_reputation_distribution()
 RETURNS TABLE(tier text, user_count bigint, percentage numeric, avg_score numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_users bigint;
BEGIN
  SELECT COUNT(*) INTO total_users FROM player_reputation
  WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = player_reputation.player_id AND d.is_demo);
  
  RETURN QUERY
  SELECT 
    pr.reputation_tier::text AS tier,
    COUNT(*)::bigint AS user_count,
    CASE WHEN total_users > 0 
      THEN ROUND((COUNT(*)::numeric / total_users::numeric) * 100, 2)
      ELSE 0 
    END AS percentage,
    ROUND(AVG(pr.reputation_score), 1) AS avg_score
  FROM player_reputation pr
  WHERE NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = pr.player_id AND d.is_demo)
  GROUP BY pr.reputation_tier
  ORDER BY MIN(pr.reputation_score) DESC;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_utm_signup_stats(p_days integer DEFAULT 30)
 RETURNS TABLE(utm_source text, utm_medium text, utm_campaign text, signups bigint, matches_created bigint, matches_played bigint, match_creators bigint, match_players bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_since timestamptz := now() - make_interval(days => GREATEST(p_days, 1));
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.admin WHERE id = auth.uid()) THEN
    RETURN;
  END IF;

  RETURN QUERY
  WITH cohort AS (
    SELECT
      p.id,
      COALESCE(p.utm_source,   '(none)') AS u_source,
      COALESCE(p.utm_medium,   '(none)') AS u_medium,
      COALESCE(p.utm_campaign, '(none)') AS u_campaign
    FROM public.profile p
    WHERE p.created_at >= v_since
      AND NOT p.is_demo
      AND (p.utm_source IS NOT NULL
           OR p.utm_medium IS NOT NULL
           OR p.utm_campaign IS NOT NULL)
  ),
  match_created AS (
    SELECT m.created_by AS player_id, COUNT(*)::bigint AS n
    FROM public.match m
    WHERE m.created_at >= v_since
    GROUP BY m.created_by
  ),
  match_played AS (
    SELECT mp.player_id, COUNT(DISTINCT mp.match_id)::bigint AS n
    FROM public.match_participant mp
    JOIN public.match_result mr ON mr.match_id = mp.match_id
    WHERE mr.created_at >= v_since
    GROUP BY mp.player_id
  )
  -- cohort LEFT JOIN the two per-player aggregates yields exactly one row per
  -- cohort player, so COUNT(*) FILTER (...) counts distinct players, never the
  -- match fan-out.
  SELECT
    c.u_source AS utm_source,
    c.u_medium AS utm_medium,
    c.u_campaign AS utm_campaign,
    COUNT(*)::bigint AS signups,
    COALESCE(SUM(mc.n), 0)::bigint AS matches_created,
    COALESCE(SUM(mp.n), 0)::bigint AS matches_played,
    COUNT(*) FILTER (WHERE mc.n IS NOT NULL)::bigint AS match_creators,
    COUNT(*) FILTER (WHERE mp.n IS NOT NULL)::bigint AS match_players
  FROM cohort c
  LEFT JOIN match_created mc ON mc.player_id = c.id
  LEFT JOIN match_played  mp ON mp.player_id = c.id
  GROUP BY c.u_source, c.u_medium, c.u_campaign
  ORDER BY signups DESC, c.u_campaign;
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_utm_totals_with_comparison(p_days integer DEFAULT 7)
 RETURNS TABLE(current_signups bigint, current_total_signups bigint, current_matches_created bigint, current_matches_played bigint, previous_signups bigint, previous_total_signups bigint, previous_matches_created bigint, previous_matches_played bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
#variable_conflict use_column
DECLARE
  v_days       integer     := GREATEST(p_days, 1);
  v_now        timestamptz := now();
  v_cur_start  timestamptz := v_now - make_interval(days => v_days);
  v_prev_start timestamptz := v_now - make_interval(days => v_days * 2);
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.admin WHERE id = auth.uid()) THEN
    RETURN;
  END IF;

  RETURN QUERY
  WITH cohort_current AS (
    SELECT p.id FROM public.profile p
    WHERE p.created_at >= v_cur_start
      AND NOT p.is_demo
      AND (p.utm_source IS NOT NULL
           OR p.utm_medium IS NOT NULL
           OR p.utm_campaign IS NOT NULL)
  ),
  cohort_previous AS (
    SELECT p.id FROM public.profile p
    WHERE p.created_at >= v_prev_start AND p.created_at < v_cur_start
      AND NOT p.is_demo
      AND (p.utm_source IS NOT NULL
           OR p.utm_medium IS NOT NULL
           OR p.utm_campaign IS NOT NULL)
  ),
  -- Pre-aggregate per-player match counts so the cohort join doesn't
  -- multiply rows. Same pattern as get_utm_signup_stats.
  cur_match_created AS (
    SELECT m.created_by AS player_id, COUNT(*)::bigint AS n
    FROM public.match m
    WHERE m.created_at >= v_cur_start
    GROUP BY m.created_by
  ),
  cur_match_played AS (
    SELECT mp.player_id, COUNT(DISTINCT mp.match_id)::bigint AS n
    FROM public.match_participant mp
    JOIN public.match_result mr ON mr.match_id = mp.match_id
    WHERE mr.created_at >= v_cur_start
    GROUP BY mp.player_id
  ),
  prev_match_created AS (
    SELECT m.created_by AS player_id, COUNT(*)::bigint AS n
    FROM public.match m
    WHERE m.created_at >= v_prev_start AND m.created_at < v_cur_start
    GROUP BY m.created_by
  ),
  prev_match_played AS (
    SELECT mp.player_id, COUNT(DISTINCT mp.match_id)::bigint AS n
    FROM public.match_participant mp
    JOIN public.match_result mr ON mr.match_id = mp.match_id
    WHERE mr.created_at >= v_prev_start AND mr.created_at < v_cur_start
    GROUP BY mp.player_id
  )
  SELECT
    -- current period
    (SELECT count(*)::bigint FROM cohort_current),
    (SELECT count(*)::bigint FROM public.profile WHERE created_at >= v_cur_start AND NOT is_demo),
    COALESCE((
      SELECT SUM(mc.n)::bigint
      FROM cohort_current c
      LEFT JOIN cur_match_created mc ON mc.player_id = c.id
    ), 0),
    COALESCE((
      SELECT SUM(mp.n)::bigint
      FROM cohort_current c
      LEFT JOIN cur_match_played mp ON mp.player_id = c.id
    ), 0),
    -- previous period
    (SELECT count(*)::bigint FROM cohort_previous),
    (SELECT count(*)::bigint FROM public.profile
      WHERE created_at >= v_prev_start AND created_at < v_cur_start AND NOT is_demo),
    COALESCE((
      SELECT SUM(mc.n)::bigint
      FROM cohort_previous c
      LEFT JOIN prev_match_created mc ON mc.player_id = c.id
    ), 0),
    COALESCE((
      SELECT SUM(mp.n)::bigint
      FROM cohort_previous c
      LEFT JOIN prev_match_played mp ON mp.player_id = c.id
    ), 0);
END;
$function$;


CREATE OR REPLACE FUNCTION public.get_discovery_fatigue(p_as_of timestamp with time zone DEFAULT now())
 RETURNS TABLE(dose_bucket text, players bigint, muted_push bigint, muted_pct numeric, app_push_off bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH dose AS (
    SELECT n.user_id, count(*) AS n
    FROM notification n
    WHERE n.type IN ('nearby_match_available', 'match_last_minute_spots')
      AND n.created_at <  p_as_of
      AND n.created_at >= p_as_of - INTERVAL '90 days'
    GROUP BY n.user_id
  ),
  base AS (
    SELECT
      COALESCE(d.n, 0) AS dose,
      EXISTS (
        SELECT 1 FROM notification_preference np
        WHERE np.user_id = p.id
          AND np.channel = 'push'
          AND np.enabled = false
          AND np.notification_type IN ('nearby_match_available', 'match_last_minute_spots')
          AND np.created_at < p_as_of
      ) AS muted,
      NOT COALESCE(p.push_notifications_enabled, true) AS app_off
    FROM player p
    LEFT JOIN dose d ON d.user_id = p.id
    WHERE p.created_at < p_as_of
      AND NOT EXISTS (SELECT 1 FROM public.profile d WHERE d.id = p.id AND d.is_demo)
  )
  SELECT
    CASE WHEN dose = 0  THEN 'a: never pushed'
         WHEN dose <= 8  THEN 'b: 1-8'
         WHEN dose <= 30 THEN 'c: 9-30'
         WHEN dose <= 80 THEN 'd: 31-80'
         ELSE 'e: 80+' END,
    count(*),
    count(*) FILTER (WHERE muted),
    round(100.0 * count(*) FILTER (WHERE muted) / nullif(count(*), 0), 1),
    count(*) FILTER (WHERE app_off)
  FROM base
  GROUP BY 1
  ORDER BY 1;
$function$;


CREATE OR REPLACE FUNCTION public.snapshot_discovery_fatigue(p_as_of timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_n integer;
  v_date date := (p_as_of AT TIME ZONE 'America/Toronto')::date;
BEGIN
  DELETE FROM analytics_snapshot
   WHERE snapshot_date = v_date AND metric_type = 'discovery_fatigue';

  WITH f AS (SELECT * FROM public.get_discovery_fatigue(p_as_of)),
  agg AS (
    SELECT
      sum(players)                                        AS players,
      sum(muted_push)                                     AS muted,
      sum(players)    FILTER (WHERE dose_bucket > 'c')    AS heavy_players,
      sum(muted_push) FILTER (WHERE dose_bucket > 'c')    AS heavy_muted,
      sum(players)    FILTER (WHERE dose_bucket IN ('b: 1-8','c: 9-30')) AS light_players,
      sum(muted_push) FILTER (WHERE dose_bucket IN ('b: 1-8','c: 9-30')) AS light_muted
    FROM f
  )
  INSERT INTO analytics_snapshot (snapshot_date, sport_id, metric_type, metric_name, metric_value)
  SELECT v_date, NULL, 'discovery_fatigue', m.name, m.val
  FROM agg
  CROSS JOIN LATERAL (VALUES
    ('muted_pct_overall', COALESCE(round(100.0 * agg.muted       / nullif(agg.players, 0), 2), 0)),
    ('muted_pct_heavy',   COALESCE(round(100.0 * agg.heavy_muted / nullif(agg.heavy_players, 0), 2), 0)),
    ('muted_pct_light',   COALESCE(round(100.0 * agg.light_muted / nullif(agg.light_players, 0), 2), 0)),
    ('muted_players',     COALESCE(agg.muted, 0)::numeric),
    ('tracked_players',   COALESCE(agg.players, 0)::numeric)
  ) m(name, val)
  -- Skip dates with no players at all: a 0% rate over an empty denominator is
  -- not a data point, and metric_value is NOT NULL.
  WHERE COALESCE(agg.players, 0) > 0;

  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END;
$function$;


