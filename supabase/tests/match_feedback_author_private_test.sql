-- ============================================
-- Game feedback: only the author can link an answer to its author
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/match_feedback_author_private_test.sql
--
-- Runs in one transaction and ROLLBACKs.
-- ============================================

BEGIN;

CREATE TEMP TABLE t_ids (k text PRIMARY KEY, v uuid);
GRANT ALL ON t_ids TO authenticated, anon;

DO $$
DECLARE
    v_p     uuid[];
    v_sport uuid;
    v_match uuid;
    i       int;
BEGIN
    SELECT array_agg(id) INTO v_p FROM (
        SELECT p.id FROM player p
         WHERE NOT public.is_admin(p.id)
           AND NOT EXISTS (SELECT 1 FROM player_block b WHERE p.id IN (b.player_id, b.blocked_player_id))
         ORDER BY p.id LIMIT 5) s;
    SELECT id INTO v_sport FROM sport ORDER BY id LIMIT 1;
    ASSERT array_length(v_p, 1) = 5 AND v_sport IS NOT NULL, 'need five non-admin players and a sport';

    INSERT INTO public.match (created_by, sport_id, location_type, location_name, match_date, start_time,
                              end_time, visibility, format, timezone)
    VALUES (v_p[1], v_sport, 'custom', 'Test court', current_date - 1, '10:00', '11:30', 'public',
            'doubles', 'America/Toronto')
    RETURNING id INTO v_match;

    FOR i IN 1..4 LOOP
        INSERT INTO public.match_participant (match_id, player_id, status, is_host)
        VALUES (v_match, v_p[i], 'joined', i = 1)
        ON CONFLICT (match_id, player_id) DO UPDATE SET status = 'joined';
    END LOOP;

    INSERT INTO t_ids VALUES ('match', v_match), ('rated', v_p[1]), ('author', v_p[2]),
                             ('coplayer', v_p[3]), ('resumer', v_p[4]), ('stranger', v_p[5]);
END $$;

-- The author answers the way the installed app does.
SELECT set_config('request.jwt.claims',
  json_build_object('sub', (SELECT v FROM t_ids WHERE k = 'author'), 'role', 'authenticated')::text, true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_match  uuid := (SELECT v FROM t_ids WHERE k = 'match');
    v_author uuid := (SELECT v FROM t_ids WHERE k = 'author');
    v_id     uuid;
BEGIN
    UPDATE match_participant
       SET match_outcome = 'opponent_no_show', feedback_completed = true, cancellation_notes = 'note'
     WHERE match_id = v_match AND player_id = v_author;
    INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, comments)
    VALUES (v_match, v_author, (SELECT v FROM t_ids WHERE k = 'rated'), false, 'comment')
    RETURNING id INTO v_id;
    ASSERT v_id IS NOT NULL, 'the app needs the new row id back';
    ASSERT (SELECT count(*) FROM match_feedback WHERE match_id = v_match) = 1, 'author reads own feedback';
    ASSERT (SELECT outcome = 'opponent_no_show' AND cancellation_notes = 'note' FROM match_outcome_answer),
        'author reads own outcome';
END $$;
RESET ROLE;

-- A player part-way through the form can still resume it.
SELECT set_config('request.jwt.claims',
  json_build_object('sub', (SELECT v FROM t_ids WHERE k = 'resumer'), 'role', 'authenticated')::text, true);
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_match uuid := (SELECT v FROM t_ids WHERE k = 'match');
    v_me    uuid := (SELECT v FROM t_ids WHERE k = 'resumer');
BEGIN
    UPDATE match_participant SET match_outcome = 'played' WHERE match_id = v_match AND player_id = v_me;
    ASSERT (SELECT match_outcome = 'played' FROM match_participant
             WHERE match_id = v_match AND player_id = v_me), 'an unfinished form keeps its outcome';
    UPDATE match_participant SET feedback_completed = true WHERE match_id = v_match AND player_id = v_me;
    ASSERT (SELECT match_outcome IS NULL FROM match_participant
             WHERE match_id = v_match AND player_id = v_me), 'a finished form hides its outcome';
    ASSERT (SELECT outcome = 'played' FROM match_outcome_answer), 'the finished outcome is kept privately';
END $$;
RESET ROLE;

-- Nobody else can link the answer to the author.
DO $$
DECLARE
    v_who text;
BEGIN
    FOREACH v_who IN ARRAY ARRAY['rated', 'coplayer', 'stranger', 'guest'] LOOP
        PERFORM set_config('request.jwt.claims', CASE WHEN v_who = 'guest'
            THEN '{"role":"anon"}'
            ELSE json_build_object('sub', (SELECT v FROM t_ids WHERE k = v_who), 'role', 'authenticated')::text
        END, true);
        PERFORM set_config('role', CASE WHEN v_who = 'guest' THEN 'anon' ELSE 'authenticated' END, true);

        ASSERT NOT EXISTS (SELECT 1 FROM match_feedback WHERE match_id = (SELECT v FROM t_ids WHERE k = 'match')),
            format('%s reads the feedback row', v_who);
        ASSERT NOT EXISTS (SELECT 1 FROM match_participant
                            WHERE match_id = (SELECT v FROM t_ids WHERE k = 'match')
                              AND (match_outcome IS NOT NULL OR cancellation_notes IS NOT NULL)),
            format('%s sees who answered what', v_who);
        IF v_who <> 'guest' THEN
            ASSERT NOT EXISTS (SELECT 1 FROM match_outcome_answer), format('%s reads the private answers', v_who);
        END IF;

        PERFORM set_config('role', 'postgres', true);
    END LOOP;
END $$;

-- An invitee's decline reason is not a feedback answer and stays where the host reads it.
DO $$
DECLARE
    v_match uuid := (SELECT v FROM t_ids WHERE k = 'match');
    v_who   uuid := (SELECT v FROM t_ids WHERE k = 'coplayer');
BEGIN
    UPDATE match_participant SET status = 'declined', cancellation_reason = 'other'
     WHERE match_id = v_match AND player_id = v_who;
    ASSERT (SELECT cancellation_reason = 'other' FROM match_participant
             WHERE match_id = v_match AND player_id = v_who), 'decline reason must stay';
END $$;

ROLLBACK;
