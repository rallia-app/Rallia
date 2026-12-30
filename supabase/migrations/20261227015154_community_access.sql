-- Communities, groups and their chats: people read what the screens show them,
-- act in their own name, and a moderator edits the community, not its identity.

-- Functions that take "who is acting" keep the parameter for installed apps, but
-- a request from an app or a browser can only name itself.
CREATE FUNCTION private.assert_self(p_player_id uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SET search_path TO ''
AS $$
BEGIN
  IF p_player_id IS NOT NULL
     AND COALESCE((SELECT auth.role()), '') IN ('anon', 'authenticated')
     AND p_player_id IS DISTINCT FROM (SELECT auth.uid()) THEN
    RAISE EXCEPTION 'You can only act in your own name' USING ERRCODE = '42501';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION private.assert_self(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.assert_self(uuid) TO anon, authenticated, service_role;

CREATE FUNCTION private.is_community(p_network_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.network n JOIN public.network_type t ON t.id = n.network_type_id
     WHERE n.id = p_network_id AND t.name = 'community');
$$;
REVOKE ALL ON FUNCTION private.is_community(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.is_community(uuid) TO anon, authenticated, service_role;

-- Guests cannot read network_type.
CREATE FUNCTION private.community_type_id()
RETURNS uuid
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$ SELECT id FROM public.network_type WHERE name = 'community' $$;
REVOKE ALL ON FUNCTION private.community_type_id() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION private.community_type_id() TO anon, authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Reading
-- ---------------------------------------------------------------------------
ALTER POLICY "Anon users can view public networks" ON public.network
  USING (is_private = false AND network_type_id = (SELECT private.community_type_id()));

-- The subqueries below go through the policies of network, so "can be read" means
-- the same thing everywhere.
ALTER POLICY "Anon users can view network members" ON public.network_member
  USING (status = 'active' AND EXISTS (SELECT 1 FROM public.network n WHERE n.id = network_member.network_id));
ALTER POLICY "Authenticated users can view public community members" ON public.network_member
  USING (status = 'active' AND EXISTS (SELECT 1 FROM public.network n WHERE n.id = network_member.network_id AND n.is_private = false));
ALTER POLICY network_member_select ON public.network_member
  USING (player_id = (SELECT auth.uid())
      OR (status = 'active' AND public.is_network_member(network_id, (SELECT auth.uid())))
      OR public.is_network_moderator(network_id, (SELECT auth.uid()))
      OR public.is_network_creator(network_id, (SELECT auth.uid())));

ALTER POLICY "Anon users can view network favorite facilities" ON public.network_favorite_facility
  USING (EXISTS (SELECT 1 FROM public.network n WHERE n.id = network_favorite_facility.network_id));
ALTER POLICY "Anyone can view network favorite facilities" ON public.network_favorite_facility
  USING (EXISTS (SELECT 1 FROM public.network n WHERE n.id = network_favorite_facility.network_id));

-- The activity log says who left and who asked to join; it is written by triggers.
DROP POLICY "Anon users can view group activity for public communities" ON public.group_activity;
DROP POLICY "Authenticated can insert activity" ON public.network_activity;
ALTER POLICY "Members can view community activity" ON public.network_activity
  USING (public.is_network_moderator(network_id, (SELECT auth.uid()))
      OR public.is_network_creator(network_id, (SELECT auth.uid())));

-- ---------------------------------------------------------------------------
-- Members
-- ---------------------------------------------------------------------------
-- In a friends group any member adds friends; in a community a moderator does.
ALTER POLICY network_member_insert ON public.network_member
  WITH CHECK (public.is_network_moderator(network_id, (SELECT auth.uid()))
      OR public.is_network_creator(network_id, (SELECT auth.uid()))
      OR (role = 'member'
          AND public.is_network_member(network_id, (SELECT auth.uid()))
          AND NOT private.is_community(network_id)));

CREATE FUNCTION public.guard_network_member_write()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
DECLARE
  v_uid uuid := (SELECT auth.uid());
  v_founder uuid;
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.added_by := v_uid;
    RETURN NEW;
  END IF;

  IF NEW.network_id IS DISTINCT FROM OLD.network_id OR NEW.player_id IS DISTINCT FROM OLD.player_id THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  IF NEW.added_by IS DISTINCT FROM OLD.added_by THEN
    NEW.added_by := v_uid;
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role
     AND NOT public.is_network_moderator(OLD.network_id, v_uid)
     AND NOT public.is_network_creator(OLD.network_id, v_uid) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;

  -- Same rules as the app: a community keeps its founder, and only the founder
  -- takes the moderator role away.
  IF OLD.status = 'active' AND OLD.player_id <> v_uid AND private.is_community(OLD.network_id) THEN
    SELECT created_by INTO v_founder FROM public.network WHERE id = OLD.network_id;
    IF (OLD.player_id = v_founder AND (NEW.status <> 'active' OR NEW.role <> 'moderator'))
       OR (v_uid IS DISTINCT FROM v_founder AND NEW.status = 'active' AND OLD.role = 'moderator' AND NEW.role <> 'moderator') THEN
      RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_network_member_write() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_network_member_write BEFORE INSERT OR UPDATE ON public.network_member
  FOR EACH ROW EXECUTE FUNCTION public.guard_network_member_write();

-- No app deletes a member row: leaving and removing change its status.
DROP POLICY network_member_delete ON public.network_member;

-- ---------------------------------------------------------------------------
-- The community or group itself
-- ---------------------------------------------------------------------------
CREATE FUNCTION public.guard_network_write()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
DECLARE
  v_editable CONSTANT text[] := '{name,description,cover_image_url,is_private,sport_id,min_rating_score_id,require_certified_rating,updated_at}';
BEGIN
  IF NOT private.is_client_write() THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.is_certified := false;
    NEW.certified_at := NULL;
    NEW.certified_by := NULL;
    NEW.certification_notes := NULL;
    NEW.conversation_id := NULL;
    NEW.invite_code := NULL;
    NEW.archived_at := NULL;
    NEW.member_count := 0;
    RETURN NEW;
  END IF;
  IF (to_jsonb(NEW) - v_editable) IS DISTINCT FROM (to_jsonb(OLD) - v_editable)
     OR (NEW.is_private IS DISTINCT FROM OLD.is_private AND NOT private.is_community(OLD.id)) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'NOT_AUTHORIZED';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_network_write() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_network_write BEFORE INSERT OR UPDATE ON public.network
  FOR EACH ROW EXECUTE FUNCTION public.guard_network_write();

-- The old rule compared two columns of the same row with themselves.
ALTER POLICY match_network_insert_policy ON public.match_network
  WITH CHECK (posted_by = (SELECT auth.uid())
    AND public.is_network_member(network_id, (SELECT auth.uid()))
    AND (public.is_match_creator(match_id, (SELECT auth.uid()))
         OR EXISTS (SELECT 1 FROM public.match_participant mp
                     WHERE mp.match_id = match_network.match_id
                       AND mp.player_id = (SELECT auth.uid()) AND mp.status = 'joined')));

-- ---------------------------------------------------------------------------
-- Chats
-- ---------------------------------------------------------------------------
-- Installed apps delete a chat only to undo one whose people could not be added.
CREATE FUNCTION private.may_undo_conversation(p_conversation_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT EXISTS (SELECT 1 FROM public.conversation c
                  WHERE c.id = p_conversation_id AND c.created_by = (SELECT auth.uid())
                    AND c.conversation_type IN ('direct', 'group')
                    AND num_nonnulls(c.match_id, c.tournament_id, c.tournament_match_id, c.session_match_id) = 0)
     AND NOT EXISTS (SELECT 1 FROM public.message m WHERE m.conversation_id = p_conversation_id)
     AND NOT EXISTS (SELECT 1 FROM public.network n WHERE n.conversation_id = p_conversation_id);
$$;
REVOKE ALL ON FUNCTION private.may_undo_conversation(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.may_undo_conversation(uuid) TO authenticated, service_role;
ALTER POLICY "Creator can delete conversation" ON public.conversation USING (private.may_undo_conversation(id));

-- Same limit as the message box. Older, longer messages stay readable and deletable.
CREATE FUNCTION public.guard_message_length()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN
  IF private.is_client_write() AND char_length(NEW.content) > 2000 THEN
    RAISE EXCEPTION USING ERRCODE = '23514', MESSAGE = 'MESSAGE_TOO_LONG';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_message_length() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER guard_message_length BEFORE INSERT OR UPDATE OF content ON public.message
  FOR EACH ROW EXECUTE FUNCTION public.guard_message_length();

-- ---------------------------------------------------------------------------
-- Same bodies as before, plus the check on who is acting. Someone who comes back
-- after leaving starts again as a member.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.request_to_join_community(p_community_id uuid, p_player_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_player_id UUID;
  v_network_type TEXT;
  v_is_private BOOLEAN;
  v_existing_member_id UUID;
  v_existing_status network_member_status;
  v_member_id UUID;
  v_community_name TEXT;
  v_requester_name TEXT;
  v_moderator RECORD;
  -- Rating check variables
  v_min_rating_score_id UUID;
  v_require_certified BOOLEAN;
  v_min_rating_value DOUBLE PRECISION;
  v_min_rating_system_id UUID;
  v_min_rating_label TEXT;
  v_player_rating_value DOUBLE PRECISION;
  v_player_badge_status TEXT;
BEGIN
  PERFORM private.assert_self(p_player_id);
  -- Use provided player_id or get from auth
  v_player_id := COALESCE(p_player_id, auth.uid());

  IF v_player_id IS NULL THEN
    RAISE EXCEPTION 'Player ID is required';
  END IF;

  -- Verify this is a public community and get its name + rating requirements
  SELECT nt.name, n.is_private, n.name, n.min_rating_score_id, n.require_certified_rating
  INTO v_network_type, v_is_private, v_community_name, v_min_rating_score_id, v_require_certified
  FROM public.network n
  JOIN public.network_type nt ON n.network_type_id = nt.id
  WHERE n.id = p_community_id;

  IF v_network_type IS NULL THEN
    RAISE EXCEPTION 'Community not found';
  END IF;

  IF v_network_type != 'community' THEN
    RAISE EXCEPTION 'This is not a community';
  END IF;

  IF v_is_private = true THEN
    RAISE EXCEPTION 'Cannot request to join a private community';
  END IF;

  -- Rating requirement check
  IF v_min_rating_score_id IS NOT NULL THEN
    -- Get the minimum rating value and its rating system
    SELECT rs.value, rs.rating_system_id, rs.label
    INTO v_min_rating_value, v_min_rating_system_id, v_min_rating_label
    FROM public.rating_score rs
    WHERE rs.id = v_min_rating_score_id;

    -- Look up the player's rating in the same rating system
    SELECT rs.value, prs.badge_status::TEXT
    INTO v_player_rating_value, v_player_badge_status
    FROM public.player_rating_score prs
    JOIN public.rating_score rs ON rs.id = prs.rating_score_id
    WHERE prs.player_id = v_player_id
      AND rs.rating_system_id = v_min_rating_system_id;

    -- Check: player has no rating in this system
    IF v_player_rating_value IS NULL THEN
      RAISE EXCEPTION 'RATING_REQUIRED: You need a rating to join this community (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: player rating is below minimum
    IF v_player_rating_value < v_min_rating_value THEN
      RAISE EXCEPTION 'RATING_TOO_LOW: Your rating does not meet the minimum requirement (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: certified required but player is not certified
    IF v_require_certified AND v_player_badge_status != 'certified' THEN
      RAISE EXCEPTION 'CERTIFIED_REQUIRED: This community requires a certified rating';
    END IF;
  END IF;

  -- Check existing membership status
  SELECT id, status INTO v_existing_member_id, v_existing_status
  FROM public.network_member
  WHERE network_id = p_community_id AND player_id = v_player_id;

  -- Handle based on existing status
  IF v_existing_member_id IS NOT NULL THEN
    IF v_existing_status = 'active' THEN
      RAISE EXCEPTION 'Already a member of this community';
    ELSIF v_existing_status = 'pending' THEN
      RAISE EXCEPTION 'Already have a pending request for this community';
    ELSIF v_existing_status = 'blocked' THEN
      RAISE EXCEPTION 'You are blocked from this community';
    ELSIF v_existing_status = 'removed' THEN
      -- User was previously removed - allow rejoin by updating existing record
      UPDATE public.network_member
      SET status = 'pending',
          role = 'member',
          request_type = 'join_request',
          added_by = v_player_id,
          joined_at = NULL,
          updated_at = NOW()
      WHERE id = v_existing_member_id
      RETURNING id INTO v_member_id;
    END IF;
  ELSE
    -- No existing record - create new pending membership request
    INSERT INTO public.network_member (
      network_id,
      player_id,
      status,
      role,
      request_type,
      added_by
    )
    VALUES (
      p_community_id,
      v_player_id,
      'pending',
      'member',
      'join_request',
      v_player_id  -- Self-requested
    )
    RETURNING id INTO v_member_id;
  END IF;

  -- Get requester's name
  SELECT COALESCE(first_name || ' ' || COALESCE(last_name, ''), display_name, 'Someone')
  INTO v_requester_name
  FROM public.profile
  WHERE id = v_player_id;

  -- Log activity
  INSERT INTO public.network_activity (
    network_id,
    activity_type,
    actor_id,
    target_id,
    metadata
  ) VALUES (
    p_community_id,
    'member_joined',
    v_player_id,
    v_player_id,
    jsonb_build_object('status', 'pending', 'request_type', 'join_request')
  );

  -- Send notification to all moderators
  FOR v_moderator IN
    SELECT nm.player_id
    FROM public.network_member nm
    WHERE nm.network_id = p_community_id
      AND nm.role = 'moderator'
      AND nm.status = 'active'
  LOOP
    INSERT INTO public.notification (
      user_id,
      type,
      target_id,
      title,
      body,
      payload,
      priority
    ) VALUES (
      v_moderator.player_id,
      'community_join_request'::notification_type_enum,
      p_community_id,
      CASE WHEN public.lt_user_is_fr(v_moderator.player_id)
           THEN 'Nouvelle demande'
           ELSE 'New Join Request' END,
      CASE WHEN public.lt_user_is_fr(v_moderator.player_id)
           THEN v_requester_name || ' veut rejoindre ' || v_community_name
           ELSE v_requester_name || ' wants to join ' || v_community_name END,
      jsonb_build_object(
        'communityId', p_community_id,
        'communityName', v_community_name,
        'requesterId', v_player_id,
        'requesterName', v_requester_name,
        'memberId', v_member_id
      ),
      'normal'::notification_priority_enum
    );
  END LOOP;

  RETURN v_member_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.approve_community_member(p_community_id uuid, p_member_id uuid, p_approver_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_approver_id UUID;
  v_is_moderator BOOLEAN;
  v_target_player_id UUID;
  v_community_name TEXT;
BEGIN
  PERFORM private.assert_self(p_approver_id);
  -- Use provided approver_id or get from auth
  v_approver_id := COALESCE(p_approver_id, auth.uid());

  IF v_approver_id IS NULL THEN
    RAISE EXCEPTION 'Approver ID is required';
  END IF;

  -- Verify the approver is a moderator
  SELECT is_network_moderator(p_community_id, v_approver_id) INTO v_is_moderator;

  IF NOT v_is_moderator THEN
    RAISE EXCEPTION 'Only moderators can approve members';
  END IF;

  -- Get target player ID
  SELECT player_id INTO v_target_player_id
  FROM public.network_member
  WHERE id = p_member_id AND network_id = p_community_id AND status = 'pending';

  IF v_target_player_id IS NULL THEN
    RAISE EXCEPTION 'Pending membership not found';
  END IF;

  -- Get community name
  SELECT name INTO v_community_name
  FROM public.network
  WHERE id = p_community_id;

  -- Approve the membership
  -- NOTE: The update_network_member_count trigger automatically increments
  -- member_count when status changes from 'pending' to 'active', so we
  -- do NOT need to manually update member_count here (that was causing double-count)
  UPDATE public.network_member
  SET status = 'active', joined_at = NOW()
  WHERE id = p_member_id;

  -- Log activity
  INSERT INTO public.network_activity (
    network_id,
    activity_type,
    actor_id,
    target_id,
    metadata
  ) VALUES (
    p_community_id,
    'member_joined',
    v_approver_id,
    v_target_player_id,
    jsonb_build_object('status', 'approved', 'approved_by', v_approver_id)
  );

  -- Send notification to the requester
  INSERT INTO public.notification (
    user_id,
    type,
    target_id,
    title,
    body,
    payload,
    priority
  ) VALUES (
    v_target_player_id,
    'community_join_accepted'::notification_type_enum,
    p_community_id,
    CASE WHEN public.lt_user_is_fr(v_target_player_id)
         THEN 'Demande approuvée!'
         ELSE 'Request Approved!' END,
    CASE WHEN public.lt_user_is_fr(v_target_player_id)
         THEN 'Tu es maintenant membre de ' || v_community_name
         ELSE 'You are now a member of ' || v_community_name END,
    jsonb_build_object(
      'communityId', p_community_id,
      'communityName', v_community_name
    ),
    'normal'::notification_priority_enum
  );

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.reject_community_member(p_community_id uuid, p_member_id uuid, p_rejector_id uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_rejector_id UUID;
  v_is_moderator BOOLEAN;
  v_target_player_id UUID;
  v_community_name TEXT;
BEGIN
  PERFORM private.assert_self(p_rejector_id);
  -- Use provided rejector_id or get from auth
  v_rejector_id := COALESCE(p_rejector_id, auth.uid());

  IF v_rejector_id IS NULL THEN
    RAISE EXCEPTION 'Rejector ID is required';
  END IF;

  -- Verify the rejector is a moderator
  SELECT is_network_moderator(p_community_id, v_rejector_id) INTO v_is_moderator;

  IF NOT v_is_moderator THEN
    RAISE EXCEPTION 'Only moderators can reject members';
  END IF;

  -- Get target player ID
  SELECT player_id INTO v_target_player_id
  FROM public.network_member
  WHERE id = p_member_id AND network_id = p_community_id AND status = 'pending';

  IF v_target_player_id IS NULL THEN
    RAISE EXCEPTION 'Pending membership not found';
  END IF;

  -- Get community name
  SELECT name INTO v_community_name
  FROM public.network
  WHERE id = p_community_id;

  -- Delete the membership request
  DELETE FROM public.network_member
  WHERE id = p_member_id;

  -- Send notification to the requester
  INSERT INTO public.notification (
    user_id,
    type,
    target_id,
    title,
    body,
    payload,
    priority
  ) VALUES (
    v_target_player_id,
    'community_join_rejected'::notification_type_enum,
    p_community_id,
    CASE WHEN public.lt_user_is_fr(v_target_player_id)
         THEN 'Demande refusée'
         ELSE 'Request Not Approved' END,
    CASE WHEN public.lt_user_is_fr(v_target_player_id)
         THEN 'Ta demande pour rejoindre ' || v_community_name || ' a été refusée'
         ELSE 'Your request to join ' || v_community_name || ' was not approved' END,
    jsonb_build_object(
      'communityId', p_community_id,
      'communityName', v_community_name
    ),
    'normal'::notification_priority_enum
  );

  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_pending_community_members(p_community_id uuid, p_moderator_id uuid DEFAULT NULL::uuid, p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, player_id uuid, request_type network_member_request_type, added_by uuid, created_at timestamp with time zone, player_name text, player_first_name text, player_last_name text, player_profile_picture text, referrer_name text, rating_value double precision, rating_label text, badge_status text, reputation_score numeric, reputation_tier text, reputation_total_events integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_moderator_id UUID;
  v_is_moderator BOOLEAN;
BEGIN
  PERFORM private.assert_self(p_moderator_id);
  v_moderator_id := COALESCE(p_moderator_id, auth.uid());

  IF v_moderator_id IS NULL THEN
    RAISE EXCEPTION 'Moderator ID is required';
  END IF;

  SELECT is_network_moderator(p_community_id, v_moderator_id) INTO v_is_moderator;

  IF NOT v_is_moderator THEN
    RAISE EXCEPTION 'Only moderators can view pending members';
  END IF;

  RETURN QUERY
  SELECT
    nm.id,
    nm.player_id,
    nm.request_type,
    nm.added_by,
    nm.created_at,
    COALESCE(p.display_name, p.first_name || ' ' || COALESCE(p.last_name, '')) as player_name,
    p.first_name as player_first_name,
    p.last_name as player_last_name,
    p.profile_picture_url as player_profile_picture,
    COALESCE(r.display_name, r.first_name || ' ' || COALESCE(r.last_name, '')) as referrer_name,
    rating.value as rating_value,
    rating.label::text as rating_label,
    rating.badge_status::text as badge_status,
    pr.reputation_score as reputation_score,
    pr.reputation_tier::text as reputation_tier,
    pr.total_events as reputation_total_events
  FROM public.network_member nm
  JOIN public.profile p ON p.id = nm.player_id
  LEFT JOIN public.profile r ON r.id = nm.added_by AND nm.request_type = 'member_referral'
  LEFT JOIN LATERAL (
    SELECT rs2.value, rs2.label, prs2.badge_status
    FROM public.player_rating_score prs2
    JOIN public.rating_score rs2 ON rs2.id = prs2.rating_score_id
    JOIN public.rating_system rsys2 ON rsys2.id = rs2.rating_system_id
      AND rsys2.sport_id = p_sport_id
    WHERE prs2.player_id = nm.player_id
      AND p_sport_id IS NOT NULL
    LIMIT 1
  ) rating ON true
  LEFT JOIN public.player_reputation pr ON pr.player_id = nm.player_id
  WHERE nm.network_id = p_community_id
    AND nm.status = 'pending'
  ORDER BY nm.created_at ASC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.refer_player_to_community(p_community_id uuid, p_referred_player_id uuid, p_referrer_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_referrer_id UUID;
  v_is_referrer_member BOOLEAN;
  v_existing_member UUID;
  v_member_id UUID;
  -- Rating check variables
  v_min_rating_score_id UUID;
  v_require_certified BOOLEAN;
  v_min_rating_value DOUBLE PRECISION;
  v_min_rating_system_id UUID;
  v_min_rating_label TEXT;
  v_player_rating_value DOUBLE PRECISION;
  v_player_badge_status TEXT;
BEGIN
  PERFORM private.assert_self(p_referrer_id);
  -- Use provided referrer_id or get from auth
  v_referrer_id := COALESCE(p_referrer_id, auth.uid());

  IF v_referrer_id IS NULL THEN
    RAISE EXCEPTION 'Referrer ID is required';
  END IF;

  -- Verify the referrer is an active member
  SELECT EXISTS(
    SELECT 1 FROM public.network_member
    WHERE network_id = p_community_id
      AND player_id = v_referrer_id
      AND status = 'active'
  ) INTO v_is_referrer_member;

  IF NOT v_is_referrer_member THEN
    RAISE EXCEPTION 'Only active members can refer other players';
  END IF;

  -- Rating requirement check for the referred player
  SELECT n.min_rating_score_id, n.require_certified_rating
  INTO v_min_rating_score_id, v_require_certified
  FROM public.network n
  WHERE n.id = p_community_id;

  IF v_min_rating_score_id IS NOT NULL THEN
    -- Get the minimum rating value and its rating system
    SELECT rs.value, rs.rating_system_id, rs.label
    INTO v_min_rating_value, v_min_rating_system_id, v_min_rating_label
    FROM public.rating_score rs
    WHERE rs.id = v_min_rating_score_id;

    -- Look up the referred player's rating in the same rating system
    SELECT rs.value, prs.badge_status::TEXT
    INTO v_player_rating_value, v_player_badge_status
    FROM public.player_rating_score prs
    JOIN public.rating_score rs ON rs.id = prs.rating_score_id
    WHERE prs.player_id = p_referred_player_id
      AND rs.rating_system_id = v_min_rating_system_id;

    -- Check: player has no rating in this system
    IF v_player_rating_value IS NULL THEN
      RAISE EXCEPTION 'RATING_REQUIRED: The referred player needs a rating to join this community (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: player rating is below minimum
    IF v_player_rating_value < v_min_rating_value THEN
      RAISE EXCEPTION 'RATING_TOO_LOW: The referred player''s rating does not meet the minimum requirement (minimum: %)', v_min_rating_label;
    END IF;

    -- Check: certified required but player is not certified
    IF v_require_certified AND v_player_badge_status != 'certified' THEN
      RAISE EXCEPTION 'CERTIFIED_REQUIRED: This community requires a certified rating';
    END IF;
  END IF;

  -- Check if player is already a member or has pending request
  SELECT id INTO v_existing_member
  FROM public.network_member
  WHERE network_id = p_community_id AND player_id = p_referred_player_id;

  IF v_existing_member IS NOT NULL THEN
    RAISE EXCEPTION 'Player is already a member or has a pending request';
  END IF;

  -- Create pending membership referral
  INSERT INTO public.network_member (
    network_id,
    player_id,
    status,
    role,
    request_type,
    added_by
  )
  VALUES (
    p_community_id,
    p_referred_player_id,
    'pending',
    'member',
    'member_referral',
    v_referrer_id
  )
  RETURNING id INTO v_member_id;

  -- Log activity
  INSERT INTO public.network_activity (
    network_id,
    activity_type,
    actor_id,
    target_id,
    metadata
  ) VALUES (
    p_community_id,
    'member_joined',
    v_referrer_id,
    p_referred_player_id,
    jsonb_build_object('status', 'pending', 'request_type', 'member_referral')
  );

  RETURN v_member_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_community_access(p_community_id uuid, p_player_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(can_access boolean, is_member boolean, membership_status text, membership_role text, is_public boolean, has_active_moderator boolean, access_reason text)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_community_exists BOOLEAN;
  v_is_public BOOLEAN;
  v_is_archived BOOLEAN;
  v_created_by UUID;
  v_membership_status TEXT;
  v_membership_role TEXT;
  v_has_moderator BOOLEAN;
BEGIN
  PERFORM private.assert_self(p_player_id);
  -- Check if community exists and get basic info
  SELECT
    TRUE,
    NOT n.is_private,
    n.archived_at IS NOT NULL,
    n.created_by
  INTO
    v_community_exists,
    v_is_public,
    v_is_archived,
    v_created_by
  FROM public.network n
  JOIN public.network_type nt ON nt.id = n.network_type_id
  WHERE n.id = p_community_id
    AND nt.name = 'community';

  -- If community doesn't exist, return no access
  IF NOT v_community_exists THEN
    RETURN QUERY SELECT
      FALSE,
      FALSE,
      NULL::TEXT,
      NULL::TEXT,
      FALSE,
      FALSE,
      'Community not found'::TEXT;
    RETURN;
  END IF;

  -- If archived, return no access
  IF v_is_archived THEN
    RETURN QUERY SELECT
      FALSE,
      FALSE,
      NULL::TEXT,
      NULL::TEXT,
      v_is_public,
      FALSE,
      'Community is archived'::TEXT;
    RETURN;
  END IF;

  -- Check if there's an active moderator
  SELECT EXISTS (
    SELECT 1 FROM public.network_member
    WHERE network_id = p_community_id
      AND role = 'moderator'
      AND status = 'active'
  ) INTO v_has_moderator;

  -- If no player_id provided, return public info only
  IF p_player_id IS NULL THEN
    RETURN QUERY SELECT
      v_is_public,
      FALSE,
      NULL::TEXT,
      NULL::TEXT,
      v_is_public,
      v_has_moderator,
      CASE
        WHEN v_is_public THEN 'Public community - view access'
        ELSE 'Login required for access'
      END::TEXT;
    RETURN;
  END IF;

  -- Get membership info (cast to TEXT to avoid type mismatch)
  SELECT
    nm.status::TEXT,
    nm.role::TEXT
  INTO v_membership_status, v_membership_role
  FROM public.network_member nm
  WHERE nm.network_id = p_community_id AND nm.player_id = p_player_id;

  -- Check if player is the creator (always has access)
  IF p_player_id = v_created_by THEN
    RETURN QUERY SELECT
      TRUE,
      COALESCE(v_membership_status = 'active', FALSE),
      v_membership_status,
      v_membership_role,
      v_is_public,
      v_has_moderator,
      'Creator has full access'::TEXT;
    RETURN;
  END IF;

  -- If player is an active member, grant access
  IF v_membership_status = 'active' THEN
    RETURN QUERY SELECT
      TRUE,
      TRUE,
      v_membership_status,
      v_membership_role,
      v_is_public,
      v_has_moderator,
      'Active member'::TEXT;
    RETURN;
  END IF;

  -- If player has a pending request
  IF v_membership_status = 'pending' THEN
    RETURN QUERY SELECT
      v_is_public,  -- FIXED: Allow view access to public communities even with pending request
      FALSE,
      v_membership_status,
      v_membership_role,
      v_is_public,
      v_has_moderator,
      CASE
        WHEN v_is_public THEN 'Membership request pending - view access'
        ELSE 'Membership request pending'
      END::TEXT;
    RETURN;
  END IF;

  -- Player is not a member - FIXED: Allow view access to public communities
  RETURN QUERY SELECT
    v_is_public,  -- FIXED: was FALSE, now respects public status like unauthenticated users
    FALSE,
    NULL::TEXT,
    NULL::TEXT,
    v_is_public,
    v_has_moderator,
    CASE
      WHEN v_is_public THEN 'Public community - view access'
      WHEN NOT v_has_moderator THEN 'Community has no active moderator'
      ELSE 'Membership required'
    END::TEXT;
  RETURN;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_public_communities(p_player_id uuid DEFAULT NULL::uuid, p_sport_id uuid DEFAULT NULL::uuid, p_offset integer DEFAULT 0, p_limit integer DEFAULT 1000)
 RETURNS TABLE(id uuid, name text, description text, cover_image_url text, is_private boolean, member_count integer, created_by uuid, created_at timestamp with time zone, is_member boolean, membership_status text, membership_role text, sport_id uuid, is_certified boolean, min_rating_score_id uuid, min_rating_value double precision, min_rating_label text, require_certified_rating boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_market UUID := (SELECT vp.market_id FROM public.player vp WHERE vp.id = COALESCE(auth.uid(), p_player_id));
BEGIN
  PERFORM private.assert_self(p_player_id);
  RETURN QUERY
  SELECT
    n.id,
    n.name,
    n.description,
    n.cover_image_url,
    n.is_private,
    n.member_count,
    n.created_by,
    n.created_at,
    CASE WHEN nm.id IS NOT NULL THEN TRUE ELSE FALSE END as is_member,
    nm.status::TEXT as membership_status,
    nm.role::TEXT as membership_role,
    n.sport_id,
    COALESCE(n.is_certified, FALSE) as is_certified,
    n.min_rating_score_id,
    rs.value as min_rating_value,
    rs.label::TEXT as min_rating_label,
    n.require_certified_rating
  FROM public.network n
  JOIN public.network_type nt ON n.network_type_id = nt.id
  LEFT JOIN public.network_member nm ON nm.network_id = n.id
    AND nm.player_id = p_player_id
  LEFT JOIN public.rating_score rs ON rs.id = n.min_rating_score_id
  WHERE nt.name = 'community'
    AND n.is_private = FALSE
    AND n.member_count > 0
    AND n.archived_at IS NULL
    AND (p_sport_id IS NULL OR n.sport_id = p_sport_id)
    AND (v_market IS NULL OR n.market_id = v_market OR nm.id IS NOT NULL)
  ORDER BY n.member_count DESC, n.created_at DESC
  LIMIT p_limit
  OFFSET p_offset;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_player_communities(p_player_id uuid, p_sport_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, name text, description text, cover_image_url text, is_private boolean, member_count integer, created_by uuid, created_at timestamp with time zone, membership_status text, membership_role text, sport_id uuid, is_certified boolean, min_rating_score_id uuid, min_rating_value double precision, min_rating_label text, require_certified_rating boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
  PERFORM private.assert_self(p_player_id);
  RETURN QUERY
  SELECT
    n.id,
    n.name,
    n.description,
    n.cover_image_url,
    n.is_private,
    n.member_count,
    n.created_by,
    n.created_at,
    nm.status::TEXT as membership_status,
    nm.role::TEXT as membership_role,
    n.sport_id,
    COALESCE(n.is_certified, FALSE) as is_certified,
    n.min_rating_score_id,
    rs.value as min_rating_value,
    rs.label::TEXT as min_rating_label,
    n.require_certified_rating
  FROM public.network n
  JOIN public.network_type nt ON n.network_type_id = nt.id
  JOIN public.network_member nm ON nm.network_id = n.id AND nm.player_id = p_player_id
  LEFT JOIN public.rating_score rs ON rs.id = n.min_rating_score_id
  WHERE nt.name = 'community'
    AND nm.status = 'active'
    AND (p_sport_id IS NULL OR n.sport_id = p_sport_id)
  ORDER BY n.name ASC;
END;
$function$;

CREATE OR REPLACE FUNCTION public.join_group_by_invite_code(p_invite_code character varying, p_player_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_network_id UUID;
  v_network_type_id UUID;
  v_player_group_type_id UUID;
  v_is_member BOOLEAN;
  v_group_name VARCHAR(255);
BEGIN
  IF auth.uid() IS NOT NULL AND p_player_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'p_player_id must be the calling user' USING ERRCODE = '42501';
  END IF;
  -- Get player_group network type id
  SELECT id INTO v_player_group_type_id 
  FROM public.network_type 
  WHERE name = 'player_group';
  
  -- Find the group by invite code
  SELECT id, network_type_id, name INTO v_network_id, v_network_type_id, v_group_name
  FROM public.network 
  WHERE invite_code = UPPER(p_invite_code);
  
  -- Check if group exists
  IF v_network_id IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'error', 'Invalid invite code'
    );
  END IF;
  
  -- Verify it's a player group (not a club)
  IF v_network_type_id != v_player_group_type_id THEN
    RETURN jsonb_build_object(
      'success', false,
      'error', 'Invalid invite code'
    );
  END IF;
  
  -- Check if already a member
  SELECT EXISTS(
    SELECT 1 FROM public.network_member 
    WHERE network_id = v_network_id 
    AND player_id = p_player_id 
    AND status = 'active'
  ) INTO v_is_member;
  
  IF v_is_member THEN
    RETURN jsonb_build_object(
      'success', false,
      'error', 'You are already a member of this group'
    );
  END IF;
  
  -- Add player to group
  INSERT INTO public.network_member (network_id, player_id, role, status, added_by, joined_at)
  VALUES (v_network_id, p_player_id, 'member', 'active', NULL, NOW())
  ON CONFLICT (network_id, player_id) 
  DO UPDATE SET status = 'active', role = 'member', joined_at = NOW();
  
  -- Update member count
  UPDATE public.network 
  SET member_count = (
    SELECT COUNT(*) FROM public.network_member 
    WHERE network_id = v_network_id AND status = 'active'
  )
  WHERE id = v_network_id;
  
  RETURN jsonb_build_object(
    'success', true,
    'group_id', v_network_id,
    'group_name', v_group_name
  );
END;
$function$;

