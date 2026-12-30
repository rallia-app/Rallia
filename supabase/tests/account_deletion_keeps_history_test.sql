-- ============================================
-- Account deletion: anonymized, never at the expense of the others
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion_keeps_history_test.sql
--
-- One transaction, ROLLBACK at the end.
-- ============================================

BEGIN;

-- 1. Every column that points to a person is sorted: 'erased' (no row left),
--    'cleared' (row stays, link removed) or 'kept' (still points to the former
--    player). A new table fails here until someone decides. The tables of the
--    sign-in service are its own.
CREATE TEMP TABLE t_link (col text PRIMARY KEY, what text NOT NULL);
INSERT INTO t_link SELECT regexp_split_to_table(btrim($$
  active_conversation.player_id admin.id digest_event.user_id digest_send_log.user_id
  feedback_sender.player_id league_member_waitlist.user_id match_recurrence.created_by match_share.shared_by
  match_time_suggestion.suggester_id match_time_vote.player_id message_reaction.player_id network_member.player_id
  notification.user_id notification_email_throttle.user_id notification_preference.user_id onboarding_analytics.player_id
  organization_member.user_id organization_notification_recipient.user_id organization_player_block.player_id
  peer_rating_request.requester_id player_availability.player_id player_block.blocked_player_id player_block.player_id
  player_check_in_preferences.player_id player_favorite.favorite_player_id player_favorite.player_id
  player_favorite_facility.player_id private.account_deletion_request.user_id player_push_device.player_id player_rating_history.player_id
  player_rating_score.player_id player_reputation.player_id player_review_prompt.player_id player_sms_consent.player_id
  player_sport.player_id player_streak.player_id player_weekly_checkin.player_id private.event_link_opened.player_id
  program_waitlist.player_id rating_reference_request.requester_id reference_request.requester_id referral_invite.referrer_id
  reputation_event.player_id shared_contact_list.player_id summer_league_interest.player_id tournament_co_organizers.user_id
  tournament_waitlist.partner_user_id tournament_waitlist.user_id web_join.player_id
$$, E' \n'), '\s+'), 'erased';
INSERT INTO t_link SELECT regexp_split_to_table(btrim($$
  feedback.player_id organization.owner_id screen_analytics.player_id email_broadcast.created_by
$$, E' \n'), '\s+'), 'cleared';
INSERT INTO t_link SELECT regexp_split_to_table(btrim($$
  player.id profile.id private.account_cleanup.user_id conversation.created_by conversation_participant.player_id message.sender_id file.uploaded_by
  match.created_by match.booking_captain_id match_participant.player_id match_feedback.opponent_id match_feedback.reviewer_id
  match_network.posted_by match_player_review.player_id match_recurrence.stopped_by match_report.reported_id
  match_report.reporter_id match_report.reviewed_by match_result.confirmed_by match_result.rebuttal_submitted_by
  match_result.submitted_by match_share_recipient.converted_player_id match_time_suggestion.resolved_by
  score_confirmation.player_id lt_pairing_booking.booked_by lt_pairing_booking.accepted_by
  network.created_by network.certified_by network_activity.actor_id network_activity.target_id network_member.added_by
  group_activity.player_id feedback_vote.player_id facility_report.reporter_id
  player_ban.player_id player_report.reported_player_id player_report.reporter_id report.reported_id report.reporter_id
  proof_endorsement.reviewer_id proof_reaction.reactor_id proof_report.reporter_id rating_proof.reviewed_by
  peer_rating_request.evaluator_id rating_reference_request.referee_id reference_request.referee_id
  reputation_event.caused_by_player_id player_rating_history.admin_cleared_by profile.referred_by
  player_private.player_id player_consent.player_id player_credit.player_id player_subscription.player_id player_stripe_account.player_id
  organizer_fee_override.organizer_id lt_registration_payment.organizer_id lt_registration_payment.payer_user_id
  booking.player_id booking.approved_by booking.cancelled_by booking.created_by availability_block.created_by
  court_one_time_availability.created_by program_registration.player_id program_registration.registered_by
  program_waitlist.added_by session_attendance.marked_by organization_member.invited_by organization_player_block.blocked_by
  invitation.invited_user_id invitation.inviter_id invitation.revoked_by email_broadcast_recipient.user_id
  admin_settings.updated_by utm_campaign.created_by
  leagues.organizer_id league_invite_links.created_by league_members.user_id league_members.approved_by
  league_members.invited_by leagues_tournaments_audit.actor_id season_members.user_id season_members.approved_by
  season_members.invited_by season_rankings.user_id session_match_scores.submitted_by session_match_scores.validated_by
  session_presence.user_id session_presence.guest_invited_by session_presence.preferred_partner_id
  tournaments.organizer_id tournament_co_organizers.added_by tournament_invite_links.created_by
  tournament_match_scores.submitted_by tournament_match_scores.validated_by tournament_phase_availability.player_id
  tournament_ranking_points.user_id tournament_registrations.user_id tournament_registrations.partner_user_id
  tournament_registrations.approved_by tournament_registrations.invited_by
$$, E' \n'), '\s+'), 'kept';

CREATE TEMP VIEW t_fk AS
SELECT regexp_replace(c.conrelid::regclass::text, '^public\.', '') || '.' || a.attname AS col,
       c.conrelid::regclass AS tbl, a.attname AS att
  FROM pg_constraint c
  JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey)
 WHERE c.contype = 'f' AND c.connamespace IN ('public'::regnamespace, 'private'::regnamespace)
   AND c.confrelid IN ('public.player'::regclass, 'public.profile'::regclass, 'auth.users'::regclass);

DO $$
DECLARE v_bad text;
BEGIN
  SELECT string_agg(DISTINCT col, ', ') INTO v_bad FROM t_fk WHERE col NOT IN (SELECT col FROM t_link);
  ASSERT v_bad IS NULL, 'decide what an account deletion does with: ' || v_bad;
  SELECT string_agg(col, ', ') INTO v_bad FROM t_link WHERE what <> 'cleared' AND col NOT IN (SELECT col FROM t_fk);
  ASSERT v_bad IS NULL, 'no longer points to a person, drop from the list: ' || v_bad;
END $$;

-- 2. People: 1 leaves. 2 speaks French, 3 and 4 English.
CREATE TEMP TABLE t_p AS SELECT n, gen_random_uuid() AS id FROM generate_series(1, 5) n;
CREATE TEMP TABLE t_x (k text PRIMARY KEY, v uuid);
CREATE FUNCTION pg_temp.p(i int) RETURNS uuid LANGUAGE sql AS 'SELECT id FROM t_p WHERE n = i';
CREATE FUNCTION pg_temp.x(name text) RETURNS uuid LANGUAGE sql AS 'SELECT v FROM t_x WHERE k = name';
CREATE FUNCTION pg_temp.game(p_key text, p_host int, p_start timestamptz, p_tz text, p_format text, p_joined int[], p_wait int[] DEFAULT '{}')
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v uuid; s timestamp := p_start AT TIME ZONE p_tz;
BEGIN
  INSERT INTO match (sport_id, created_by, match_date, start_time, end_time, timezone, format, visibility, join_mode,
                     location_type, location_name, location_address, custom_latitude, custom_longitude, notes, is_auto_generated)
  VALUES ((SELECT id FROM sport ORDER BY name LIMIT 1), pg_temp.p(p_host), s::date, s::time, (s + interval '30 minutes')::time, p_tz,
          p_format::match_format_enum, 'public', 'direct', 'custom', 'Parc Test', '12 rue Secrete', 45.512345, -73.612345, 'call me', true)
  RETURNING id INTO v;
  INSERT INTO match_participant (match_id, player_id, status) SELECT v, pg_temp.p(o), 'joined' FROM unnest(p_joined) o;
  INSERT INTO match_participant (match_id, player_id, status) SELECT v, pg_temp.p(o), 'waitlisted' FROM unnest(p_wait) o;
  INSERT INTO t_x VALUES (p_key, v);
END $$;

INSERT INTO auth.users (id, email, instance_id, aud, role)
SELECT id, 'keep-' || n || '@example.test', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated' FROM t_p;
UPDATE profile p SET first_name = 'Zoltan' || n, last_name = 'Testeur' || n, display_name = 'Zed' || n,
       preferred_locale = CASE WHEN n = 2 THEN 'fr-CA' ELSE 'en-CA' END::locale_enum
  FROM t_p WHERE p.id = t_p.id;
INSERT INTO player (id, gender, last_seen_at) SELECT id, 'male', now() FROM t_p ON CONFLICT (id) DO UPDATE SET gender = 'male', last_seen_at = now();

-- One of these two zones is always on another calendar day than UTC.
DO $$
DECLARE
  v_ahead  boolean := (now() AT TIME ZONE 'Pacific/Kiritimati' - interval '1 hour')::date > (now() AT TIME ZONE 'UTC')::date;
  v_id uuid;
BEGIN
  PERFORM pg_temp.game('past_hosted', 1, now() - interval '10 days', 'America/Toronto', 'singles', ARRAY[2]);
  PERFORM pg_temp.game('past_joined', 2, now() - interval '9 days', 'America/Toronto', 'singles', ARRAY[1]);
  PERFORM pg_temp.game('today_played', 1, now() - interval '2 minutes', 'UTC', 'singles', ARRAY[2]);
  PERFORM pg_temp.game('next_hosted', 1, now() + interval '3 days', 'America/Toronto', 'doubles', ARRAY[2, 3], ARRAY[4]);
  PERFORM pg_temp.game('next_joined', 2, now() + interval '4 days', 'America/Toronto', 'singles', ARRAY[1], ARRAY[3, 4]);
  PERFORM pg_temp.game('next_waiting', 2, now() + interval '5 days', 'America/Toronto', 'singles', ARRAY[3], ARRAY[1]);
  PERFORM pg_temp.game('tomorrow_there', 1, now() - interval '1 hour', 'Pacific/Kiritimati', 'singles', ARRAY[2]);
  PERFORM pg_temp.game('yesterday_there', 1, now() + interval '1 hour', 'Etc/GMT+12', 'singles', ARRAY[2]);
  ASSERT v_ahead OR (now() AT TIME ZONE 'Etc/GMT+12' + interval '1 hour')::date < (now() AT TIME ZONE 'UTC')::date, 'zones cover the day';

  INSERT INTO match_result (match_id, winning_team, submitted_by) VALUES (pg_temp.x('past_hosted'), 1, pg_temp.p(1)) RETURNING id INTO v_id;
  INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, star_rating) VALUES
    (pg_temp.x('past_hosted'), pg_temp.p(2), pg_temp.p(1), true, 5), (pg_temp.x('past_hosted'), pg_temp.p(1), pg_temp.p(2), true, 4);

  -- a chat 1 started, a group 1 leads alone, a community 1 created
  INSERT INTO conversation (conversation_type, created_by) VALUES ('direct', pg_temp.p(1)) RETURNING id INTO v_id;
  INSERT INTO t_x VALUES ('chat', v_id);
  INSERT INTO conversation_participant (conversation_id, player_id) VALUES (v_id, pg_temp.p(1)), (v_id, pg_temp.p(2));
  INSERT INTO message (conversation_id, sender_id, content) VALUES (v_id, pg_temp.p(1), 'my words'), (v_id, pg_temp.p(2), 'their words');
  INSERT INTO network (network_type_id, name, created_by) SELECT id, 'Groupe Test', pg_temp.p(1) FROM network_type WHERE name = 'player_group' RETURNING id INTO v_id;
  INSERT INTO t_x VALUES ('group', v_id);
  INSERT INTO network_member (network_id, player_id, status, role) VALUES (v_id, pg_temp.p(1), 'active', 'moderator')
    ON CONFLICT (network_id, player_id) DO UPDATE SET role = 'moderator', status = 'active';
  INSERT INTO network_member (network_id, player_id, status, role) VALUES (v_id, pg_temp.p(2), 'active', 'member'), (v_id, pg_temp.p(3), 'active', 'member');
  INSERT INTO network (network_type_id, name, created_by) SELECT id, 'Communaute Test', pg_temp.p(1) FROM network_type WHERE name = 'community' RETURNING id INTO v_id;
  INSERT INTO t_x VALUES ('community', v_id);
  INSERT INTO network_member (network_id, player_id, status, role) VALUES (v_id, pg_temp.p(2), 'active', 'member');

  INSERT INTO player_block (player_id, blocked_player_id) VALUES (pg_temp.p(5), pg_temp.p(1));
  INSERT INTO player_push_device (player_id, push_token) VALUES (pg_temp.p(1), 'ExponentPushToken[f19]');
END $$;
INSERT INTO auth.sessions (id, user_id) SELECT gen_random_uuid(), id FROM t_p;
INSERT INTO auth.identities (provider_id, user_id, identity_data, provider) SELECT id::text, id, jsonb_build_object('sub', id), 'email' FROM t_p;
DELETE FROM notification WHERE user_id IN (SELECT id FROM t_p);

-- 3. The report never says "delete" any more, and the account closes.
DO $$
DECLARE v jsonb;
BEGIN
  ASSERT account_deletion_blockers(pg_temp.p(1)) ->> 'mode' = 'anonymize', account_deletion_blockers(pg_temp.p(1))::text;
  ASSERT (SELECT count(*) FROM get_player_played_games(pg_temp.p(2))) >= 1, 'fixture: 2 has a counted game';
  CREATE TEMP TABLE t_before AS SELECT count(*) AS played FROM get_player_played_games(pg_temp.p(2));
  v := anonymize_account(pg_temp.p(1));
  ASSERT (v ->> 'ok')::boolean AND (v ->> 'games_cancelled')::int = 2 AND (v ->> 'games_left')::int = 1, v::text;
  v := anonymize_account(pg_temp.p(1));
  ASSERT (v ->> 'ok')::boolean AND (v ->> 'already')::boolean, 'a second call answers yes and changes nothing';
END $$;

-- 4. What the others keep.
DO $$
BEGIN
  ASSERT (SELECT count(*) = 4 FROM match WHERE id IN (pg_temp.x('past_hosted'), pg_temp.x('past_joined'), pg_temp.x('today_played'), pg_temp.x('tomorrow_there'))
            AND cancelled_at IS NULL), 'played games stay, the ones of today included, whatever the UTC date';
  ASSERT (SELECT count(*) = 4 FROM match_participant WHERE player_id = pg_temp.p(1) AND status = 'joined'
            AND match_id IN (pg_temp.x('past_hosted'), pg_temp.x('past_joined'), pg_temp.x('today_played'), pg_temp.x('tomorrow_there'))), 'still a player of them';
  ASSERT (SELECT played FROM t_before) = (SELECT count(*) FROM get_player_played_games(pg_temp.p(2))), 'the opponent keeps every counted game';
  ASSERT EXISTS (SELECT 1 FROM match_result WHERE match_id = pg_temp.x('past_hosted')), 'score stays';
  ASSERT (SELECT count(*) = 2 FROM match_feedback WHERE match_id = pg_temp.x('past_hosted')), 'feedback stays';
  ASSERT (SELECT array_agg(content) = ARRAY['their words'] FROM message WHERE conversation_id = pg_temp.x('chat')), 'the other person keeps their messages';
  ASSERT (SELECT count(*) = 2 FROM conversation_participant WHERE conversation_id = pg_temp.x('chat')), 'the chat still knows both people';
  ASSERT (SELECT count(*) = 2 FROM network WHERE id IN (pg_temp.x('group'), pg_temp.x('community')) AND archived_at IS NULL), 'group and community stay';
  ASSERT (SELECT count(*) = 2 AND bool_and(role = 'moderator') FROM network_member WHERE network_id = pg_temp.x('group') AND status = 'active'),
    'a group is never left without a moderator';
END $$;

-- 5. What was coming: cancelled or freed, and everybody told once, in their language, without the old name.
DO $$
DECLARE v_notes text;
BEGIN
  ASSERT (SELECT count(*) = 2 FROM match WHERE id IN (pg_temp.x('next_hosted'), pg_temp.x('yesterday_there')) AND cancelled_at IS NOT NULL),
    'hosted games still ahead are cancelled, not erased';
  ASSERT (SELECT cancelled_at IS NULL FROM match WHERE id = pg_temp.x('next_joined')), 'someone else''s game stays on';
  ASSERT (SELECT status = 'left' FROM match_participant WHERE match_id = pg_temp.x('next_joined') AND player_id = pg_temp.p(1)), 'the place is free';
  ASSERT (SELECT status = 'left' FROM match_participant WHERE match_id = pg_temp.x('next_waiting') AND player_id = pg_temp.p(1)), 'off the waitlist';

  ASSERT (SELECT count(*) = 2 FROM notification WHERE type = 'match_cancelled' AND target_id = pg_temp.x('next_hosted')
            AND user_id IN (pg_temp.p(2), pg_temp.p(3))), 'players of the cancelled game told';
  ASSERT (SELECT title = 'Ancien joueur a quitté ta partie' FROM notification WHERE type = 'player_left' AND user_id = pg_temp.p(2)), 'host told, in French';
  ASSERT (SELECT count(*) = 2 FROM notification WHERE type = 'match_spot_opened' AND target_id = pg_temp.x('next_joined')
            AND user_id IN (pg_temp.p(3), pg_temp.p(4)) AND body LIKE 'A spot just opened%Parc Test%'), 'waitlist told';
  ASSERT NOT EXISTS (SELECT 1 FROM notification WHERE target_id = pg_temp.x('next_waiting')), 'nobody was counting on a waitlist place';
  ASSERT NOT EXISTS (SELECT 1 FROM notification WHERE user_id = pg_temp.p(1)), 'nothing to the person who left';
  SELECT string_agg(title || body || payload::text, ' ') INTO v_notes FROM notification WHERE user_id IN (SELECT id FROM t_p);
  ASSERT v_notes NOT LIKE '%Zoltan%' AND v_notes NOT LIKE '%Zed%', 'the old name is not sent to anyone';
END $$;

-- 6. The person: gone from the profile, the sign-in and every table sorted 'erased' or 'cleared'.
DO $$
DECLARE r record; n bigint;
BEGIN
  ASSERT (SELECT first_name = 'Ancien joueur' AND last_name IS NULL AND display_name IS NULL AND phone IS NULL AND bio IS NULL
                 AND birth_date IS NULL AND profile_picture_url IS NULL AND email LIKE 'deleted-%@deleted.invalid'
                 AND account_status = 'deleted' AND NOT is_active
            FROM profile WHERE id = pg_temp.p(1)), 'profile emptied';
  ASSERT (SELECT gender IS NULL AND last_seen_at IS NULL AND city IS NULL AND postal_code IS NULL FROM player WHERE id = pg_temp.p(1)), 'player card emptied';
  ASSERT NOT EXISTS (SELECT 1 FROM player_private WHERE player_id = pg_temp.p(1)
             AND (expo_push_token IS NOT NULL OR certified_organizer_notes IS NOT NULL)), 'no push address or note left';
  ASSERT (SELECT email LIKE 'deleted-%' AND encrypted_password = '' AND banned_until > now() + interval '50 years' AND isfinite(banned_until)
            FROM auth.users WHERE id = pg_temp.p(1)), 'sign-in closed';
  ASSERT NOT EXISTS (SELECT 1 FROM auth.identities WHERE user_id = pg_temp.p(1))
     AND NOT EXISTS (SELECT 1 FROM auth.sessions WHERE user_id = pg_temp.p(1)), 'no way left to sign in';
  ASSERT (SELECT count(*) = 0 FROM match WHERE created_by = pg_temp.p(1)
             AND (notes IS NOT NULL OR location_address IS NOT NULL OR custom_latitude <> 45.51)), 'no address or note left on their games';
  ASSERT (SELECT count(*) = 1 FROM match WHERE id = pg_temp.x('past_joined') AND notes = 'call me'), 'the games of the others are untouched';
  FOR r IN SELECT f.tbl, f.att, f.col FROM t_fk f JOIN t_link l USING (col) WHERE l.what IN ('erased', 'cleared') LOOP
    EXECUTE format('SELECT count(*) FROM %s WHERE %I = $1', r.tbl, r.att) INTO n USING pg_temp.p(1);
    ASSERT n = 0, format('%s still has %s row(s)', r.col, n);
  END LOOP;
END $$;

-- 7. An open session is refused; the others are not.
DO $$
DECLARE v_refused boolean := false;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.p(1), 'role', 'authenticated')::text, true);
  BEGIN PERFORM refuse_suspended_accounts(); EXCEPTION WHEN SQLSTATE 'PGRST' THEN v_refused := true; END;
  ASSERT v_refused, 'a session that outlived its account is refused';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.p(2), 'role', 'authenticated')::text, true);
  PERFORM refuse_suspended_accounts();
  PERFORM set_config('request.jwt.claims', '', true);
END $$;

-- 8. The same address can be used again, and starts from nothing.
DO $$
DECLARE v uuid := gen_random_uuid();
BEGIN
  INSERT INTO auth.users (id, email, instance_id, aud, role)
  VALUES (v, 'keep-1@example.test', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
  ASSERT (SELECT first_name IS DISTINCT FROM 'Ancien joueur' AND account_status = 'active' FROM profile WHERE id = v), 'a new, empty profile';
  ASSERT NOT EXISTS (SELECT 1 FROM match_participant WHERE player_id = v), 'no history';
END $$;

-- 9. Every kind of account can be closed; an active event still says why not.
DO $$
DECLARE
  v_sport uuid := (SELECT id FROM sport ORDER BY name LIMIT 1);
  v_org uuid; v_t uuid; v_member uuid; v_pay uuid; v_refused boolean := false; v jsonb;
BEGIN
  -- 2: finished-tournament organizer who was paid; 3: co-organizer, coach and club owner; 4: admin; 5: suspended.
  INSERT INTO tournaments (name, sport_id, max_participants, start_date, end_date, organizer_id, status, organizer_display_name)
  VALUES ('T fini', v_sport, 8, now() - interval '20 days', now() - interval '18 days', pg_temp.p(2), 'completed', 'Zoltan Tennis') RETURNING id INTO v_t;
  INSERT INTO tournament_co_organizers (tournament_id, user_id, added_by) VALUES (v_t, pg_temp.p(3), pg_temp.p(2));
  INSERT INTO player_stripe_account (player_id, stripe_account_id) VALUES (pg_temp.p(2), 'acct_f19');
  INSERT INTO organization (name, nature, slug, owner_id) VALUES ('Club Test', 'private', 'club-test-f19', pg_temp.p(3)) RETURNING id INTO v_org;
  INSERT INTO organization_member (user_id, organization_id) VALUES (pg_temp.p(3), v_org) RETURNING id INTO v_member;
  INSERT INTO instructor_profile (organization_id, organization_member_id, display_name, email, bio) VALUES (v_org, v_member, 'Zoltan Coach', 'coach@example.test', 'bio');
  INSERT INTO admin (id, role) VALUES (pg_temp.p(4), 'moderator');
  INSERT INTO player_ban (player_id, ban_type, reason, is_active, enforced) VALUES (pg_temp.p(5), 'permanent', 'spam', true, true);

  v := anonymize_account(pg_temp.p(2)); ASSERT (v ->> 'ok')::boolean, 'organizer';
  v := anonymize_account(pg_temp.p(3)); ASSERT (v ->> 'ok')::boolean, 'co-organizer, coach, club owner';
  v := anonymize_account(pg_temp.p(4)); ASSERT (v ->> 'ok')::boolean, 'admin';
  v := anonymize_account(pg_temp.p(5)); ASSERT (v ->> 'ok')::boolean, 'suspended';

  ASSERT (SELECT organizer_id = pg_temp.p(2) AND organizer_display_name IS NULL FROM tournaments WHERE id = v_t), 'the tournament keeps its organizer, unnamed';
  ASSERT NOT EXISTS (SELECT 1 FROM player_stripe_account WHERE player_id = pg_temp.p(2)), 'no payment refers to it: payout account forgotten';
  ASSERT (SELECT owner_id IS NULL FROM organization WHERE id = v_org), 'the club stays, without owner';
  ASSERT (SELECT display_name = 'Ancien joueur' AND email IS NULL AND bio IS NULL AND NOT is_active FROM instructor_profile WHERE organization_id = v_org), 'coach page emptied';
  ASSERT NOT is_admin(pg_temp.p(4)), 'no longer an admin';
  ASSERT EXISTS (SELECT 1 FROM player_ban WHERE player_id = pg_temp.p(5)), 'the suspension stays on record';

  -- Still refused, unchanged, until the rule for events is decided.
  INSERT INTO auth.users (id, email, instance_id, aud, role) VALUES ('f1900000-0000-4000-8000-000000000001', 'keep-org@example.test',
    '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
  INSERT INTO player (id) VALUES ('f1900000-0000-4000-8000-000000000001') ON CONFLICT DO NOTHING;
  INSERT INTO tournaments (name, sport_id, max_participants, start_date, end_date, organizer_id, status)
  VALUES ('T ouvert', v_sport, 8, now() + interval '20 days', now() + interval '22 days', 'f1900000-0000-4000-8000-000000000001', 'registration_open');
  ASSERT account_deletion_blockers('f1900000-0000-4000-8000-000000000001') ->> 'mode' = 'blocked', 'active event';
  BEGIN PERFORM anonymize_account('f1900000-0000-4000-8000-000000000001'); EXCEPTION WHEN raise_exception THEN v_refused := true; END;
  ASSERT v_refused, 'refused while organizing';
  ASSERT (SELECT account_status = 'active' FROM profile WHERE id = 'f1900000-0000-4000-8000-000000000001'), 'and nothing changed';
END $$;

-- 10. Only the server may call it.
DO $$
BEGIN
  ASSERT has_function_privilege('service_role', 'public.anonymize_account(uuid)', 'EXECUTE');
  ASSERT NOT has_function_privilege('authenticated', 'public.anonymize_account(uuid)', 'EXECUTE');
  ASSERT NOT has_function_privilege('anon', 'public.anonymize_account(uuid)', 'EXECUTE');
END $$;

-- 11. The other player still sees who they played and talked with, as a former player.
DO $$
DECLARE v_seen text; v_former uuid := pg_temp.p(2);
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', pg_temp.p(6), 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT f.first_name || ', ' || f.account_status INTO v_seen
    FROM player p JOIN profile f ON f.id = p.id WHERE p.id = v_former;
  RESET ROLE;
  ASSERT v_seen = 'Ancien joueur, deleted', 'seen: ' || COALESCE(v_seen, 'nobody');
  ASSERT (SELECT city IS NULL AND location IS NULL AND gender IS NULL AND last_seen_at IS NULL FROM player WHERE id = v_former), 'nothing personal is left in the row';
END $$;

ROLLBACK;
