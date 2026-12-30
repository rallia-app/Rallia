-- What a player may write about themselves: certifications, referrals, account
-- status, reputation, levels, proofs and references. Editing the rest still works.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY[
  'admin','player','friend','stranger','low','uncertified','ref1','ref2','ref3','ref4']) n;
INSERT INTO admin (id, role) VALUES (pg_temp.person('admin'), 'super_admin');
UPDATE profile SET referral_code = 'TESTREF1' WHERE id = pg_temp.person('friend');
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
SELECT rs.id AS lvl3 FROM rating_score rs JOIN rating_system s ON s.id = rs.rating_system_id WHERE s.code = 'ntrp' AND rs.value = 3 \gset
SELECT rs.id AS lvl4 FROM rating_score rs JOIN rating_system s ON s.id = rs.rating_system_id WHERE s.code = 'ntrp' AND rs.value = 4 \gset
SELECT rs.id AS lvl5 FROM rating_score rs JOIN rating_system s ON s.id = rs.rating_system_id WHERE s.code = 'ntrp' AND rs.value = 5 \gset
\set mine e1000000-0000-4000-8000-000000000001
\set proof e2000000-0000-4000-8000-000000000001
\set game e3000000-0000-4000-8000-000000000001

INSERT INTO player_rating_score (id, player_id, rating_score_id, source)
VALUES (:'mine', pg_temp.person('player'), :'lvl4', 'self_reported');
-- Certified referees at the same level, one below it, one not certified.
INSERT INTO player_rating_score (player_id, rating_score_id, source, is_certified, badge_status)
SELECT id, CASE WHEN name = 'low' THEN :'lvl3'::uuid ELSE :'lvl4'::uuid END, 'self_reported', name <> 'uncertified',
       (CASE WHEN name <> 'uncertified' THEN 'certified' ELSE 'self_declared' END)::badge_status_enum
  FROM person WHERE name IN ('low','uncertified','ref1','ref2','ref3','ref4');
INSERT INTO match (id, sport_id, match_date, start_time, end_time, created_by, visibility, join_mode, format, location_type)
VALUES (:'game', :'sport', current_date - 1, '10:00', '11:00', pg_temp.person('player'), 'public', 'direct', 'singles', 'tbd');
INSERT INTO match_participant (match_id, player_id, status) VALUES (:'game', pg_temp.person('friend'), 'joined');

-- Player row ------------------------------------------------------------------
SELECT pg_temp.refused('a player certifies themselves as an organizer', 'player',
  format('UPDATE player SET is_certified_organizer = true, certified_organizer_at = now(), certified_organizer_by = %L, certified_organizer_notes = ''ok'' WHERE id = %L', pg_temp.person('admin'), pg_temp.person('player')),
  format('(SELECT is_certified_organizer OR certified_organizer_by IS NOT NULL OR certified_organizer_at IS NOT NULL OR certified_organizer_notes IS NOT NULL FROM player WHERE id = %L)', pg_temp.person('player')));
SELECT pg_temp.refused('a new player row arrives already certified', 'player',
  format('INSERT INTO player (id, is_certified_organizer, reputation_score) VALUES (%L, true, 100)', pg_temp.person('player')),
  format('(SELECT is_certified_organizer FROM player WHERE id = %L)', pg_temp.person('player')),
  format('DELETE FROM match WHERE created_by = %1$L; DELETE FROM player WHERE id = %1$L', pg_temp.person('player')));
SELECT pg_temp.refused('a player sets the old reputation column', 'player',
  format('UPDATE player SET reputation_score = 99 WHERE id = %L', pg_temp.person('player')),
  format('(SELECT reputation_score = 99 FROM player WHERE id = %L)', pg_temp.person('player')));
SELECT pg_temp.works('a player edits their own details', 'player',
  format('UPDATE player SET gender = ''other'', playing_hand = ''left'', max_travel_distance = 12, city = ''Laval'', postal_code = ''H7N1A1'',
          push_notifications_enabled = true, expo_push_token = ''ExponentPushToken[test]'', chat_rules_agreed_at = now(), last_seen_at = now() WHERE id = %L', pg_temp.person('player')),
  format('(SELECT gender = ''other'' AND max_travel_distance = 12 AND city = ''Laval'' FROM player WHERE id = %L)', pg_temp.person('player')));
SELECT pg_temp.works('the server certifies an organizer', 'server',
  format('UPDATE player SET is_certified_organizer = true, certified_organizer_by = %L, certified_organizer_at = now() WHERE id = %L', pg_temp.person('admin'), pg_temp.person('player')),
  format('(SELECT is_certified_organizer FROM player WHERE id = %L)', pg_temp.person('player')));

-- Profile row -----------------------------------------------------------------
SELECT pg_temp.refused('a player ' || what, 'player',
  format('UPDATE profile SET %s WHERE id = %L', change, pg_temp.person('player')),
  format('EXISTS (SELECT 1 FROM profile WHERE id = %L AND %s)', pg_temp.person('player'), state))
FROM (VALUES
  ('names who referred them', format('referred_by = %L', pg_temp.person('friend')), 'referred_by IS NOT NULL'),
  ('becomes a house organizer', 'is_house_organizer = true', 'is_house_organizer'),
  ('marks their e-mail as verified', 'email_verified = NOT email_verified', format('email_verified <> %L::boolean', (SELECT email_verified FROM profile WHERE id = pg_temp.person('player'))))
) c(what, change, state);
SELECT pg_temp.refused('a suspended player reactivates themselves', 'player',
  format('UPDATE profile SET account_status = ''active'' WHERE id = %L', pg_temp.person('player')),
  format('(SELECT account_status = ''active'' FROM profile WHERE id = %L)', pg_temp.person('player')),
  format('UPDATE profile SET account_status = ''suspended'' WHERE id = %L', pg_temp.person('player')));
SELECT pg_temp.refused('five accounts name their referrer to earn a credit', 'friend',
  format('UPDATE profile SET referred_by = %L, onboarding_completed = true WHERE id = %L', pg_temp.person('player'), pg_temp.person('friend')),
  format('EXISTS (SELECT 1 FROM player_credit WHERE player_id = %L)', pg_temp.person('player')),
  format('UPDATE profile SET referred_by = %L, onboarding_completed = true WHERE id IN (SELECT id FROM person WHERE name LIKE ''ref_'')', pg_temp.person('player')));
SELECT pg_temp.works('a player edits their profile', 'player',
  format('UPDATE profile SET first_name = ''New'', bio = ''Hello'', preferred_locale = ''fr-CA'', acquisition_channel = ''friend'', referral_invitation_type = NULL, referral_target_id = NULL, onboarding_completed = true WHERE id = %L', pg_temp.person('player')),
  format('(SELECT first_name = ''New'' AND bio = ''Hello'' AND onboarding_completed FROM profile WHERE id = %L)', pg_temp.person('player')));
SELECT pg_temp.works('a referral code still counts', 'player',
  format('SELECT attribute_referral(%L, %L)', (SELECT referral_code FROM profile WHERE id = pg_temp.person('friend')), pg_temp.person('player')),
  format('(SELECT referred_by = %L FROM profile WHERE id = %L)', pg_temp.person('friend'), pg_temp.person('player')));
SELECT pg_temp.works('the server suspends a player', 'server',
  format('UPDATE profile SET account_status = ''suspended'' WHERE id = %L', pg_temp.person('player')),
  format('(SELECT account_status = ''suspended'' FROM profile WHERE id = %L)', pg_temp.person('player')));

-- Reputation ------------------------------------------------------------------
CREATE FUNCTION pg_temp.event(p_who text, p_type text, p_impact numeric, p_game text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO reputation_event (player_id, event_type, base_impact, match_id, event_occurred_at) VALUES (%L, %L, %s, %L, now())',
                pg_temp.person(p_who), p_type, p_impact, p_game) $$;
SELECT format('UPDATE match SET cancelled_at = now() WHERE id = %L', :'game') AS cancel_game,
       pg_temp.event('player', 'match_cancelled_early', 0, :'game') AS early \gset
SELECT pg_temp.refused('a player records a no-show for someone else', 'player', pg_temp.event('friend', 'match_no_show', -50, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('friend')));
SELECT pg_temp.refused('a player gives themselves a five star review', 'player', pg_temp.event('player', 'review_received_5star', 10, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')));
SELECT pg_temp.refused('a player gives themselves a completed game', 'player', pg_temp.event('player', 'match_completed', 99, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')));
SELECT pg_temp.refused('a player raises the value of an allowed event', 'player', pg_temp.event('player', 'feedback_submitted', 500, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L AND base_impact > 1)', pg_temp.person('player')),
  format('INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, star_rating) VALUES (%L, %L, %L, true, 5)', :'game', pg_temp.person('player'), pg_temp.person('friend')));
SELECT pg_temp.refused('a player is paid for feedback they did not give', 'player', pg_temp.event('player', 'feedback_submitted', 1, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')));
SELECT pg_temp.refused('a player is paid twice for the same feedback', 'player', pg_temp.event('player', 'feedback_submitted', 1, :'game'),
  format('(SELECT count(*) > 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')),
  format('INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, star_rating) VALUES (%L, %L, %L, true, 5); %s', :'game', pg_temp.person('player'), pg_temp.person('friend'), pg_temp.event('player', 'feedback_submitted', 1, :'game')));
SELECT pg_temp.refused('a late cancellation that adds points', 'player', pg_temp.event('player', 'match_cancelled_late', 80, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L AND base_impact > 0)', pg_temp.person('player')));
SELECT pg_temp.refused('an event about a game they were never in', 'stranger', pg_temp.event('stranger', 'match_cancelled_early', 0, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('stranger')));
SELECT pg_temp.refused('a guest records an event', 'guest', pg_temp.event('friend', 'match_no_show', -50, :'game'),
  format('EXISTS (SELECT 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('friend')));
SELECT pg_temp.works('feedback given earns its point', 'player', pg_temp.event('player', 'feedback_submitted', 1, :'game'),
  format('(SELECT base_impact = 1 FROM reputation_event WHERE player_id = %1$L) AND EXISTS (SELECT 1 FROM player_reputation WHERE player_id = %1$L AND total_events = 1)', pg_temp.person('player')),
  format('INSERT INTO match_feedback (match_id, reviewer_id, opponent_id, showed_up, star_rating) VALUES (%L, %L, %L, true, 5)', :'game', pg_temp.person('player'), pg_temp.person('friend')));
SELECT pg_temp.works('a late cancellation costs points', 'player', pg_temp.event('player', 'match_cancelled_late', -35, :'game'),
  format('(SELECT base_impact = -35 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')), :'cancel_game');
SELECT pg_temp.works('leaving late costs points', 'friend', pg_temp.event('friend', 'match_left_late', -22, :'game'),
  format('(SELECT base_impact = -22 FROM reputation_event WHERE player_id = %L)', pg_temp.person('friend')),
  format('UPDATE match_participant SET status = ''left'' WHERE player_id = %L', pg_temp.person('friend')));
SELECT pg_temp.works('an early cancellation is recorded', 'player', pg_temp.event('player', 'match_cancelled_early', 0, :'game'),
  format('(SELECT base_impact = 0 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')), :'cancel_game');
SELECT pg_temp.refused('an early cancellation is recorded over and over to look experienced', 'player', concat_ws(';', :'early', :'early', :'early'),
  format('(SELECT count(*) > 1 FROM reputation_event WHERE player_id = %L)', pg_temp.person('player')), :'cancel_game' || ';' || :'early');
SELECT pg_temp.works('the server records a completed game', 'server', pg_temp.event('friend', 'match_completed', 12, :'game'),
  format('(SELECT total_events = 1 FROM player_reputation WHERE player_id = %L)', pg_temp.person('friend')));

SELECT pg_temp.refused('a player overwrites their score', 'player',
  format('UPDATE player_reputation SET reputation_score = 100, reputation_tier = ''platinum'', is_public = true WHERE player_id = %L', pg_temp.person('player')),
  format('(SELECT reputation_tier = ''platinum'' FROM player_reputation WHERE player_id = %L)', pg_temp.person('player')),
  pg_temp.event('player', 'match_no_show', -50));
SELECT pg_temp.refused('a player creates their score', 'player',
  format('INSERT INTO player_reputation (player_id, reputation_score, reputation_tier, is_public, total_events) VALUES (%L, 100, ''platinum'', true, 50)', pg_temp.person('player')),
  format('(SELECT reputation_tier = ''platinum'' FROM player_reputation WHERE player_id = %L)', pg_temp.person('player')));
SELECT pg_temp.refused(who || ' recalculates someone else with other settings', who,
  format('SELECT recalculate_player_reputation(%L, false, 0)', pg_temp.person('friend')),
  format('EXISTS (SELECT 1 FROM player_reputation WHERE player_id = %L)', pg_temp.person('friend')))
FROM unnest(ARRAY['player','guest']) who;
SELECT pg_temp.works('the server recalculates a score', 'server',
  format('SELECT recalculate_player_reputation(%L, true, 5)', pg_temp.person('friend')),
  format('EXISTS (SELECT 1 FROM player_reputation WHERE player_id = %L)', pg_temp.person('friend')));

-- Levels ----------------------------------------------------------------------
SELECT pg_temp.refused('a player adds a level already certified', 'stranger',
  format('INSERT INTO player_rating_score (player_id, rating_score_id, source, is_certified, badge_status, certified_via, certified_at, referrals_count, approved_proofs_count)
          VALUES (%L, %L, ''self_reported'', true, ''certified'', ''proof'', now(), 9, 9)', pg_temp.person('stranger'), :'lvl5'),
  format('EXISTS (SELECT 1 FROM player_rating_score WHERE player_id = %L AND (is_certified OR badge_status = ''certified'' OR referrals_count > 0 OR approved_proofs_count > 0 OR certified_at IS NOT NULL))', pg_temp.person('stranger')));
SELECT pg_temp.refused('a player removes the disputed mark', 'player',
  format('UPDATE player_rating_score SET peer_evaluation_average = 9, peer_evaluation_count = 0, badge_status = ''certified'' WHERE id = %L', :'mine'),
  format('(SELECT peer_evaluation_average <> 3 OR badge_status <> ''disputed'' FROM player_rating_score WHERE id = %L)', :'mine'),
  format('INSERT INTO rating_proof (player_rating_score_id, proof_type, title, external_url) VALUES (%1$L, ''external_link'', ''x'', ''https://example.test'');
          UPDATE player_rating_score SET peer_evaluation_average = 3, peer_evaluation_count = 4 WHERE id = %1$L', :'mine'));
SELECT pg_temp.refused('a player certifies an existing level', 'player',
  format('UPDATE player_rating_score SET is_certified = true, badge_status = ''certified'' WHERE id = %L', :'mine'),
  format('(SELECT is_certified FROM player_rating_score WHERE id = %L)', :'mine'));
SELECT pg_temp.works('a player adds a level', 'stranger',
  format('INSERT INTO player_rating_score (player_id, rating_score_id, source, is_certified) VALUES (%L, %L, ''onboarding'', false)', pg_temp.person('stranger'), :'lvl3'),
  format('(SELECT count(*) = 1 FROM player_rating_score WHERE player_id = %L)', pg_temp.person('stranger')));
SELECT pg_temp.works('a player changes their level', 'player',
  format('UPDATE player_rating_score SET rating_score_id = %L, updated_at = now() WHERE id = %L', :'lvl5', :'mine'),
  format('(SELECT rating_score_id = %L FROM player_rating_score WHERE id = %L)', :'lvl5', :'mine'));

-- Proofs ----------------------------------------------------------------------
CREATE FUNCTION pg_temp.proof(p_id text, p_rating text, p_cols text DEFAULT '', p_vals text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO rating_proof (id, player_rating_score_id, proof_type, title, external_url%s) VALUES (%L, %L, ''external_link'', ''My proof'', ''https://example.test''%s)', p_cols, p_id, p_rating, p_vals) $$;
SELECT pg_temp.refused('a player adds a proof already approved', 'player',
  pg_temp.proof(:'proof', :'mine', ', status, reviewed_at, review_notes', ', ''approved'', now(), ''fine'''),
  format('EXISTS (SELECT 1 FROM rating_proof WHERE id = %L AND (status = ''approved'' OR reviewed_at IS NOT NULL))', :'proof'));
SELECT pg_temp.refused('a player approves their own proof', 'player',
  format('UPDATE rating_proof SET status = ''approved'', reviewed_at = now() WHERE id = %L', :'proof'),
  format('(SELECT status = ''approved'' FROM rating_proof WHERE id = %L)', :'proof'), pg_temp.proof(:'proof', :'mine'));
SELECT pg_temp.refused('a player undoes a refusal', 'player',
  format('UPDATE rating_proof SET status = ''pending'', review_notes = NULL WHERE id = %L', :'proof'),
  format('(SELECT p.status <> ''rejected'' OR r.review_notes IS NULL FROM rating_proof p LEFT JOIN rating_proof_review r ON r.proof_id = p.id WHERE p.id = %L)', :'proof'),
  pg_temp.proof(:'proof', :'mine', ', status, review_notes', ', ''rejected'', ''not you'''));
SELECT pg_temp.refused('a proof counts for a higher level than theirs', 'player',
  pg_temp.proof(:'proof', :'mine', ', rating_score_id', format(', %L', :'lvl5')),
  format('(SELECT rating_score_id = %L FROM rating_proof WHERE id = %L)', :'lvl5', :'proof'));
SELECT pg_temp.refused('a player moves a proof to someone else''s level', 'player',
  format('UPDATE rating_proof SET player_rating_score_id = (SELECT id FROM player_rating_score WHERE player_id = %L LIMIT 1) WHERE id = %L', pg_temp.person('low'), :'proof'),
  format('(SELECT player_rating_score_id <> %L FROM rating_proof WHERE id = %L)', :'mine', :'proof'), pg_temp.proof(:'proof', :'mine'));
SELECT pg_temp.works('a player adds a proof', 'player', pg_temp.proof(:'proof', :'mine', ', status', ', ''pending'''),
  format('(SELECT status = ''pending'' AND rating_score_id = %L FROM rating_proof WHERE id = %L)', :'lvl4', :'proof'));
SELECT pg_temp.works('a player edits and hides a proof', 'player',
  format('UPDATE rating_proof SET title = ''Better'', description = ''d'', is_active = false WHERE id = %L', :'proof'),
  format('(SELECT title = ''Better'' AND NOT is_active FROM rating_proof WHERE id = %L)', :'proof'), pg_temp.proof(:'proof', :'mine'));
SELECT pg_temp.works('a player replaces a refused link and is reviewed again', 'player',
  format('UPDATE rating_proof SET external_url = ''https://example.test/new'', status = ''pending'' WHERE id = %L', :'proof'),
  format('(SELECT status = ''pending'' AND external_url LIKE ''%%new'' FROM rating_proof WHERE id = %L)', :'proof'),
  pg_temp.proof(:'proof', :'mine', ', status', ', ''rejected'''));
SELECT pg_temp.works('an admin refuses a proof', 'admin',
  format('UPDATE rating_proof SET status = ''rejected'', reviewed_by = %L, reviewed_at = now(), review_notes = ''no'' WHERE id = %L', pg_temp.person('admin'), :'proof'),
  format('(SELECT p.status = ''rejected'' AND r.review_notes = ''no'' FROM rating_proof p JOIN rating_proof_review r ON r.proof_id = p.id WHERE p.id = %L)', :'proof'), pg_temp.proof(:'proof', :'mine'));

-- References ------------------------------------------------------------------
CREATE FUNCTION pg_temp.ask(p_referee text, p_rating text, p_cols text DEFAULT '', p_vals text DEFAULT '') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO rating_reference_request (player_rating_score_id, requester_id, referee_id, expires_at%s) VALUES (%L, %L, %L, now() + interval ''14 days''%s)',
                p_cols, p_rating, pg_temp.person('player'), pg_temp.person(p_referee), p_vals) $$;
SELECT pg_temp.refused('a request arrives already answered yes', 'player',
  pg_temp.ask('ref1', :'mine', ', status, rating_supported, responded_at', ', ''completed'', true, now()'),
  format('EXISTS (SELECT 1 FROM rating_reference_request WHERE requester_id = %L AND (status = ''completed'' OR rating_supported))', pg_temp.person('player')));
SELECT pg_temp.refused('a player vouches for themselves', 'player', pg_temp.ask('player', :'mine'), format('EXISTS (SELECT 1 FROM rating_reference_request WHERE requester_id = %L)', pg_temp.person('player')));
SELECT pg_temp.refused('a request goes to someone ' || why, 'player', pg_temp.ask(who, :'mine'),
  format('EXISTS (SELECT 1 FROM rating_reference_request WHERE referee_id = %L)', pg_temp.person(who)))
FROM (VALUES ('uncertified', 'without a certified level'), ('low', 'at a lower level'), ('friend', 'without any level')) c(who, why);
SELECT pg_temp.refused('the same person is asked twice', 'player', pg_temp.ask('ref1', :'mine'),
  format('(SELECT count(*) > 1 FROM rating_reference_request WHERE referee_id = %L)', pg_temp.person('ref1')), pg_temp.ask('ref1', :'mine'));
SELECT pg_temp.refused('a request about someone else''s level', 'player',
  pg_temp.ask('ref1', (SELECT id::text FROM player_rating_score WHERE player_id = pg_temp.person('ref2'))),
  format('EXISTS (SELECT 1 FROM rating_reference_request WHERE referee_id = %L)', pg_temp.person('ref1')));
SELECT pg_temp.refused('a request counts for a higher level than theirs', 'player',
  pg_temp.ask('ref1', :'mine', ', rating_score_id', format(', %L', :'lvl5')),
  format('EXISTS (SELECT 1 FROM rating_reference_request WHERE requester_id = %L AND rating_score_id = %L)', pg_temp.person('player'), :'lvl5'));
SELECT pg_temp.refused('three yes answers from one person certify a level', 'server',
  format('UPDATE rating_reference_request SET status = ''completed'', rating_supported = true WHERE referee_id = %L', pg_temp.person('ref1')),
  format('(SELECT is_certified FROM player_rating_score WHERE id = %L)', :'mine'),
  pg_temp.ask('ref1', :'mine') || ';' || pg_temp.ask('ref1', :'mine') || ';' || pg_temp.ask('ref1', :'mine'));
SELECT pg_temp.refused('a referee points the request at another level', 'ref1',
  format('UPDATE rating_reference_request SET status = ''completed'', rating_supported = true, player_rating_score_id = (SELECT id FROM player_rating_score WHERE player_id = %L) WHERE referee_id = %L', pg_temp.person('uncertified'), pg_temp.person('ref1')),
  format('(SELECT player_rating_score_id <> %L FROM rating_reference_request WHERE referee_id = %L)', :'mine', pg_temp.person('ref1')), pg_temp.ask('ref1', :'mine'));
SELECT pg_temp.works('a player asks a certified player', 'player', pg_temp.ask('ref1', :'mine', ', status', ', ''pending'''),
  format('(SELECT status = ''pending'' AND rating_score_id = %L FROM rating_reference_request WHERE referee_id = %L)', :'lvl4', pg_temp.person('ref1')));
SELECT pg_temp.works('a player asks again after a no', 'player', pg_temp.ask('ref1', :'mine'),
  format('(SELECT count(*) = 2 FROM rating_reference_request WHERE referee_id = %L)', pg_temp.person('ref1')), pg_temp.ask('ref1', :'mine', ', status', ', ''declined'''));
SELECT pg_temp.works('the third yes certifies the level', 'ref3',
  format('UPDATE rating_reference_request SET status = ''completed'', rating_supported = true, response_message = ''yes'', responded_at = now() WHERE referee_id = %L', pg_temp.person('ref3')),
  format('(SELECT is_certified AND referrals_count = 3 AND certified_via = ''referrals'' FROM player_rating_score WHERE id = %L)', :'mine'),
  concat_ws(';', pg_temp.ask('ref1', :'mine'), pg_temp.ask('ref2', :'mine'), pg_temp.ask('ref3', :'mine'),
    format('UPDATE rating_reference_request SET status = ''completed'', rating_supported = true WHERE referee_id IN (%L, %L)', pg_temp.person('ref1'), pg_temp.person('ref2'))));

SELECT pg_temp.finish();
ROLLBACK;
