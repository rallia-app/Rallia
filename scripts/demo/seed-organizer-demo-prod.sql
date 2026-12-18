-- ============================================================================
-- Organizer demo kit (PRODUCTION): demo leagues and tournaments for Jean's
-- organizer presentations in the TestFlight / App Store app.
--
-- Organizer: demo@rallia.ca (the App Store review account, sign-in code 000000).
-- Re-running wipes everything demo@rallia.ca organizes and every
-- @rallia.invalid player, then rebuilds, so it doubles as a reset.
--
-- Fake players (@rallia.invalid, so no mail can ever be delivered):
--   * created with triggers off: no welcome email, no zone communities, no
--     global announcement channel;
--   * profile.is_demo = true (as is the organizer): left out of analytics,
--     leaderboards, invite lists, broadcasts and the milestone count;
--   * profile.is_active = false and no location: hidden from player search
--     and suggestions; event screens still show them;
--   * every notification type has email, sms and push disabled.
-- Events are all PRIVATE (no fanout, absent from public lists) and the demo
-- account is not a certified organizer, so no Points Rallia are awarded.
--
-- Tournaments (spec format: 16 players, 4 pools of 4, top 2 to an 8-draw):
--   1 Classique du printemps 2027   registration open, 11/16
--   2 Omnium d'hiver de Montréal     16/16, registration closed: seed + draw live
--   3 Défi intérieur de Longueuil    pools in progress, about half the games in
--   4 Coupe Jarry sur terre battue   quarterfinals done, semifinals to enter
--   5 Omnium d'automne 2026          completed, champion crowned
-- League:
--   Ligue du jeudi du Plateau, season Hiver 2027: weeks 1-2 played, week 3
--   (next Thursday) published with 8 confirmed, sheet left to generate live.
--
-- Run: npx supabase db query --remote=ncewkeoohdkpbcovbppd --yes -f scripts/demo/seed-organizer-demo-prod.sql
-- ============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.as_user(p uuid) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims',
    json_build_object('sub', p::text, 'role', 'authenticated')::text, true)::void;
$$;

-- Event creation is staff-only; granted for the create call alone, then dropped.
CREATE OR REPLACE FUNCTION pg_temp.staff_on(p uuid) RETURNS void LANGUAGE sql AS $$
  INSERT INTO admin (id, role) VALUES (p, 'support') ON CONFLICT (id) DO NOTHING;
$$;
CREATE OR REPLACE FUNCTION pg_temp.staff_off(p uuid) RETURNS void LANGUAGE sql AS $$
  DELETE FROM admin WHERE id = p;
$$;

-- Winner-first score -> player1-first when player 2 won.
CREATE OR REPLACE FUNCTION pg_temp.orient(p_score text, p_flip boolean) RETURNS text
LANGUAGE sql AS $$
  SELECT CASE WHEN NOT p_flip THEN p_score ELSE
    (SELECT string_agg(split_part(x.s,'-',2)||'-'||split_part(x.s,'-',1), ' ' ORDER BY x.ord)
       FROM unnest(string_to_array(p_score,' ')) WITH ORDINALITY AS x(s,ord)) END;
$$;

-- Settle pending games of one side in order. Better seed wins, except every
-- p_upset_every-th game. p_limit caps how many are settled.
CREATE OR REPLACE FUNCTION pg_temp.settle(
  p_t uuid, p_org uuid, p_side text, p_limit integer DEFAULT NULL,
  p_upset_every integer DEFAULT 5, p_max_round integer DEFAULT NULL)
RETURNS integer LANGUAGE plpgsql AS $$
DECLARE
  v_tm tournament_matches;
  v_seeds uuid[];
  v_win uuid;
  v_done integer := 0;
  v_scores text[] := ARRAY['6-3 6-4','6-4 3-6 10-7','7-5 6-2','6-2 6-3','7-6 4-6 10-8',
                           '6-4 6-4','6-1 7-5','4-6 6-3 10-5','7-6 6-3','6-3 7-6'];
  v_better boolean;
BEGIN
  v_seeds := ARRAY(SELECT tr.id FROM tournament_registrations tr
                    WHERE tr.tournament_id = p_t
                    ORDER BY tr.seed_rank ASC NULLS LAST, tr.registered_at, tr.id);
  PERFORM pg_temp.as_user(p_org);
  LOOP
    SELECT * INTO v_tm FROM tournament_matches
     WHERE tournament_id = p_t AND bracket_side = p_side AND status = 'pending'
       AND player1_registration_id IS NOT NULL AND player2_registration_id IS NOT NULL
       AND (p_max_round IS NULL OR round_number <= p_max_round)
     ORDER BY round_number, match_position LIMIT 1;
    EXIT WHEN v_tm.id IS NULL;
    EXIT WHEN p_limit IS NOT NULL AND v_done >= p_limit;
    v_better := array_position(v_seeds, v_tm.player1_registration_id)
             <= array_position(v_seeds, v_tm.player2_registration_id);
    IF (v_done + 1) % p_upset_every = 0 THEN v_better := NOT v_better; END IF;
    v_win := CASE WHEN v_better THEN v_tm.player1_registration_id
                  ELSE v_tm.player2_registration_id END;
    PERFORM public.tournament_override_score(
      v_tm.id, v_win,
      pg_temp.orient(v_scores[1 + (v_done % array_length(v_scores,1))],
                     v_win = v_tm.player2_registration_id));
    v_done := v_done + 1;
    v_tm := NULL;
  END LOOP;
  RETURN v_done;
END; $$;

-- Create, open, register p_players in order; stop at the requested stage.
-- p_stage: 'open' | 'closed' | 'pools'
CREATE OR REPLACE FUNCTION pg_temp.build(
  p_name text, p_org uuid, p_players uuid[], p_stage text,
  p_desc text, p_facility uuid, p_venue text, p_city text, p_logo text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v_t tournaments; v_ver integer; v_order uuid[];
BEGIN
  PERFORM pg_temp.as_user(p_org);
  PERFORM pg_temp.staff_on(p_org);
  SELECT * INTO v_t FROM public.tournament_create(
    p_name, (SELECT id FROM sport WHERE name = 'tennis'), 16::smallint,
    now() + interval '10 days', now() + interval '11 days',
    p_description => p_desc,
    p_visibility => 'private', p_registration_mode => 'open',
    p_bracket_type => 'pool_knockout', p_match_format => 'two_of_three',
    p_entry_format => 'singles', p_facility_id => p_facility,
    p_venue_name => p_venue, p_city => p_city, p_logo_url => p_logo,
    p_pool_size => 4::smallint, p_qualifiers_per_pool => 2::smallint);
  PERFORM pg_temp.staff_off(p_org);

  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_open_registration(v_t.id, v_ver);
  FOR i IN 1..array_length(p_players, 1) LOOP
    PERFORM pg_temp.as_user(p_players[i]);
    PERFORM public.tournament_register(v_t.id, NULL);
  END LOOP;
  -- One transaction freezes now(): spread the sign-ups over the last 10 days.
  UPDATE tournament_registrations tr
     SET registered_at = now() - interval '10 days'
                         + array_position(p_players, tr.user_id) * interval '13 hours'
   WHERE tr.tournament_id = v_t.id;
  IF p_stage = 'open' THEN RETURN v_t.id; END IF;

  PERFORM pg_temp.as_user(p_org);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_close_registration(v_t.id, v_ver);
  IF p_stage = 'closed' THEN RETURN v_t.id; END IF;

  SELECT array_agg(tr.id ORDER BY array_position(p_players, tr.user_id)) INTO v_order
    FROM tournament_registrations tr
   WHERE tr.tournament_id = v_t.id AND tr.status = 'registered';
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_set_seeds(v_t.id, v_order, v_ver);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_generate_pools(v_t.id, v_ver);
  RETURN v_t.id;
END; $$;

CREATE OR REPLACE FUNCTION pg_temp.knockout(p_t uuid, p_org uuid) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_ver integer;
BEGIN
  PERFORM pg_temp.as_user(p_org);
  SELECT version INTO v_ver FROM tournaments WHERE id = p_t;
  PERFORM public.tournament_generate_knockout(p_t, v_ver);
END; $$;

-- Move a tournament's calendar: start p_start days from today (may be negative).
CREATE OR REPLACE FUNCTION pg_temp.redate(p_t uuid, p_start integer, p_days integer DEFAULT 1)
RETURNS void LANGUAGE sql AS $$
  UPDATE tournaments SET
    registration_opens_at  = (current_date + p_start - 30) + time '09:00',
    registration_closes_at = (current_date + p_start - 3)  + time '20:00',
    start_date             = ((current_date + p_start) + time '09:00') AT TIME ZONE 'America/Toronto',
    end_date               = ((current_date + p_start + p_days) + time '18:00') AT TIME ZONE 'America/Toronto'
  WHERE id = p_t;
$$;

-- League session played end to end (organizer declines so he is not paired).
CREATE OR REPLACE FUNCTION pg_temp.play_session(
  p_session uuid, p_org uuid, p_players uuid[], p_winners text[], p_scores text[])
RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; i integer := 0; v_v integer;
BEGIN
  FOR i IN 1..array_length(p_players, 1) LOOP
    PERFORM pg_temp.as_user(p_players[i]);
    PERFORM session_confirm_presence(p_session, 'confirmed', NULL);
  END LOOP;
  PERFORM pg_temp.as_user(p_org);
  PERFORM session_confirm_presence(p_session, 'declined', NULL);
  SELECT version INTO v_v FROM sessions WHERE id = p_session;
  PERFORM session_generate_sheet(p_session, v_v);
  SELECT version INTO v_v FROM sessions WHERE id = p_session;
  PERFORM session_publish_sheet(p_session, v_v);
  i := 0;
  FOR r IN SELECT id, version FROM session_matches
            WHERE session_id = p_session ORDER BY round_number, created_at LOOP
    i := i + 1;
    PERFORM session_record_score(r.id, p_winners[i]::pairing_team, p_scores[i],
                                 'completed', r.version);
  END LOOP;
END; $$;

DO $$
DECLARE
  v_org uuid;
  v_tennis uuid;
  v_ntrp uuid;
  v_ids uuid[];
  v_fake record;
  v_tp uuid[] := '{}';
  v_lp uuid[] := '{}';
  v_t1 uuid; v_t2 uuid; v_t3 uuid; v_t4 uuid; v_t5 uuid;
  v_league leagues;
  v_season seasons;
  v_s sessions;
  v_tz text := 'America/Toronto';
  v_today date := (now() AT TIME ZONE 'America/Toronto')::date;
  v_thu date;
  v_stade uuid := '51d833c5-b7bb-45e3-8e88-56e07c1fa388';   -- Stade IGA intérieur dur
  v_clay  uuid := 'e744556c-6f9a-4fe4-8cd8-c3965d384f8a';   -- Stade IGA terre battue
  v_long  uuid := '77d64801-7eb6-4b4e-9b2a-eb217d296ffc';   -- Complexe sportif Longueuil
  v_monk  uuid := '3cf74af5-a31a-4734-883d-c35aba159343';   -- Club de Tennis de Monkland
  v_n integer;
  v_uid uuid;
  v_prs uuid;
BEGIN
  SELECT id INTO v_org FROM auth.users WHERE email = 'demo@rallia.ca';
  SELECT id INTO v_tennis FROM sport WHERE name = 'tennis';
  IF v_org IS NULL THEN RAISE EXCEPTION 'demo@rallia.ca not found'; END IF;
  IF EXISTS (SELECT 1 FROM player WHERE id = v_org AND is_certified_organizer) THEN
    RAISE EXCEPTION 'demo@rallia.ca is a certified organizer: demo results would award Points Rallia';
  END IF;
  UPDATE profile SET is_demo = true WHERE id = v_org AND NOT is_demo;

  -- ---------------- cleanup -------------------------------------------------
  SELECT array_agg(id) INTO v_ids FROM tournaments WHERE organizer_id = v_org;
  IF EXISTS (SELECT 1 FROM lt_registration_payment p
               JOIN tournament_registrations r ON r.id = p.tournament_registration_id
              WHERE r.tournament_id = ANY (coalesce(v_ids, '{}'))) THEN
    RAISE EXCEPTION 'a demo tournament carries a payment row; aborting';
  END IF;
  -- Only demo players may ever sit in the demo events.
  IF EXISTS (SELECT 1 FROM tournament_registrations r JOIN profile p ON p.id = r.user_id
              WHERE r.tournament_id = ANY (coalesce(v_ids, '{}'))
                AND p.email NOT LIKE '%@rallia.invalid') THEN
    RAISE EXCEPTION 'a real player is registered in a demo tournament; aborting';
  END IF;
  DELETE FROM notification n
   WHERE n.payload->>'tournamentId' IN (SELECT id::text FROM unnest(coalesce(v_ids,'{}')) id)
      OR n.user_id IN (SELECT id FROM profile WHERE email LIKE '%@rallia.invalid');
  DELETE FROM leagues_tournaments_audit
   WHERE entity_id IN (SELECT id FROM tournaments WHERE organizer_id = v_org
                       UNION SELECT id FROM leagues WHERE organizer_id = v_org);
  DELETE FROM tournament_round_deadlines WHERE tournament_id = ANY (coalesce(v_ids,'{}'));
  DELETE FROM tournament_matches WHERE tournament_id = ANY (coalesce(v_ids,'{}'));
  DELETE FROM tournament_registrations WHERE tournament_id = ANY (coalesce(v_ids,'{}'));
  DELETE FROM tournaments WHERE organizer_id = v_org;
  DELETE FROM leagues WHERE organizer_id = v_org;
  DELETE FROM auth.users WHERE email LIKE '%@rallia.invalid';

  -- ---------------- fake players ---------------------------------------------
  SET LOCAL session_replication_role = replica;
  FOR v_fake IN
    SELECT * FROM (VALUES
      -- tournaments, best seed first
      (1,'t','Maxime','Tremblay','male',4.5),(2,'t','Valérie','Gagnon','female',4.5),
      (3,'t','Samuel','Côté','male',4.5),(4,'t','Karim','Haddad','male',4.5),
      (5,'t','Camille','Roy','female',4.0),(6,'t','Antoine','Bouchard','male',4.0),
      (7,'t','Sofia','Rossi','female',4.0),(8,'t','Gabriel','Morin','male',4.0),
      (9,'t','Chloé','Lavoie','female',4.0),(10,'t','Daniel','Nguyen','male',4.0),
      (11,'t','Léa','Gauthier','female',4.0),(12,'t','Mathieu','Bergeron','male',4.0),
      (13,'t','Nadia','Benali','female',3.5),(14,'t','Olivier','Fortin','male',3.5),
      (15,'t','Amélie','Pelletier','female',3.5),(16,'t','Hugo','Lefebvre','male',3.5),
      -- league
      (17,'l','Sophie','Paquette','female',3.5),(18,'l','Youssef','El Amrani','male',3.5),
      (19,'l','Mei','Chen','female',3.5),(20,'l','Carlos','Mendes','male',3.5),
      (21,'l','Priya','Nair','female',3.5),(22,'l','Thomas','Girard','male',3.0),
      (23,'l','Jade','Caron','female',3.0),(24,'l','Félix','Dubé','male',3.0)
    ) AS f(n, grp, first, last, gender, rating)
    ORDER BY n
  LOOP
    INSERT INTO auth.users (instance_id, id, aud, role, email, encrypted_password,
      email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, recovery_token, email_change_token_new, email_change,
      email_change_token_current, reauthentication_token, phone_change, phone_change_token,
      email_change_confirm_status, is_sso_user, is_anonymous)
    VALUES ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated',
      'authenticated',
      'demo.' || lower(translate(v_fake.first, 'éèêëàâîïôöûüçÉ', 'eeeeaaiioouucE')) || '.'
        || lower(replace(translate(v_fake.last, 'éèêëàâîïôöûüçÉ', 'eeeeaaiioouucE'), ' ', ''))
        || '@rallia.invalid',
      '', now(), '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('demo_player', true), now() - interval '60 days', now(),
      '', '', '', '', '', '', '', '', 0, false, false)
    RETURNING id INTO v_uid;

    INSERT INTO profile (id, email, first_name, last_name, display_name, is_active,
      is_demo, onboarding_completed, account_status, email_status, preferred_locale,
      created_at, updated_at)
    SELECT v_uid, u.email, v_fake.first, v_fake.last, NULL, false,
           true, true, 'active', 'bouncing', 'fr-CA', now() - interval '60 days', now()
      FROM auth.users u WHERE u.id = v_uid;
    INSERT INTO player (id, gender, push_notifications_enabled, notification_match_requests,
      notification_messages, notification_reminders, created_at, updated_at)
    VALUES (v_uid, v_fake.gender::gender_enum, false, false, false, false,
            now() - interval '60 days', now());

    SELECT rs.id INTO v_ntrp FROM rating_score rs JOIN rating_system sy ON sy.id = rs.rating_system_id
     WHERE sy.code = 'ntrp' AND rs.value = v_fake.rating;
    INSERT INTO player_rating_score (player_id, rating_score_id, is_certified, source,
                                     badge_status, assigned_at)
    VALUES (v_uid, v_ntrp, false, 'self_reported', 'self_declared', now())
    RETURNING id INTO v_prs;
    INSERT INTO player_sport (player_id, sport_id, is_primary, is_active, active_rating_score_id)
    VALUES (v_uid, v_tennis, true, true, v_prs);

    INSERT INTO notification_preference (user_id, notification_type, channel, enabled)
    SELECT v_uid, e.enumlabel::notification_type_enum, c.ch::delivery_channel_enum, false
      FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid AND t.typname = 'notification_type_enum'
     CROSS JOIN (VALUES ('email'),('sms'),('push')) c(ch)
    ON CONFLICT (user_id, notification_type, channel) DO UPDATE SET enabled = false;

    IF v_fake.grp = 't' THEN v_tp := v_tp || v_uid; ELSE v_lp := v_lp || v_uid; END IF;
  END LOOP;
  SET LOCAL session_replication_role = origin;

  -- ---------------- tournaments ------------------------------------------------
  -- 1. Registration open, 11 of 16.
  v_t1 := pg_temp.build('Classique du printemps 2027', v_org, v_tp[1:11], 'open',
    'Simple ouvert 3.5 et plus. Quatre poules de quatre, puis tableau final à 8. Deux sets gagnants, super bris d''égalité au troisième.',
    v_stade, 'Stade IGA', 'Montréal');
  PERFORM pg_temp.redate(v_t1, 40);
  UPDATE tournaments SET registration_opens_at = now() - interval '10 days' WHERE id = v_t1;

  -- 2. Full, closed, nothing seeded or drawn: Jean seeds and launches the draw.
  v_t2 := pg_temp.build('Omnium d''hiver de Montréal', v_org, v_tp, 'closed',
    'Simple ouvert 3.5 et plus. Quatre poules de quatre, les deux premiers de chaque poule passent au tableau final.',
    v_stade, 'Stade IGA', 'Montréal');
  PERFORM pg_temp.redate(v_t2, 5);
  UPDATE tournaments SET registration_closes_at = now() - interval '2 hours' WHERE id = v_t2;
  UPDATE tournament_registrations SET seed_rank = NULL WHERE tournament_id = v_t2;

  -- 3. Pools in progress: 13 of 24 pool games in.
  v_t3 := pg_temp.build('Défi intérieur de Longueuil', v_org, v_tp, 'pools',
    'Simple ouvert 3.5 et plus en salle. Les joueurs entrent leurs scores, le classement des poules se met à jour tout seul.',
    v_long, 'Complexe sportif Longueuil', 'Longueuil');
  PERFORM pg_temp.settle(v_t3, v_org, 'pool', 13);
  PERFORM pg_temp.redate(v_t3, -4, 50);

  -- 4. Pools done, knockout drawn, quarterfinals played: semifinals live.
  v_t4 := pg_temp.build('Coupe Jarry sur terre battue', v_org, v_tp, 'pools',
    'Simple ouvert 3.5 et plus sur terre battue intérieure. Poules, puis tableau final à 8.',
    v_clay, 'Stade IGA (terre battue)', 'Montréal');
  PERFORM pg_temp.settle(v_t4, v_org, 'pool');
  PERFORM pg_temp.knockout(v_t4, v_org);
  PERFORM pg_temp.settle(v_t4, v_org, 'main', NULL, 7, 1);
  PERFORM pg_temp.redate(v_t4, -9, 55);

  -- 5. Completed with a champion.
  v_t5 := pg_temp.build('Omnium d''automne 2026', v_org, v_tp, 'pools',
    'Simple ouvert 3.5 et plus. Seize joueurs, quatre poules, un champion.',
    v_stade, 'Stade IGA', 'Montréal');
  PERFORM pg_temp.settle(v_t5, v_org, 'pool');
  PERFORM pg_temp.knockout(v_t5, v_org);
  PERFORM pg_temp.settle(v_t5, v_org, 'main', NULL, 4);
  PERFORM pg_temp.redate(v_t5, -38, 1);
  UPDATE tournaments SET completed_at = end_date WHERE id = v_t5 AND status = 'completed';

  -- Open deadlines must not lapse during the demo period, or the resolver
  -- would settle the pending games as walkovers.
  UPDATE tournament_round_deadlines SET deadline_at = now() + interval '45 days'
   WHERE tournament_id IN (v_t3, v_t4) AND deadline_at < now() + interval '45 days';
  UPDATE tournament_round_deadlines d SET deadline_at = t.end_date
    FROM tournaments t WHERE t.id = v_t5 AND d.tournament_id = t.id;

  -- ---------------- league -------------------------------------------------------
  PERFORM pg_temp.as_user(v_org);
  PERFORM pg_temp.staff_on(v_org);
  v_league := league_create(
    p_name => 'Ligue du jeudi du Plateau', p_sport_id => v_tennis,
    p_description => 'Ligue de simple hebdomadaire pour les 3.0 à 4.0. On se présente chaque jeudi, on joue deux sets, on grimpe au classement.',
    p_visibility => 'private', p_join_mode => 'approval',
    p_facility_id => v_monk, p_venue_name => 'Club de Tennis de Monkland',
    p_min_rating => 3.0, p_max_rating => 4.0);
  PERFORM pg_temp.staff_off(v_org);

  FOR i IN 1..8 LOOP
    INSERT INTO league_members (league_id, user_id, role, status, approved_at)
    VALUES (v_league.id, v_lp[i], 'member', 'active', now() - interval '20 days')
    ON CONFLICT (league_id, user_id) DO UPDATE SET status = 'active';
  END LOOP;

  v_thu := v_today + ((4 - extract(isodow FROM v_today)::int + 7) % 7);
  IF v_thu = v_today THEN v_thu := v_today + 7; END IF;

  PERFORM pg_temp.as_user(v_org);
  v_season := season_create(p_league_id => v_league.id, p_name => 'Hiver 2027',
    p_start_date => v_thu - 14, p_end_date => v_thu + 77);
  v_season := season_open(v_season.id, v_season.version);

  PERFORM pg_temp.as_user(v_org);
  v_s := session_create(p_season_id => v_season.id, p_name => 'Semaine 1',
    p_scheduled_at => now() + interval '3 days', p_timezone => v_tz,
    p_duration_minutes => 120::smallint, p_facility_id => v_monk,
    p_venue_name => 'Club de Tennis de Monkland', p_pairing_mode => 'by_rank');
  v_s := session_publish(v_s.id, now() + interval '2 days', v_s.version);
  PERFORM pg_temp.play_session(v_s.id, v_org, v_lp,
    ARRAY['a','b','a','a'], ARRAY['6-4 6-3','4-6 6-7','6-2 3-6 10-7','7-5 6-4']);
  UPDATE sessions
     SET scheduled_at = ((v_thu - 14) + time '19:00') AT TIME ZONE v_tz,
         confirmation_deadline_at = ((v_thu - 15) + time '19:00') AT TIME ZONE v_tz
   WHERE id = v_s.id;

  PERFORM pg_temp.as_user(v_org);
  v_s := session_create(p_season_id => v_season.id, p_name => 'Semaine 2',
    p_scheduled_at => now() + interval '3 days', p_timezone => v_tz,
    p_duration_minutes => 120::smallint, p_facility_id => v_monk,
    p_venue_name => 'Club de Tennis de Monkland', p_pairing_mode => 'by_rank');
  v_s := session_publish(v_s.id, now() + interval '2 days', v_s.version);
  PERFORM pg_temp.play_session(v_s.id, v_org, v_lp,
    ARRAY['b','a','b','a'], ARRAY['3-6 5-7','6-3 6-1','6-7 4-6','6-4 4-6 10-8']);
  UPDATE sessions
     SET scheduled_at = ((v_thu - 7) + time '19:00') AT TIME ZONE v_tz,
         confirmation_deadline_at = ((v_thu - 8) + time '19:00') AT TIME ZONE v_tz
   WHERE id = v_s.id;

  PERFORM pg_temp.as_user(v_org);
  v_s := session_create(p_season_id => v_season.id, p_name => 'Semaine 3',
    p_scheduled_at => (v_thu + time '19:00') AT TIME ZONE v_tz, p_timezone => v_tz,
    p_duration_minutes => 120::smallint, p_facility_id => v_monk,
    p_venue_name => 'Club de Tennis de Monkland', p_pairing_mode => 'by_rank');
  v_s := session_publish(v_s.id, ((v_thu - 1) + time '12:00') AT TIME ZONE v_tz, v_s.version);
  FOR i IN 1..8 LOOP
    PERFORM pg_temp.as_user(v_lp[i]);
    PERFORM session_confirm_presence(v_s.id, 'confirmed', NULL);
  END LOOP;
  PERFORM pg_temp.as_user(v_org);
  PERFORM session_confirm_presence(v_s.id, 'declined', NULL);

  -- ---------------- guards ---------------------------------------------------------
  IF EXISTS (SELECT 1 FROM admin WHERE id = v_org) THEN
    RAISE EXCEPTION 'demo account left with a staff role';
  END IF;
  IF EXISTS (SELECT 1 FROM tournament_ranking_points WHERE tournament_id IN (v_t1,v_t2,v_t3,v_t4,v_t5)) THEN
    RAISE EXCEPTION 'demo results awarded Points Rallia';
  END IF;
  SELECT count(*) INTO v_n FROM notification n
    JOIN profile p ON p.id = n.user_id
   WHERE n.created_at >= now() AND p.email NOT LIKE '%@rallia.invalid' AND n.user_id <> v_org;
  IF v_n > 0 THEN
    RAISE EXCEPTION 'the seed notified % real user(s)', v_n;
  END IF;
END $$;

COMMIT;
