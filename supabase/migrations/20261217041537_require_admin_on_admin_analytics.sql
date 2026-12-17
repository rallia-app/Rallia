-- Admin analytics and tools returned data to any signed-in user: require an admin caller.
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION private.assert_admin()
 RETURNS void
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
  END IF;
END;
$function$;
REVOKE ALL ON FUNCTION private.assert_admin() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_admin_setting(p_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_value JSONB;
BEGIN
  PERFORM private.assert_admin();
  SELECT value INTO v_value
  FROM admin_settings
  WHERE key = p_key;
  
  RETURN v_value;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_audit_log_stats(p_days integer DEFAULT 7)
 RETURNS TABLE(total_actions bigint, actions_by_type jsonb, actions_by_admin jsonb, actions_by_severity jsonb, daily_counts jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH date_range AS (
    SELECT now() - (p_days || ' days')::interval as start_date
  ),
  logs AS (
    SELECT * FROM public.admin_audit_log
    WHERE created_at >= (SELECT start_date FROM date_range)
  ),
  by_type AS (
    SELECT jsonb_object_agg(action_type, cnt) as data
    FROM (
      SELECT action_type, count(*) as cnt
      FROM logs
      GROUP BY action_type
    ) t
  ),
  by_admin AS (
    SELECT jsonb_object_agg(
      COALESCE(p.first_name || ' ' || p.last_name, p.display_name, l.admin_id::text), 
      cnt
    ) as data
    FROM (
      SELECT admin_id, count(*) as cnt
      FROM logs
      GROUP BY admin_id
    ) l
    LEFT JOIN public.profile p ON p.id = l.admin_id
  ),
  by_severity AS (
    SELECT jsonb_object_agg(severity, cnt) as data
    FROM (
      SELECT severity, count(*) as cnt
      FROM logs
      GROUP BY severity
    ) t
  ),
  daily AS (
    SELECT jsonb_agg(
      jsonb_build_object('date', d, 'count', cnt)
      ORDER BY d
    ) as data
    FROM (
      SELECT date_trunc('day', created_at)::date as d, count(*) as cnt
      FROM logs
      GROUP BY date_trunc('day', created_at)::date
    ) t
  )
  SELECT 
    (SELECT count(*) FROM logs),
    COALESCE((SELECT data FROM by_type), '{}'::jsonb),
    COALESCE((SELECT data FROM by_admin), '{}'::jsonb),
    COALESCE((SELECT data FROM by_severity), '{}'::jsonb),
    COALESCE((SELECT data FROM daily), '[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_auto_invite_funnel(p_start_date date, p_end_date date, p_settle_hours integer DEFAULT 48, p_is_auto boolean DEFAULT true, p_bucket text DEFAULT 'total'::text)
 RETURNS TABLE(bucket_start date, sport_id uuid, sport_name text, matches_created bigint, invites_sent bigint, invites_settled bigint, invites_in_flight bigint, responded bigint, accepted bigint, declined bigint, time_suggested bigint, no_response bigint, requests_total bigint, requests_approved bigint, requests_refused bigint, requests_pending bigint, decline_reasons jsonb, median_response_hours numeric, no_response_expired bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
  v_settle_before timestamptz := now() - make_interval(hours => GREATEST(p_settle_hours, 0));
  v_bucket text := lower(coalesce(p_bucket, 'total'));
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH created AS (
    SELECT
      CASE v_bucket
        WHEN 'week' THEN date_trunc('week', m.created_at)::date
        WHEN 'day'  THEN m.created_at::date
      END AS bucket_start,
      m.sport_id,
      COUNT(*) AS n
    FROM match m
    WHERE (p_is_auto IS NULL OR m.is_auto_generated = p_is_auto)
      AND m.created_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY 1, m.sport_id
  ),
  invited AS (
    SELECT
      CASE v_bucket
        WHEN 'week' THEN date_trunc('week', mp.created_at)::date
        WHEN 'day'  THEN mp.created_at::date
      END AS bucket_start,
      m.sport_id,
      mp.status,
      mp.cancellation_reason,
      mp.created_at,
      mp.responded_at,
      mp.expired_at,
      (mp.created_at <= v_settle_before)                                                  AS is_settled,
      (mp.joined_at IS NOT NULL OR mp.status IN ('joined','left','kicked','waitlisted'))  AS is_accepted,
      (mp.status = 'declined')                                                            AS is_declined,
      EXISTS (
        SELECT 1 FROM match_time_suggestion ts
        WHERE ts.match_id = mp.match_id AND ts.suggester_id = mp.player_id
      )                                                                                   AS has_suggestion
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE (p_is_auto IS NULL OR m.is_auto_generated = p_is_auto)
      AND mp.is_host = false
      AND mp.requested_at IS NULL
      AND mp.status <> 'cancelled'
      AND mp.created_at::date BETWEEN p_start_date AND p_end_date
  ),
  invited_cat AS (
    SELECT
      i.*,
      (NOT i.is_accepted AND i.is_declined)                          AS cat_declined,
      (NOT i.is_accepted AND NOT i.is_declined AND i.has_suggestion) AS cat_suggested
    FROM invited i
  ),
  invited_agg AS (
    SELECT
      bucket_start,
      sport_id,
      COUNT(*)                                                              AS sent,
      COUNT(*) FILTER (WHERE is_settled)                                    AS settled,
      COUNT(*) FILTER (WHERE is_settled AND (is_accepted OR cat_declined OR cat_suggested)) AS responded,
      COUNT(*) FILTER (WHERE is_settled AND is_accepted)                    AS accepted,
      COUNT(*) FILTER (WHERE is_settled AND cat_declined)                   AS declined,
      COUNT(*) FILTER (WHERE is_settled AND cat_suggested)                  AS time_suggested,
      COUNT(*) FILTER (WHERE status = 'pending' AND expired_at IS NOT NULL) AS no_response_expired,
      percentile_cont(0.5) WITHIN GROUP (
        ORDER BY EXTRACT(epoch FROM (responded_at - created_at)) / 3600.0
      ) FILTER (WHERE responded_at IS NOT NULL)                             AS median_response_hours
    FROM invited_cat
    GROUP BY bucket_start, sport_id
  ),
  reasons AS (
    SELECT bucket_start,
           sport_id,
           COALESCE(cancellation_reason::text, 'unspecified') AS reason,
           COUNT(*) AS n
    FROM invited_cat
    WHERE cat_declined
    GROUP BY bucket_start, sport_id, COALESCE(cancellation_reason::text, 'unspecified')
  ),
  reasons_agg AS (
    SELECT bucket_start, sport_id, jsonb_object_agg(reason, n) AS decline_reasons
    FROM reasons
    GROUP BY bucket_start, sport_id
  ),
  requests AS (
    SELECT
      CASE v_bucket
        WHEN 'week' THEN date_trunc('week', mp.requested_at)::date
        WHEN 'day'  THEN mp.requested_at::date
      END AS bucket_start,
      m.sport_id,
      COUNT(*)                                          AS total,
      COUNT(*) FILTER (WHERE mp.joined_at IS NOT NULL)  AS approved,
      COUNT(*) FILTER (WHERE mp.status = 'refused')     AS refused,
      COUNT(*) FILTER (WHERE mp.status = 'requested')   AS pending
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE (p_is_auto IS NULL OR m.is_auto_generated = p_is_auto)
      AND mp.requested_at IS NOT NULL
      AND mp.requested_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY 1, m.sport_id
  ),
  buckets AS (
    SELECT bucket_start, sport_id FROM created
    UNION SELECT bucket_start, sport_id FROM invited_agg
    UNION SELECT bucket_start, sport_id FROM requests
  )
  SELECT
    b.bucket_start,
    b.sport_id,
    s.display_name::text                                  AS sport_name,
    COALESCE(c.n, 0)::bigint                              AS matches_created,
    COALESCE(ia.sent, 0)::bigint                          AS invites_sent,
    COALESCE(ia.settled, 0)::bigint                       AS invites_settled,
    COALESCE(ia.sent - ia.settled, 0)::bigint             AS invites_in_flight,
    COALESCE(ia.responded, 0)::bigint                     AS responded,
    COALESCE(ia.accepted, 0)::bigint                      AS accepted,
    COALESCE(ia.declined, 0)::bigint                      AS declined,
    COALESCE(ia.time_suggested, 0)::bigint                AS time_suggested,
    COALESCE(ia.settled - ia.responded, 0)::bigint        AS no_response,
    COALESCE(rq.total, 0)::bigint                         AS requests_total,
    COALESCE(rq.approved, 0)::bigint                      AS requests_approved,
    COALESCE(rq.refused, 0)::bigint                       AS requests_refused,
    COALESCE(rq.pending, 0)::bigint                       AS requests_pending,
    COALESCE(ra.decline_reasons, '{}'::jsonb)             AS decline_reasons,
    ROUND(ia.median_response_hours::numeric, 1)           AS median_response_hours,
    COALESCE(ia.no_response_expired, 0)::bigint           AS no_response_expired
  FROM buckets b
  INNER JOIN sport s ON s.id = b.sport_id
  LEFT JOIN created c
    ON c.sport_id = b.sport_id AND c.bucket_start IS NOT DISTINCT FROM b.bucket_start
  LEFT JOIN invited_agg ia
    ON ia.sport_id = b.sport_id AND ia.bucket_start IS NOT DISTINCT FROM b.bucket_start
  LEFT JOIN reasons_agg ra
    ON ra.sport_id = b.sport_id AND ra.bucket_start IS NOT DISTINCT FROM b.bucket_start
  LEFT JOIN requests rq
    ON rq.sport_id = b.sport_id AND rq.bucket_start IS NOT DISTINCT FROM b.bucket_start
  ORDER BY b.bucket_start NULLS FIRST, s.display_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_ban_statistics()
 RETURNS TABLE(total_active_bans bigint, temporary_bans bigint, permanent_bans bigint, bans_this_month bigint, recidivism_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH ban_stats AS (
    SELECT 
      COUNT(*) FILTER (WHERE pb.is_active) AS active_count,
      COUNT(*) FILTER (WHERE pb.is_active AND pb.ban_type = 'temporary') AS temp_count,
      COUNT(*) FILTER (WHERE pb.is_active AND pb.ban_type = 'permanent') AS perm_count,
      COUNT(*) FILTER (WHERE pb.created_at >= DATE_TRUNC('month', NOW())) AS this_month
    FROM player_ban pb
  ),
  repeat_offenders AS (
    SELECT 
      player_id,
      COUNT(*) AS ban_count
    FROM player_ban
    GROUP BY player_id
    HAVING COUNT(*) > 1
  )
  SELECT 
    bs.active_count::bigint AS total_active_bans,
    bs.temp_count::bigint AS temporary_bans,
    bs.perm_count::bigint AS permanent_bans,
    bs.this_month::bigint AS bans_this_month,
    CASE WHEN (SELECT COUNT(DISTINCT player_id) FROM player_ban) > 0 
      THEN ROUND((SELECT COUNT(*)::numeric FROM repeat_offenders) / 
                 (SELECT COUNT(DISTINCT player_id)::numeric FROM player_ban) * 100, 2)
      ELSE 0 
    END AS recidivism_rate
  FROM ban_stats bs;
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
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_compat_supply_snapshot()
 RETURNS TABLE(goal_bucket text, players bigint, density_mean numeric, density_median numeric, density_p25 numeric, density_p75 numeric, pct_zero_density numeric, compatible_mean numeric, compatible_median numeric, played_mean numeric, pct_played_any numeric, played_compatible_mean numeric, pct_played_compatible numeric, realization_pct numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET work_mem TO '64MB'
AS $function$
  SELECT private.assert_admin();
  with prof as (
    select ps.player_id, ps.sport_id, rs.value as rating
    from player_sport ps
    join player_rating_score prs on prs.id = ps.active_rating_score_id
    join rating_score rs on rs.id = prs.rating_score_id
    where ps.is_active
      and NOT EXISTS (SELECT 1 FROM public.profile dp WHERE dp.id = ps.player_id AND dp.is_demo)
  ),
  avail as (
    select player_id, array_agg(distinct (
      (case day when 'monday' then 0 when 'tuesday' then 1 when 'wednesday' then 2
                when 'thursday' then 3 when 'friday' then 4 when 'saturday' then 5
                when 'sunday' then 6 end) * 24 + hour_of_day)) as slots
    from player_availability where is_active group by player_id
  ),
  prof2 as (select p.*, a.slots from prof p join avail a on a.player_id = p.player_id),
  fav as (select distinct player_id, sport_id, facility_id from player_favorite_facility),
  goals as (
    select distinct on (player_id) player_id, frequency_goal as goal
    from player_weekly_checkin where frequency_goal is not null
    order by player_id, week_start_date desc
  ),
  goal_of as (
    select p.player_id, coalesce(g.goal, 1) as goal
    from (select distinct player_id from prof2) p left join goals g on g.player_id = p.player_id
  ),
  compat as (
    select distinct a.player_id p, b.player_id q
    from prof2 a
    join prof2 b on a.sport_id = b.sport_id and a.player_id <> b.player_id and a.rating = b.rating
    join fav fa on fa.player_id = a.player_id and fa.sport_id = a.sport_id
    join fav fb on fb.player_id = b.player_id and fb.sport_id = a.sport_id and fb.facility_id = fa.facility_id
  ),
  played as (
    select distinct mp1.player_id p, mp2.player_id q
    from match_participant mp1
    join match_participant mp2 on mp2.match_id = mp1.match_id and mp2.player_id <> mp1.player_id and mp2.status = 'joined'
    join match m on m.id = mp1.match_id
    where mp1.status = 'joined' and m.cancelled_at is null and m.match_date < current_date
  ),
  ps as (select player_id, unnest(slots) slot from prof2),
  pair_slots as (
    select c.p, sp.slot
    from compat c
    join ps sp on sp.player_id = c.p
    join ps sq on sq.player_id = c.q and sq.slot = sp.slot
  ),
  slot_overlap as (select p, slot, count(*) cnt from pair_slots group by p, slot),
  ranked as (select p, cnt, row_number() over (partition by p order by cnt desc) rk from slot_overlap),
  topn as (
    select r.p, sum(r.cnt) filter (where r.rk <= g.goal) sum_topn
    from ranked r join goal_of g on g.player_id = r.p group by r.p
  ),
  per_player as (
    select
      coalesce(g.goal::text, 'none') as bucket,
      coalesce(t.sum_topn, 0)::numeric / go.goal as avg_topn,
      (select count(*) from compat c where c.p = e.player_id) as compatible,
      (select count(*) from played pl where pl.p = e.player_id) as played_total,
      (select count(*) from compat c where c.p = e.player_id
         and exists (select 1 from played pl where pl.p = e.player_id and pl.q = c.q)) as played_compat
    from (select distinct player_id from prof2) e
    join goal_of go on go.player_id = e.player_id
    left join goals g on g.player_id = e.player_id
    left join topn t on t.p = e.player_id
  )
  select
    coalesce(bucket, 'all') as goal_bucket,
    count(*)::bigint as players,
    round(avg(avg_topn), 2) as density_mean,
    round(percentile_cont(0.5) within group (order by avg_topn)::numeric, 2) as density_median,
    round(percentile_cont(0.25) within group (order by avg_topn)::numeric, 2) as density_p25,
    round(percentile_cont(0.75) within group (order by avg_topn)::numeric, 2) as density_p75,
    round(100.0 * avg((avg_topn = 0)::int), 1) as pct_zero_density,
    round(avg(compatible), 1) as compatible_mean,
    round(percentile_cont(0.5) within group (order by compatible)::numeric, 1) as compatible_median,
    round(avg(played_total), 2) as played_mean,
    round(100.0 * avg((played_total > 0)::int), 1) as pct_played_any,
    round(avg(played_compat), 2) as played_compatible_mean,
    round(100.0 * avg((played_compat > 0)::int), 1) as pct_played_compatible,
    round(100.0 * sum(played_compat)::numeric / nullif(sum(compatible), 0), 2) as realization_pct
  from per_player
  group by grouping sets ((bucket), ())
  order by goal_bucket;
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
  PERFORM private.assert_admin();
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
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_feedback_sentiment()
 RETURNS TABLE(category text, bug_reports bigint, feature_requests bigint, open_count bigint, in_progress_count bigint, resolved_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT 
    f.module::text AS category,
    COUNT(*) FILTER (WHERE f.category = 'bug')::bigint AS bug_reports,
    COUNT(*) FILTER (WHERE f.category = 'feature')::bigint AS feature_requests,
    COUNT(*) FILTER (WHERE f.status IN ('new', 'reviewed'))::bigint AS open_count,
    COUNT(*) FILTER (WHERE f.status = 'in_progress')::bigint AS in_progress_count,
    COUNT(*) FILTER (WHERE f.status IN ('resolved', 'closed'))::bigint AS resolved_count
  FROM feedback f
  GROUP BY f.module
  ORDER BY (COUNT(*) FILTER (WHERE f.category = 'bug') + COUNT(*) FILTER (WHERE f.category = 'feature')) DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_fill_analytics(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, sport_id uuid, sport_name text, matches_created bigint, matches_filled bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH participant_counts AS (
    SELECT
      mp.match_id,
      COUNT(*) FILTER (WHERE mp.status = 'joined') AS joined_count
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE m.created_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY mp.match_id
  ),
  match_fill AS (
    SELECT
      m.id            AS match_id,
      m.created_at::date AS match_date,
      m.sport_id,
      s.display_name::text AS sport_name,
      CASE
        WHEN COALESCE(pc.joined_count, 0) >= CASE m.format
          WHEN 'doubles' THEN 4
          ELSE 2
        END THEN 1
        ELSE 0
      END AS is_filled
    FROM match m
    INNER JOIN sport s ON s.id = m.sport_id
    LEFT JOIN participant_counts pc ON pc.match_id = m.id
    WHERE m.created_at::date BETWEEN p_start_date AND p_end_date
      AND m.cancelled_at IS NULL
  )
  SELECT
    mf.match_date        AS date,
    mf.sport_id,
    mf.sport_name,
    COUNT(*)             AS matches_created,
    SUM(mf.is_filled)   AS matches_filled
  FROM match_fill mf
  GROUP BY mf.match_date, mf.sport_id, mf.sport_name
  ORDER BY mf.match_date, mf.sport_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_match_quality_analytics(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, sport_id uuid, sport_name text, is_auto_generated boolean, matches_created bigint, matches_filled bigint, matches_all_checked_in bigint, matches_all_feedback bigint, matches_played bigint, matches_quality bigint, matches_cancelled bigint, matches_mutual_cancel bigint, matches_fell_through bigint, matches_pending bigint, played_no_show bigint, played_late bigint, played_low_rating bigint, played_reported bigint, played_incomplete bigint, rating_sum bigint, rating_count bigint, feedback_expected bigint, feedback_present bigint, feedback_checked_in bigint, feedback_rated bigint, feedback_done bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH joined AS (
    SELECT
      mp.match_id,
      COUNT(*)                                                       AS joined_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS TRUE)                   AS present_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS FALSE)                  AS noshow_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS NULL)                   AS unknown_count,
      COUNT(*) FILTER (WHERE mp.was_late IS TRUE)                    AS late_count,
      COUNT(*) FILTER (WHERE mp.showed_up IS NOT NULL)               AS feedback_count,
      COUNT(*) FILTER (WHERE mp.checked_in_at IS NOT NULL)           AS checked_in_count,
      COUNT(*) FILTER (WHERE mp.feedback_completed IS TRUE)          AS feedback_done_count,
      COUNT(*) FILTER (WHERE mp.star_rating IS NOT NULL)             AS rating_count,
      COALESCE(SUM(mp.star_rating) FILTER (WHERE mp.star_rating IS NOT NULL), 0) AS rating_sum,
      AVG(mp.star_rating) FILTER (WHERE mp.star_rating IS NOT NULL)  AS avg_rating
    FROM match_participant mp
    INNER JOIN match m ON m.id = mp.match_id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
      AND mp.status = 'joined'
    GROUP BY mp.match_id
  ),
  reports AS (
    SELECT mr.match_id, COUNT(*) AS report_count
    FROM match_report mr
    INNER JOIN match m ON m.id = mr.match_id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
    GROUP BY mr.match_id
  ),
  per_match AS (
    SELECT
      m.match_date                                  AS date,
      m.sport_id,
      s.display_name::text                          AS sport_name,
      COALESCE(m.is_auto_generated, false)          AS is_auto_generated,
      COALESCE(j.joined_count, 0)                   AS jc,
      COALESCE(j.present_count, 0)                  AS pc,
      COALESCE(j.noshow_count, 0)                   AS nsc,
      COALESCE(j.unknown_count, 0)                  AS unk,
      COALESCE(j.late_count, 0)                     AS lc,
      COALESCE(j.feedback_count, 0)                 AS fbc,
      COALESCE(j.checked_in_count, 0)               AS cic,
      COALESCE(j.feedback_done_count, 0)            AS fdc,
      COALESCE(j.rating_count, 0)                   AS rc,
      COALESCE(j.rating_sum, 0)                     AS rs,
      j.avg_rating,
      COALESCE(r.report_count, 0)                   AS rep,
      (m.cancelled_at IS NOT NULL)                  AS is_cancelled,
      (m.closed_at IS NOT NULL)                     AS is_closed,
      (m.mutually_cancelled IS TRUE)                AS is_mutual,
      COALESCE(j.joined_count, 0) >= CASE m.format WHEN 'doubles' THEN 4 ELSE 2 END AS is_filled
    FROM match m
    INNER JOIN sport s ON s.id = m.sport_id
    LEFT JOIN joined j  ON j.match_id = m.id
    LEFT JOIN reports r ON r.match_id = m.id
    WHERE m.match_date BETWEEN p_start_date AND p_end_date
  ),
  flagged AS (
    SELECT
      pm.*,
      -- Single, mutually-exclusive lifecycle outcome (precedence top-to-bottom),
      -- so the buckets partition `created` exactly. Played requires is_filled so it
      -- stays a subset of Filled; any other closed match falls to fell_through.
      CASE
        WHEN pm.is_mutual                                     THEN 'mutual'
        WHEN pm.is_cancelled                                  THEN 'cancelled'
        WHEN pm.is_closed AND pm.is_filled AND pm.pc >= 2     THEN 'played'
        WHEN pm.is_closed                                     THEN 'fell_through'
        ELSE 'pending'  -- not cancelled, not yet closed (closure window not elapsed)
      END                                                                       AS outcome,
      -- Strict quality gates (only meaningful when outcome = 'played').
      (pm.nsc = 0 AND pm.unk = 0)                                                AS gate_attendance,
      (pm.lc = 0)                                                                AS gate_punctual,
      (pm.rc > 0 AND pm.avg_rating >= 4)                                         AS gate_rated,
      (pm.rep = 0)                                                               AS gate_clean
    FROM per_match pm
  )
  SELECT
    f.date,
    f.sport_id,
    f.sport_name,
    f.is_auto_generated,
    COUNT(*)                                                              AS matches_created,
    COUNT(*) FILTER (WHERE f.is_filled)                                   AS matches_filled,
    -- Confirmation milestones over filled matches (is_filled implies jc >= 2).
    COUNT(*) FILTER (WHERE f.is_filled AND f.cic = f.jc)                  AS matches_all_checked_in,
    COUNT(*) FILTER (WHERE f.is_filled AND f.fdc = f.jc)                  AS matches_all_feedback,
    COUNT(*) FILTER (WHERE f.outcome = 'played')                          AS matches_played,
    COUNT(*) FILTER (
      WHERE f.outcome = 'played' AND f.gate_attendance AND f.gate_punctual
        AND f.gate_rated AND f.gate_clean
    )                                                                     AS matches_quality,
    COUNT(*) FILTER (WHERE f.outcome = 'cancelled')                       AS matches_cancelled,
    COUNT(*) FILTER (WHERE f.outcome = 'mutual')                          AS matches_mutual_cancel,
    COUNT(*) FILTER (WHERE f.outcome = 'fell_through')                    AS matches_fell_through,
    COUNT(*) FILTER (WHERE f.outcome = 'pending')                         AS matches_pending,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.nsc > 0)                     AS played_no_show,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.lc > 0)                      AS played_late,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.rc > 0 AND f.avg_rating < 4) AS played_low_rating,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND f.rep > 0)                     AS played_reported,
    COUNT(*) FILTER (WHERE f.outcome = 'played' AND (f.unk > 0 OR f.rc = 0))       AS played_incomplete,
    COALESCE(SUM(f.rs) FILTER (WHERE f.outcome = 'played'), 0)::bigint    AS rating_sum,
    COALESCE(SUM(f.rc) FILTER (WHERE f.outcome = 'played'), 0)::bigint    AS rating_count,
    COALESCE(SUM(f.jc)  FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_expected,
    COALESCE(SUM(f.fbc) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_present,
    COALESCE(SUM(f.cic) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_checked_in,
    COALESCE(SUM(f.rc)  FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_rated,
    COALESCE(SUM(f.fdc) FILTER (WHERE f.outcome IN ('played', 'fell_through')), 0)::bigint AS feedback_done
  FROM flagged f
  GROUP BY f.date, f.sport_id, f.sport_name, f.is_auto_generated
  ORDER BY f.date, f.sport_name;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_network_growth(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, networks_created bigint, cumulative_networks bigint, members_joined bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH daily_networks AS (
    SELECT 
      n.created_at::date AS network_date,
      COUNT(*) AS new_networks
    FROM network n
    WHERE n.created_at::date BETWEEN p_start_date AND p_end_date
      AND n.archived_at IS NULL
    GROUP BY n.created_at::date
  ),
  daily_members AS (
    SELECT 
      nm.joined_at::date AS member_date,
      COUNT(*) AS new_members
    FROM network_member nm
    WHERE nm.joined_at::date BETWEEN p_start_date AND p_end_date
    GROUP BY nm.joined_at::date
  ),
  date_series AS (
    SELECT generate_series(p_start_date, p_end_date, '1 day'::interval)::date AS series_date
  ),
  combined AS (
    SELECT 
      ds.series_date,
      COALESCE(dn.new_networks, 0) AS networks_created,
      COALESCE(dm.new_members, 0) AS members_joined
    FROM date_series ds
    LEFT JOIN daily_networks dn ON dn.network_date = ds.series_date
    LEFT JOIN daily_members dm ON dm.member_date = ds.series_date
  )
  SELECT 
    c.series_date AS date,
    c.networks_created::bigint,
    SUM(c.networks_created) OVER (ORDER BY c.series_date)::bigint AS cumulative_networks,
    c.members_joined::bigint
  FROM combined c
  ORDER BY c.series_date;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_network_match_integration()
 RETURNS TABLE(total_networks bigint, networks_with_matches bigint, total_shared_matches bigint, avg_matches_per_network numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH network_matches AS (
    SELECT 
      mn.network_id,
      COUNT(DISTINCT mn.match_id) AS match_count
    FROM match_network mn
    JOIN network n ON n.id = mn.network_id AND n.archived_at IS NULL
    GROUP BY mn.network_id
  )
  SELECT 
    (SELECT COUNT(*) FROM network WHERE archived_at IS NULL)::bigint AS total_networks,
    COUNT(DISTINCT nm.network_id)::bigint AS networks_with_matches,
    COALESCE(SUM(nm.match_count), 0)::bigint AS total_shared_matches,
    ROUND(AVG(nm.match_count), 1) AS avg_matches_per_network
  FROM network_matches nm;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_network_size_distribution()
 RETURNS TABLE(size_category text, network_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_networks bigint;
BEGIN
  PERFORM private.assert_admin();
  SELECT COUNT(*) INTO total_networks 
  FROM network 
  WHERE archived_at IS NULL;
  
  RETURN QUERY
  WITH network_sizes AS (
    SELECT 
      n.id,
      COALESCE(n.member_count, 0) AS members,
      CASE
        WHEN COALESCE(n.member_count, 0) <= 5 THEN 'small (1-5)'
        WHEN COALESCE(n.member_count, 0) <= 15 THEN 'medium (6-15)'
        WHEN COALESCE(n.member_count, 0) <= 30 THEN 'large (16-30)'
        ELSE 'very_large (30+)'
      END AS size_cat
    FROM network n
    WHERE n.archived_at IS NULL
  )
  SELECT 
    ns.size_cat AS size_category,
    COUNT(*)::bigint AS network_count,
    CASE WHEN total_networks > 0 
      THEN ROUND((COUNT(*)::numeric / total_networks::numeric) * 100, 2)
      ELSE 0 
    END AS percentage
  FROM network_sizes ns
  GROUP BY ns.size_cat
  ORDER BY 
    CASE ns.size_cat
      WHEN 'small (1-5)' THEN 1
      WHEN 'medium (6-15)' THEN 2
      WHEN 'large (16-30)' THEN 3
      ELSE 4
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
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_peer_rating_activity()
 RETURNS TABLE(total_requests bigint, completed_requests bigint, completion_rate numeric, avg_rating_difference numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT 
    COUNT(*)::bigint AS total_requests,
    COUNT(*) FILTER (WHERE prr.status = 'completed')::bigint AS completed_requests,
    CASE WHEN COUNT(*) > 0 
      THEN ROUND((COUNT(*) FILTER (WHERE prr.status = 'completed')::numeric / COUNT(*)::numeric) * 100, 2)
      ELSE 0 
    END AS completion_rate,
    0::numeric AS avg_rating_difference -- Placeholder - would need comparison logic
  FROM peer_rating_request prr;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_pending_reports_count()
 RETURNS TABLE(total bigint, pending bigint, under_review bigint, high_priority bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT
    COUNT(*)::BIGINT AS total,
    COUNT(*) FILTER (WHERE pr.status = 'pending')::BIGINT AS pending,
    COUNT(*) FILTER (WHERE pr.status = 'under_review')::BIGINT AS under_review,
    COUNT(*) FILTER (WHERE pr.priority IN ('high', 'urgent') AND pr.status = 'pending')::BIGINT AS high_priority
  FROM public.player_report pr
  WHERE pr.status IN ('pending', 'under_review');
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_report_types()
 RETURNS TABLE(report_type text, count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  total_reports bigint;
BEGIN
  PERFORM private.assert_admin();
  SELECT COUNT(*) INTO total_reports FROM player_report;
  
  RETURN QUERY
  SELECT 
    pr.report_type::text,
    COUNT(*)::bigint AS count,
    CASE WHEN total_reports > 0 
      THEN ROUND((COUNT(*)::numeric / total_reports::numeric) * 100, 2)
      ELSE 0 
    END AS percentage
  FROM player_report pr
  GROUP BY pr.report_type
  ORDER BY count DESC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_report_volume(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, reports_created bigint, reports_resolved bigint, resolution_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT 
    pr.created_at::date AS date,
    COUNT(*)::bigint AS reports_created,
    COUNT(*) FILTER (WHERE pr.reviewed_at IS NOT NULL)::bigint AS reports_resolved,
    CASE WHEN COUNT(*) > 0 
      THEN ROUND((COUNT(*) FILTER (WHERE pr.reviewed_at IS NOT NULL)::numeric / COUNT(*)::numeric) * 100, 2)
      ELSE 0 
    END AS resolution_rate
  FROM player_report pr
  WHERE pr.created_at::date BETWEEN p_start_date AND p_end_date
  GROUP BY pr.created_at::date
  ORDER BY pr.created_at::date;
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
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_reputation_events(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, positive_events bigint, negative_events bigint, total_events bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT 
    re.event_occurred_at::date AS date,
    COUNT(*) FILTER (WHERE re.base_impact > 0)::bigint AS positive_events,
    COUNT(*) FILTER (WHERE re.base_impact < 0)::bigint AS negative_events,
    COUNT(*)::bigint AS total_events
  FROM reputation_event re
  WHERE re.event_occurred_at::date BETWEEN p_start_date AND p_end_date
  GROUP BY re.event_occurred_at::date
  ORDER BY re.event_occurred_at::date;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_resolution_metrics()
 RETURNS TABLE(avg_resolution_hours numeric, resolved_within_sla_rate numeric, escalation_rate numeric, pending_reports bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH resolution_times AS (
    SELECT 
      pr.id,
      EXTRACT(EPOCH FROM (pr.reviewed_at - pr.created_at)) / 3600 AS hours_to_resolve
    FROM player_report pr
    WHERE pr.reviewed_at IS NOT NULL
  )
  SELECT 
    ROUND(AVG(rt.hours_to_resolve), 1) AS avg_resolution_hours,
    ROUND((COUNT(*) FILTER (WHERE rt.hours_to_resolve <= 24)::numeric / NULLIF(COUNT(*), 0)::numeric) * 100, 2) AS resolved_within_sla_rate,
    0::numeric AS escalation_rate, -- Placeholder - no escalation tracking
    (SELECT COUNT(*) FROM player_report WHERE status = 'pending')::bigint AS pending_reports
  FROM resolution_times rt;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_retention_cohort(p_cohort_weeks integer DEFAULT 12)
 RETURNS TABLE(cohort_week date, week_number integer, retained_users bigint, retention_rate numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_screen_analytics(p_start_date date, p_end_date date, p_limit integer DEFAULT 20)
 RETURNS TABLE(screen_name text, view_count bigint, unique_users bigint, avg_duration_seconds numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  SELECT 
    sa.screen_name::text,
    COUNT(*)::bigint AS view_count,
    COUNT(DISTINCT sa.player_id)::bigint AS unique_users,
    ROUND(AVG(COALESCE(sa.duration_seconds, 0)), 1) AS avg_duration_seconds
  FROM screen_analytics sa
  WHERE sa.view_started_at::date BETWEEN p_start_date AND p_end_date
  GROUP BY sa.screen_name
  ORDER BY view_count DESC
  LIMIT p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_session_metrics(p_start_date date, p_end_date date)
 RETURNS TABLE(date date, total_sessions bigint, unique_users bigint, avg_session_duration numeric, avg_screens_per_session numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH daily_sessions AS (
    SELECT 
      sa.view_started_at::date AS session_date,
      sa.player_id,
      COUNT(*) AS screens_viewed,
      SUM(COALESCE(sa.duration_seconds, 0)) AS total_duration
    FROM screen_analytics sa
    WHERE sa.view_started_at::date BETWEEN p_start_date AND p_end_date
      AND sa.player_id IS NOT NULL
    GROUP BY sa.view_started_at::date, sa.player_id
  )
  SELECT 
    ds.session_date AS date,
    COUNT(*)::bigint AS total_sessions,
    COUNT(DISTINCT ds.player_id)::bigint AS unique_users,
    ROUND(AVG(ds.total_duration), 1) AS avg_session_duration,
    ROUND(AVG(ds.screens_viewed), 1) AS avg_screens_per_session
  FROM daily_sessions ds
  GROUP BY ds.session_date
  ORDER BY ds.session_date;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_sport_activity_comparison(p_start_date date DEFAULT ((CURRENT_DATE - '30 days'::interval))::date, p_end_date date DEFAULT CURRENT_DATE)
 RETURNS TABLE(sport_id uuid, sport_name text, total_matches bigint, matches_completed bigint, unique_players bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_sport_distribution()
 RETURNS TABLE(sport_id uuid, sport_name text, player_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_sport_distribution(p_start_date date DEFAULT NULL::date, p_end_date date DEFAULT NULL::date)
 RETURNS TABLE(sport_id uuid, sport_name text, user_count bigint, percentage numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_total bigint;
BEGIN
  PERFORM private.assert_admin();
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
    s.name::text AS sport_name,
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

CREATE OR REPLACE FUNCTION public.get_sport_popularity()
 RETURNS TABLE(sport_id uuid, sport_name text, player_count bigint, match_count bigint, active_last_30_days bigint, percentage numeric, growth_percent numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE 
  total_players bigint;
BEGIN
  PERFORM private.assert_admin();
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

CREATE OR REPLACE FUNCTION public.get_top_network_activity(p_limit integer DEFAULT 10)
 RETURNS TABLE(network_id uuid, network_name text, member_count bigint, activity_count bigint, last_activity_at timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  PERFORM private.assert_admin();
  RETURN QUERY
  WITH network_activity AS (
    SELECT 
      ga.network_id,
      COUNT(*) AS activity_total,
      MAX(ga.created_at) AS last_activity
    FROM group_activity ga
    WHERE ga.created_at > NOW() - INTERVAL '30 days'
    GROUP BY ga.network_id
  )
  SELECT 
    n.id AS network_id,
    n.name::text AS network_name,
    COALESCE(n.member_count, 0)::bigint AS member_count,
    COALESCE(na.activity_total, 0)::bigint AS activity_count,
    COALESCE(na.last_activity, n.updated_at) AS last_activity_at
  FROM network n
  LEFT JOIN network_activity na ON na.network_id = n.id
  WHERE n.archived_at IS NULL
  ORDER BY COALESCE(na.activity_total, 0) DESC, n.member_count DESC
  LIMIT p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_demographics()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT private.assert_admin();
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
  PERFORM private.assert_admin();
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
