-- ============================================
-- Deadline reminders only promise what will really happen
-- ============================================
-- The app decides an unplayed pairing only when the tournament has automatic
-- scheduling on. Elsewhere the deadline passes and nothing happens, so the
-- reminder must not threaten a forfeit or a decision by the app.
--
-- Run: psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/lt_deadline_reminder_texts_test.sql

BEGIN;
\ir helpers/access_checks.sql

CREATE FUNCTION pg_temp.as_user(p uuid) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claims', json_build_object('sub', p::text)::text, true)::void; $$;

-- An in-progress knockout of 4, organised by p5, with p1/p3 reading French.
CREATE FUNCTION pg_temp.knockout(p_name text) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v_org uuid := pg_temp.person('p5'); v_t tournaments; v_ver int;
BEGIN
  PERFORM pg_temp.as_user(v_org);
  INSERT INTO admin (id, role) VALUES (v_org, 'support') ON CONFLICT (id) DO NOTHING;
  SELECT * INTO v_t FROM public.tournament_create(p_name,
      (SELECT id FROM sport WHERE name = 'tennis'), 4::smallint,
      now() + interval '1 day', now() + interval '20 days', p_visibility => 'public');
  DELETE FROM admin WHERE id = v_org;
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_open_registration(v_t.id, v_ver);
  FOR i IN 1..4 LOOP
    PERFORM pg_temp.as_user(pg_temp.person('p' || i));
    PERFORM public.tournament_register(v_t.id, NULL);
  END LOOP;
  PERFORM pg_temp.as_user(v_org);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_close_registration(v_t.id, v_ver);
  SELECT version INTO v_ver FROM tournaments WHERE id = v_t.id;
  PERFORM public.tournament_generate_bracket(v_t.id, v_ver);
  RETURN v_t.id;
END $$;

CREATE FUNCTION pg_temp.set_deadline(p_t uuid, p_in interval) RETURNS void LANGUAGE sql AS $$
  UPDATE tournament_round_deadlines SET deadline_at = now() + p_in
   WHERE tournament_id = p_t AND bracket_side = 'main' AND round_number = 1; $$;

-- The texts sent for one tournament and tier.
CREATE FUNCTION pg_temp.bodies(p_t uuid, p_tier text, p_fr boolean) RETURNS text[] LANGUAGE sql AS $$
  SELECT COALESCE(array_agg(n.body), '{}') FROM notification n
   WHERE n.type = 'tournament_round_deadline_soon' AND n.target_id = p_t
     AND n.payload ->> 'tier' = p_tier AND public.lt_user_is_fr(n.user_id) = p_fr; $$;

DO $$
DECLARE
  v_off uuid; v_on uuid; v_tier text; v_fr boolean; v_body text; v_bodies text[]; v_n int;
  c_threat constant text := 'forfait|forfeit|tranche|app decides';
BEGIN
  FOR i IN 1..5 LOOP PERFORM pg_temp.add_person('p' || i); END LOOP;
  INSERT INTO player_sport (player_id, sport_id, is_active)
  SELECT id, (SELECT id FROM sport WHERE name = 'tennis'), true FROM person
  ON CONFLICT DO NOTHING;
  UPDATE profile SET preferred_locale = CASE WHEN p.name IN ('p1', 'p3') THEN 'fr-CA' ELSE 'en-US' END::locale_enum
    FROM person p WHERE p.id = profile.id;

  v_off := pg_temp.knockout('[TEST-RT] off');
  v_on  := pg_temp.knockout('[TEST-RT] on');
  UPDATE tournaments SET scheduling_funnel_enabled = (id = v_on) WHERE id IN (v_off, v_on);

  PERFORM pg_temp.set_deadline(v_off, interval '40 hours');
  PERFORM pg_temp.set_deadline(v_on, interval '40 hours');
  PERFORM public.lt_send_tournament_deadline_nudges();
  PERFORM pg_temp.set_deadline(v_off, interval '10 hours');
  PERFORM pg_temp.set_deadline(v_on, interval '10 hours');
  PERFORM public.lt_send_tournament_deadline_nudges();

  FOREACH v_tier IN ARRAY ARRAY['48h', '12h'] LOOP
    FOREACH v_fr IN ARRAY ARRAY[true, false] LOOP
      v_bodies := pg_temp.bodies(v_off, v_tier, v_fr);
      IF cardinality(v_bodies) <> 2 THEN
        RAISE EXCEPTION 'off/%/fr=%: expected 2 reminders, got %', v_tier, v_fr, cardinality(v_bodies);
      END IF;
      FOREACH v_body IN ARRAY v_bodies LOOP
        IF v_body ~* c_threat THEN
          RAISE EXCEPTION 'automatic decisions are off, yet the % reminder says: %', v_tier, v_body;
        END IF;
        IF v_body !~* 'organisateur|organizer' THEN
          RAISE EXCEPTION 'the % reminder should point to the organizer: %', v_tier, v_body;
        END IF;
      END LOOP;

      v_bodies := pg_temp.bodies(v_on, v_tier, v_fr);
      IF cardinality(v_bodies) <> 2 THEN
        RAISE EXCEPTION 'on/%/fr=%: expected 2 reminders, got %', v_tier, v_fr, cardinality(v_bodies);
      END IF;
      FOREACH v_body IN ARRAY v_bodies LOOP
        IF v_body !~* c_threat THEN
          RAISE EXCEPTION 'automatic decisions are on, the % reminder must say what is at stake: %', v_tier, v_body;
        END IF;
        -- An unplayed pairing can also be cancelled or sent to the organizer.
        IF v_body ~* 'sera déclarée forfait|will be forfeited' THEN
          RAISE EXCEPTION 'the % reminder announces a forfeit as certain: %', v_tier, v_body;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;

  -- Why the off texts must stay quiet: past the deadline nothing is decided.
  PERFORM pg_temp.set_deadline(v_off, interval '-1 hour');
  PERFORM public.lt_resolve_due_tournament_matches(false);
  SELECT count(*) INTO v_n FROM tournament_matches
   WHERE tournament_id = v_off AND round_number = 1
     AND (status <> 'pending' OR winner_registration_id IS NOT NULL);
  IF v_n <> 0 THEN
    RAISE EXCEPTION 'with automatic decisions off nothing may be decided, % pairing(s) were', v_n;
  END IF;

  IF has_function_privilege('anon', 'public.lt_send_tournament_deadline_nudges()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.lt_send_tournament_deadline_nudges()', 'EXECUTE') THEN
    RAISE EXCEPTION 'only the server may send reminders';
  END IF;

  RAISE NOTICE 'lt_deadline_reminder_texts_test: ALL PASS';
END $$;

ROLLBACK;
