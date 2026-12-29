-- Both changes together: only the person can ask for themselves, and moderators get the request at high priority.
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
      'high'::notification_priority_enum
    );
  END LOOP;

  RETURN v_member_id;
END;
$function$;
