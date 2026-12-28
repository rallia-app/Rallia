-- A player removed from a season is told, with the refund they get. Body otherwise unchanged.
CREATE OR REPLACE FUNCTION public.season_remove_member(
    p_season_member_id uuid,
    p_version_was      integer
)
RETURNS season_members
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_id uuid := auth.uid();
    v_member    season_members;
    v_season    seasons;
    v_row       season_members;
    v_fr        boolean;
    v_name      text;
BEGIN
    IF v_caller_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_AUTHENTICATED';
    END IF;

    SELECT * INTO v_member FROM season_members WHERE id = p_season_member_id FOR UPDATE;
    IF v_member.id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'MEMBER_NOT_FOUND';
    END IF;

    SELECT * INTO v_season FROM seasons WHERE id = v_member.season_id;

    IF NOT (public.is_league_organizer(v_season.league_id) OR public.is_admin()) THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_ORGANIZER';
    END IF;

    IF v_member.status NOT IN ('enrolled', 'pending') THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'NOT_REMOVABLE';
    END IF;
    IF v_member.version <> p_version_was THEN
        RAISE EXCEPTION USING ERRCODE = 'P0001', MESSAGE = 'OPTIMISTIC_LOCK_CONFLICT';
    END IF;

    -- 'disqualified' is the involuntary-exit marker, distinct from the voluntary
    -- 'withdrawn'. A live paid entry (succeeded, not yet released) then matches
    -- the removed leg of lt_cancel_refund_candidates and the cron refunds it; a
    -- free entry just drops off the roster. No money guard is needed here: the
    -- release side excludes disqualified members, and the refund leg is gated on
    -- the payout not having gone out, so a removal can neither strand money nor
    -- claw back an entry already settled to the organizer.
    UPDATE season_members
       SET status       = 'disqualified',
           withdrawn_at  = now(),
           version       = version + 1,
           updated_at    = now()
     WHERE id = v_member.id
    RETURNING * INTO v_row;

    INSERT INTO leagues_tournaments_audit (scope, entity_id, action, actor_id, payload_after)
    VALUES ('membership', v_row.id, 'remove_member', v_caller_id,
            jsonb_build_object('season_id', v_row.season_id, 'league_id', v_season.league_id,
                               'user_id', v_row.user_id, 'prev_status', v_member.status));

    -- They are told, with what the refund job really gives back: nothing once the
    -- entry was paid out or already refunded in part.
    IF v_member.user_id <> v_caller_id THEN
        v_fr := public.lt_user_is_fr(v_member.user_id);
        SELECT v_season.name || ' (' || l.name || ')' INTO v_name FROM leagues l WHERE l.id = v_season.league_id;
        PERFORM insert_notification(
            v_member.user_id,
            'season_member_removed',
            v_season.league_id,
            CASE WHEN v_fr THEN 'Tu ne fais plus partie de la saison' ELSE 'You''re no longer in the season' END,
            CASE WHEN v_fr THEN 'Un organisateur t''a retiré de ' || v_name || '.'
                 ELSE 'An organizer removed you from ' || v_name || '.' END
            || CASE WHEN EXISTS (SELECT 1 FROM lt_registration_payment p
                                  WHERE p.season_user_id = v_member.id
                                    AND p.status = 'succeeded' AND p.stripe_payout_id IS NULL)
                    THEN private.lt_cancel_refund_text(v_member.user_id, NULL, v_season.id) ELSE '' END,
            jsonb_build_object('entityKind', 'league', 'leagueId', v_season.league_id, 'seasonId', v_season.id),
            'high');
    END IF;

    RETURN v_row;
END;
$$;

GRANT EXECUTE ON FUNCTION public.season_remove_member(uuid, integer) TO authenticated;
