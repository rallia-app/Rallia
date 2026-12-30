-- The rest: feedback, court contacts, booking systems, reports, referrals, old lists, accounts.

-- ---------------------------------------------------------------------------
-- Feedback: who sent a message, and from which phone, moves out of the board.
-- ---------------------------------------------------------------------------
CREATE TABLE public.feedback_sender (
  feedback_id uuid PRIMARY KEY REFERENCES public.feedback(id) ON DELETE CASCADE,
  player_id uuid REFERENCES public.player(id) ON DELETE SET NULL,
  app_version text,
  device_info jsonb
);
CREATE INDEX idx_feedback_sender_player_id ON public.feedback_sender (player_id);
ALTER TABLE public.feedback_sender ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.feedback_sender FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.feedback_sender TO service_role;
COMMENT ON TABLE public.feedback_sender IS 'Who sent a feedback message and from which phone. Server only: feedback is a board every player reads.';

INSERT INTO public.feedback_sender (feedback_id, player_id, app_version, device_info)
SELECT id, player_id, app_version, device_info FROM public.feedback
 WHERE player_id IS NOT NULL OR app_version IS NOT NULL OR device_info IS NOT NULL;

ALTER TABLE public.feedback DISABLE TRIGGER USER;
UPDATE public.feedback SET player_id = NULL, app_version = NULL, device_info = NULL
 WHERE id IN (SELECT feedback_id FROM public.feedback_sender);
ALTER TABLE public.feedback ENABLE TRIGGER USER;

CREATE FUNCTION private.my_feedback_ids()
RETURNS SETOF uuid
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$ SELECT feedback_id FROM public.feedback_sender WHERE player_id = (SELECT auth.uid()); $$;
REVOKE ALL ON FUNCTION private.my_feedback_ids() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.my_feedback_ids() TO authenticated;

-- player_id is still set while the insert hands the row back to its sender.
ALTER POLICY "Users can view own feedback" ON public.feedback
  USING (player_id = (SELECT auth.uid()) OR id IN (SELECT private.my_feedback_ids()));

-- The answer of the team, the status and the votes are never the sender's to write.
CREATE FUNCTION private.reset_new_feedback()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write() THEN
    NEW.status := 'new';
    NEW.admin_notes := NULL;
    NEW.upvote_count := 0;
    NEW.hidden_at := NULL;
    NEW.created_at := now();
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.reset_new_feedback() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER trg_reset_new_feedback BEFORE INSERT ON public.feedback
  FOR EACH ROW EXECUTE FUNCTION private.reset_new_feedback();

CREATE FUNCTION private.move_feedback_sender()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  INSERT INTO public.feedback_sender (feedback_id, player_id, app_version, device_info)
  VALUES (NEW.id, NEW.player_id, NEW.app_version, NEW.device_info);
  UPDATE public.feedback SET player_id = NULL, app_version = NULL, device_info = NULL WHERE id = NEW.id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.move_feedback_sender() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER zz_move_feedback_sender AFTER INSERT ON public.feedback
  FOR EACH ROW WHEN (NEW.player_id IS NOT NULL OR NEW.app_version IS NOT NULL OR NEW.device_info IS NOT NULL)
  EXECUTE FUNCTION private.move_feedback_sender();

ALTER POLICY "Users can view all votes" ON public.feedback_vote USING (player_id = (SELECT auth.uid()));
ALTER POLICY "Users can view all votes" ON public.feedback_vote RENAME TO "Users can view their own votes";

CREATE OR REPLACE FUNCTION public.review_prompt_eligibility()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_player      uuid := auth.uid();
    v_prompts     integer;
    v_last_shown  timestamptz;
    v_feedbacks   integer;
    v_open_ticket boolean;
    v_bad_recent  boolean;
BEGIN
    IF v_player IS NULL THEN
        RETURN jsonb_build_object('eligible', false, 'reason', 'not_authenticated');
    END IF;

    SELECT count(*), max(shown_at)
      INTO v_prompts, v_last_shown
      FROM player_review_prompt
     WHERE player_id = v_player
       AND shown_at >= now() - interval '365 days';

    IF v_prompts >= 2 THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'throttled_year',
            'prompts_in_window', v_prompts
        );
    END IF;

    IF v_last_shown IS NOT NULL AND v_last_shown >= now() - interval '90 days' THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'throttled_recent',
            'prompts_in_window', v_prompts
        );
    END IF;

    SELECT count(DISTINCT mf.match_id)
      INTO v_feedbacks
      FROM match_feedback mf
     WHERE mf.reviewer_id = v_player;

    IF v_feedbacks < 3 THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'not_enough_feedback',
            'feedbacks_submitted', v_feedbacks
        );
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM feedback f JOIN feedback_sender s ON s.feedback_id = f.id
         WHERE s.player_id = v_player
           AND f.status IN ('new', 'reviewed', 'in_progress')
    ) INTO v_open_ticket;

    IF v_open_ticket THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'open_feedback',
            'feedbacks_submitted', v_feedbacks
        );
    END IF;

    SELECT EXISTS (
        SELECT 1
          FROM match_participant mp
          JOIN match m ON m.id = mp.match_id
         WHERE mp.player_id = v_player
           AND m.match_date >= (current_date - 14)
           AND (
                EXISTS (
                    SELECT 1 FROM match_outcome_answer moa
                     WHERE moa.participant_id = mp.id
                       AND moa.outcome IN ('mutual_cancel', 'opponent_no_show')
                )
             OR EXISTS (
                    SELECT 1 FROM match_player_review r
                     WHERE r.participant_id = mp.id AND r.showed_up IS FALSE
                )
             OR m.cancelled_at IS NOT NULL
           )
        UNION ALL
        SELECT 1
          FROM match_result mr
          JOIN match_participant mp ON mp.match_id = mr.match_id
         WHERE mp.player_id = v_player
           AND mr.disputed IS TRUE
           AND mr.updated_at >= now() - interval '14 days'
    ) INTO v_bad_recent;

    IF v_bad_recent THEN
        RETURN jsonb_build_object(
            'eligible', false, 'reason', 'recent_bad_experience',
            'feedbacks_submitted', v_feedbacks
        );
    END IF;

    RETURN jsonb_build_object(
        'eligible', true,
        'reason', 'ok',
        'feedbacks_submitted', v_feedbacks,
        'prompts_in_window', v_prompts
    );
END;
$function$;

-- ---------------------------------------------------------------------------
-- Court contacts: the general and booking ones are public, notes are not.
-- ---------------------------------------------------------------------------
CREATE TABLE public.facility_contact_note (
  contact_id uuid PRIMARY KEY REFERENCES public.facility_contact(id) ON DELETE CASCADE,
  notes text NOT NULL
);
ALTER TABLE public.facility_contact_note ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.facility_contact_note FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.facility_contact_note TO authenticated;
GRANT ALL ON public.facility_contact_note TO service_role;
COMMENT ON TABLE public.facility_contact_note IS 'Internal notes on a court contact, for the club and the Rallia team. facility_contact is public.';

INSERT INTO public.facility_contact_note (contact_id, notes)
SELECT id, notes FROM public.facility_contact WHERE btrim(notes) <> '';
ALTER TABLE public.facility_contact DISABLE TRIGGER USER;
UPDATE public.facility_contact SET notes = NULL WHERE notes IS NOT NULL;
ALTER TABLE public.facility_contact ENABLE TRIGGER USER;

ALTER POLICY "Anyone can view facility contacts" ON public.facility_contact
  USING (contact_type IN ('general', 'reservation'));
CREATE POLICY "Club admins view every contact" ON public.facility_contact
  FOR SELECT TO authenticated USING (private.can_manage_facility(facility_id));

CREATE POLICY "Club admins manage contact notes" ON public.facility_contact_note
  FOR ALL TO authenticated
  USING (EXISTS (SELECT 1 FROM public.facility_contact c WHERE c.id = contact_id AND private.can_manage_facility(c.facility_id)))
  WITH CHECK (EXISTS (SELECT 1 FROM public.facility_contact c WHERE c.id = contact_id AND private.can_manage_facility(c.facility_id)));

CREATE FUNCTION private.move_contact_note()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
  IF btrim(NEW.notes) <> '' THEN
    INSERT INTO public.facility_contact_note (contact_id, notes) VALUES (NEW.id, NEW.notes)
    ON CONFLICT (contact_id) DO UPDATE SET notes = EXCLUDED.notes;
  END IF;
  UPDATE public.facility_contact SET notes = NULL WHERE id = NEW.id;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.move_contact_note() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER zz_move_contact_note AFTER INSERT OR UPDATE ON public.facility_contact
  FOR EACH ROW WHEN (NEW.notes IS NOT NULL) EXECUTE FUNCTION private.move_contact_note();

-- ---------------------------------------------------------------------------
-- Outside booking systems: the app itself reads these settings, guests included.
-- ---------------------------------------------------------------------------
COMMENT ON COLUMN public.data_provider.api_config IS 'Public settings the app needs to read court times. Everyone can read them: never put a key, token or password here.';
ALTER TABLE public.data_provider ADD CONSTRAINT data_provider_config_holds_no_secret
  CHECK (api_config::text !~* '"[^"]*(key|secret|token|passw|credential|authorization|bearer)[^"]*"\s*:') NOT VALID;

-- ---------------------------------------------------------------------------
-- Reports: the person who sent one reads what they wrote, not the team's side.
-- ---------------------------------------------------------------------------
REVOKE ALL ON public.player_report, public.facility_report, public.report FROM anon;
REVOKE SELECT ON public.player_report, public.facility_report, public.report FROM authenticated;
GRANT SELECT (id, reporter_id, reported_player_id, report_type, description, evidence_urls, related_match_id, status, created_at, updated_at)
  ON public.player_report TO authenticated;
GRANT SELECT (id, reporter_id, facility_id, reason, description, suggested_value, status, created_at, updated_at)
  ON public.facility_report TO authenticated;
GRANT SELECT (id, reporter_id, reported_id, match_id, reason, description, status, created_at, updated_at)
  ON public.report TO authenticated;

-- ---------------------------------------------------------------------------
-- Referrals: players see a count, and only a new account gets an inviter.
-- ---------------------------------------------------------------------------
DROP POLICY "Users can view clicks for own referral code" ON public.referral_link_click;
REVOKE ALL ON public.referral_link_click FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.attribute_referral(p_referral_code character varying, p_new_player_id uuid, p_new_player_email text DEFAULT NULL::text, p_invitation_type text DEFAULT 'referral'::text, p_target_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_referrer_id UUID;
BEGIN
  IF auth.uid() IS NOT NULL AND p_new_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_new_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.profile WHERE id = p_new_player_id AND created_at < now() - interval '30 days') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Account is not new');
  END IF;

  -- Channel attribution (flyer / poster / social): no referring user
  IF p_invitation_type IN ('flyer', 'poster', 'social') THEN
    IF EXISTS(SELECT 1 FROM public.profile WHERE id = p_new_player_id AND referred_by IS NOT NULL) THEN
      RETURN jsonb_build_object('success', false, 'error', 'Already referred');
    END IF;

    UPDATE public.profile
    SET referral_invitation_type = p_invitation_type
    WHERE id = p_new_player_id;

    RETURN jsonb_build_object('success', true, 'referrer_id', NULL);
  END IF;

  -- Referral attribution (referral / match / group / community): tied to a user
  SELECT id INTO v_referrer_id
  FROM public.profile
  WHERE referral_code = UPPER(p_referral_code);

  IF v_referrer_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Invalid referral code');
  END IF;

  IF v_referrer_id = p_new_player_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Cannot refer yourself');
  END IF;

  IF EXISTS(SELECT 1 FROM public.profile WHERE id = p_new_player_id AND referred_by IS NOT NULL) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Already referred');
  END IF;

  UPDATE public.profile
  SET referred_by = v_referrer_id,
      referral_invitation_type = COALESCE(p_invitation_type, 'referral'),
      referral_target_id = p_target_id
  WHERE id = p_new_player_id;

  RETURN jsonb_build_object('success', true, 'referrer_id', v_referrer_id);
END;
$function$;

-- ---------------------------------------------------------------------------
-- Old sign-up lists no page uses any more.
-- ---------------------------------------------------------------------------
DROP POLICY "anyone can insert beta signup" ON public.beta_signup;
DROP POLICY "anonymous can insert waitlist" ON public.waitlist_signup;
DROP POLICY "anyone can insert player interest" ON public.player_interest;
REVOKE ALL ON public.beta_signup, public.waitlist_signup, public.player_interest FROM anon, authenticated;

-- ---------------------------------------------------------------------------
-- Accounts: deletion goes through the delete-account function only.
-- ---------------------------------------------------------------------------
DROP POLICY "Users can delete their own profile" ON public.profile;
DROP POLICY "Users can delete their own player data" ON public.player;

CREATE OR REPLACE FUNCTION public.complete_onboarding(p_player_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_caller uuid := auth.uid();
  v_target uuid := coalesce(p_player_id, auth.uid());
  v_gaps   text[];
begin
  if v_target is null then
    raise exception 'complete_onboarding: no player' using errcode = '42501';
  end if;

  -- Only the player themselves or the service role (web API routes) may
  -- complete. Admins read gaps; they do not complete on a player's behalf.
  if v_target is distinct from v_caller
     and coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'complete_onboarding: not allowed' using errcode = '42501';
  end if;

  v_gaps := public.get_onboarding_gaps(v_target);

  -- Asked at sign-up only: get_onboarding_gaps() also runs for players who joined before.
  if not exists (select 1 from public.profile where id = v_target and btrim(first_name) <> '') then
    v_gaps := array_append(v_gaps, 'name');
  end if;
  if not exists (select 1 from public.player where id = v_target and gender is not null) then
    v_gaps := array_append(v_gaps, 'gender');
  end if;
  -- The website's join and booking pages do not ask for hours.
  if v_target = v_caller
     and not exists (select 1 from public.player_availability where player_id = v_target and is_active) then
    v_gaps := array_append(v_gaps, 'availability');
  end if;

  if cardinality(v_gaps) > 0 then
    return jsonb_build_object('ok', false, 'missing', to_jsonb(v_gaps));
  end if;

  update public.profile
     set onboarding_completed = true
   where id = v_target
     and onboarding_completed is distinct from true;

  return jsonb_build_object('ok', true);
end;
$function$;
