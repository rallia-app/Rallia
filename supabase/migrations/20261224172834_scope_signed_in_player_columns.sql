-- Signed-in reads of profile and player use the same column lists as guests.
-- Own data, admin lists and organization contacts go through their functions
-- (20261224163458_player_data_access_functions.sql).

REVOKE SELECT ON public.profile FROM authenticated;
GRANT SELECT (
  id, display_name, first_name, last_name, profile_picture_url, bio, account_status,
  is_active, onboarding_completed, preferred_locale, is_house_organizer, is_demo,
  created_at, updated_at, last_active_at
) ON public.profile TO authenticated;

REVOKE SELECT ON public.player FROM authenticated;
GRANT SELECT (
  id, gender, playing_hand, max_travel_distance, city, province, country, timezone,
  market_id, reputation_score, is_certified_organizer, privacy_show_age,
  privacy_show_location, privacy_show_stats, privacy_show_availability,
  notification_match_requests, notification_messages, notification_reminders,
  created_at, updated_at, last_seen_at
) ON public.player TO authenticated;

ALTER POLICY "Users can view clicks for own referral code" ON public.referral_link_click
  USING (referral_code::text IN (SELECT me.referral_code::text FROM public.get_my_profile() me));

-- Fail the migration if the column lists did not take effect.
DO $$
DECLARE
  v_open text;
BEGIN
  SELECT string_agg(a.attrelid::regclass || '.' || a.attname, ', ') INTO v_open
  FROM pg_attribute a
  WHERE a.attrelid IN ('public.profile'::regclass, 'public.player'::regclass)
    AND a.attnum > 0 AND NOT a.attisdropped
    AND has_column_privilege('authenticated', a.attrelid, a.attnum, 'SELECT')
    AND NOT has_column_privilege('anon', a.attrelid, a.attnum, 'SELECT');
  IF v_open IS NOT NULL THEN
    RAISE EXCEPTION 'signed-in column scope incomplete: %', v_open;
  END IF;
END;
$$;
