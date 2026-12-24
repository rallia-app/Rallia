/** Profile columns any visitor may read. Keep in sync with the guest grant on `profile`. */
export const PUBLIC_PROFILE_COLUMNS =
  'id, display_name, first_name, last_name, profile_picture_url, bio, account_status, is_active, onboarding_completed, preferred_locale, is_house_organizer, is_demo, created_at, updated_at, last_active_at';

/** Same for `player`. */
export const PUBLIC_PLAYER_COLUMNS =
  'id, gender, playing_hand, max_travel_distance, city, province, country, timezone, market_id, reputation_score, is_certified_organizer, privacy_show_age, privacy_show_location, privacy_show_stats, privacy_show_availability, notification_match_requests, notification_messages, notification_reminders, created_at, updated_at, last_seen_at';
