-- A notice from one person to another carries the words of the server, about
-- something that really happened. Same words as notifications.messages in the app.
\set QUIET on
BEGIN;
UPDATE feature_switch SET enabled = true WHERE key = 'club_booking';
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['host','player','guestp','clubowner','stranger']) n;
UPDATE profile p SET first_name = v.f, last_name = v.l, display_name = NULL, profile_picture_url = v.pic
  FROM (VALUES ('host','Ana','Roy',NULL), ('player','Bob','Cote','https://pictures.test/bob.jpg'), ('guestp','Cleo','Poe',NULL), ('clubowner','Dan','Lee','https://x.test/"><b>.jpg'), ('stranger','Eve','Fox',NULL)) v(who, f, l, pic)
 WHERE p.id = pg_temp.person(v.who);
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
\set game f7000000-0000-4000-8000-000000000001
\set request f7000000-0000-4000-8000-000000000002
\set booking f7000000-0000-4000-8000-000000000003
\set club f7000000-0000-4000-8000-000000000004
INSERT INTO match (id, sport_id, match_date, start_time, end_time, timezone, created_by, visibility, join_mode, format, location_type, location_name)
VALUES (:'game', :'sport', '2031-03-05', '18:30', '19:30', 'America/Toronto', pg_temp.person('host'), 'private', 'request', 'singles', 'custom', 'Quiet court');
INSERT INTO organization (id, owner_id, name, nature, slug, email) VALUES (:'club', pg_temp.person('clubowner'), 'Club N', 'private', 'club-n-notices', 'n@example.test');
INSERT INTO organization_member (organization_id, user_id, role) VALUES (:'club', pg_temp.person('clubowner'), 'owner') ON CONFLICT DO NOTHING;
INSERT INTO facility (id, organization_id, name, slug, address, city) VALUES (:'club', :'club', 'Place N', 'place-n-notices', '1 rue Test', 'Montreal');
INSERT INTO court (id, facility_id, name, court_number) VALUES (:'club', :'club', 'Court 9', 9);
INSERT INTO player_rating_score (id, player_id, rating_score_id)
SELECT :'request', pg_temp.person('player'), rs.id FROM rating_score rs JOIN rating_system sy ON sy.id = rs.rating_system_id WHERE rs.label = 'NTRP 4.0' AND sy.sport_id = :'sport' LIMIT 1;

-- What has to be true first ----------------------------------------------------------------------
CREATE FUNCTION pg_temp.seat(p_who text, p_status text, p_format text DEFAULT 'singles') RETURNS text LANGUAGE sql AS $$ SELECT format(
  'UPDATE match SET format = %L WHERE id = ''f7000000-0000-4000-8000-000000000001'';
   INSERT INTO match_participant (match_id, player_id, status) VALUES (''f7000000-0000-4000-8000-000000000001'', %L, %L) ON CONFLICT (match_id, player_id) DO UPDATE SET status = EXCLUDED.status;', p_format, pg_temp.person(p_who), p_status) $$;
CREATE FUNCTION pg_temp.suggestion(p_who text, p_status text) RETURNS text LANGUAGE sql AS $$ SELECT format(
  'INSERT INTO match_time_suggestion (match_id, suggester_id, suggested_start_time, note, status) VALUES (''f7000000-0000-4000-8000-000000000001'', %L, ''19:15'', ''late bus'', %L);', pg_temp.person(p_who), p_status) $$;
CREATE FUNCTION pg_temp.ref(p_from text, p_to text, p_status text) RETURNS text LANGUAGE sql AS $$ SELECT format(
  'INSERT INTO rating_reference_request (id, requester_id, referee_id, player_rating_score_id, status, rating_supported, response_message, expires_at)
   VALUES (''f7000000-0000-4000-8000-000000000002'', %L, %L, ''f7000000-0000-4000-8000-000000000002'', %L, false, ''well played'', now() + interval ''5 days'');', pg_temp.person(p_from), pg_temp.person(p_to), p_status) $$;
CREATE FUNCTION pg_temp.book(p_status text) RETURNS text LANGUAGE sql AS $$ SELECT format(
  'INSERT INTO booking (id, organization_id, court_id, player_id, booking_date, start_time, end_time, status)
   VALUES (''f7000000-0000-4000-8000-000000000003'', ''f7000000-0000-4000-8000-000000000004'', ''f7000000-0000-4000-8000-000000000004'', %L, ''2031-03-05'', ''18:30'', ''19:30'', %L);', pg_temp.person('player'), p_status) $$;

-- Every notice the app sends, with the words it would like to use ------------------------------------
CREATE TEMP TABLE notice (type text, lang text, sender text, recipient text, setup text, title text, body text);
INSERT INTO notice VALUES
  ('match_invitation', 'en', 'host', 'guestp', pg_temp.seat('guestp','pending'),
   'Ana Roy invited you to a tennis game', 'Ana Roy wants to play on March 5th at 18:30 at Quiet court. Tap to accept.'),
  ('match_invitation', 'fr', 'host', 'guestp', pg_temp.seat('guestp','pending'),
   'Ana Roy t''invite à une partie de tennis', 'Ana Roy veut jouer le 5 mars à 18:30 à Quiet court. Ça te dit?'),
  ('match_join_request', 'en', 'player', 'host', pg_temp.seat('player','requested'),
   'Bob Cote wants to join your tennis game', 'Bob Cote asked to join your game on March 5th. Review and approve.'),
  ('match_join_request', 'fr', 'player', 'host', pg_temp.seat('player','requested'),
   'Bob Cote veut rejoindre ta partie de tennis', 'Bob Cote a demandé à rejoindre ta partie le 5 mars. Examine et approuve.'),
  ('match_join_accepted', 'en', 'host', 'guestp', pg_temp.seat('guestp','joined'),
   'You''re in! Your tennis game is confirmed', 'Your game on March 5th at Quiet court is confirmed. Add it to your calendar so you don''t forget.'),
  ('match_join_accepted', 'fr', 'host', 'guestp', pg_temp.seat('guestp','joined'),
   'C''est confirmé, ta partie de tennis arrive', 'Ta partie le 5 mars à Quiet court est confirmée. Ajoute-la à ton agenda pour ne pas l''oublier.'),
  ('match_join_rejected', 'en', 'host', 'guestp', pg_temp.seat('guestp','refused'),
   'Request not approved this time', 'Your request for the tennis game on March 5th wasn''t approved. Plenty of other games are open near you. Tap to browse.'),
  ('match_join_rejected', 'fr', 'host', 'guestp', pg_temp.seat('guestp','refused'),
   'Ta demande n''a pas été approuvée', 'Ta demande pour la partie de tennis le 5 mars n''a pas été retenue cette fois. D''autres parties sont ouvertes près de chez toi.'),
  ('match_player_joined', 'en', 'player', 'host', pg_temp.seat('player','joined'),
   'Bob Cote joined your game', 'Bob Cote took the last spot. Your tennis game on March 5th is full.'),
  ('match_player_joined', 'fr', 'player', 'host', pg_temp.seat('player','joined'),
   'Bob Cote a rejoint ta partie', 'Bob Cote a pris la dernière place. Ta partie de tennis le 5 mars est complète.'),
  ('match_player_joined', 'en', 'player', 'host', pg_temp.seat('player','joined','doubles'),
   'Bob Cote joined your game', 'Bob Cote is in for tennis on March 5th. 2 to go.'),
  ('match_player_joined', 'fr', 'player', 'host', pg_temp.seat('player','joined','doubles'),
   'Bob Cote a rejoint ta partie', 'Bob Cote embarque pour ta partie de tennis le 5 mars. Encore 2 à combler.'),
  ('player_left', 'en', 'player', 'host', pg_temp.seat('player','left'),
   'Bob Cote left your game', 'Bob Cote dropped out of your tennis game, so 1 now open. Invite a friend?'),
  ('player_left', 'fr', 'player', 'host', pg_temp.seat('player','left'),
   'Bob Cote a quitté ta partie', 'Bob Cote s''est désisté de ta partie de tennis. Encore 1 à combler. Invite un ami?'),
  ('player_kicked', 'en', 'host', 'guestp', pg_temp.seat('guestp','kicked'),
   'Removed from a game', 'You were removed from the tennis game on March 5th. Tap to find another game near you.'),
  ('player_kicked', 'fr', 'host', 'guestp', pg_temp.seat('guestp','kicked'),
   'Retiré d''une partie', 'Tu as été retiré de la partie de tennis le 5 mars. Trouve-toi une autre partie près de chez toi.'),
  ('match_spot_opened', 'en', 'host', 'guestp', pg_temp.seat('guestp','waitlisted'),
   'A spot opened in a tennis game', 'A spot just opened on March 5th at 18:30 at Quiet court. Tap to claim it before it''s gone.'),
  ('match_spot_opened', 'fr', 'host', 'guestp', pg_temp.seat('guestp','waitlisted'),
   'Une place s''est libérée en tennis', 'Une place vient de se libérer le 5 mars à 18:30 à Quiet court. Prends-la vite!'),
  ('match_updated', 'en', 'host', 'guestp', pg_temp.seat('guestp','joined'),
   'Heads up: your game changed', 'Your tennis game on March 5th was updated. Tap to see the new details.'),
  ('match_updated', 'fr', 'host', 'guestp', pg_temp.seat('guestp','joined'),
   'Attention, ta partie a changé', 'Ta partie de tennis le 5 mars a été mise à jour. Va voir les nouveaux détails.'),
  ('match_cancelled', 'en', 'host', 'guestp', pg_temp.seat('guestp','joined') || 'UPDATE match SET cancelled_at = now() WHERE id = ''f7000000-0000-4000-8000-000000000001'';',
   'Your tennis game was cancelled', 'The tennis game on March 5th at Quiet court was cancelled. Tap to find another game near you.'),
  ('match_cancelled', 'fr', 'host', 'guestp', pg_temp.seat('guestp','joined') || 'UPDATE match SET cancelled_at = now() WHERE id = ''f7000000-0000-4000-8000-000000000001'';',
   'Ta partie de tennis a été annulée', 'La partie de tennis le 5 mars à Quiet court a été annulée. Trouve-toi une autre partie près de chez toi.'),
  ('score_confirmation', 'en', 'player', 'host', pg_temp.seat('player','joined') || 'INSERT INTO match_result (match_id, submitted_by) SELECT ''f7000000-0000-4000-8000-000000000001'', id FROM person WHERE name = ''player'';',
   'Confirm the score from your game', 'Bob submitted a score for your tennis game. Tap to confirm or dispute it.'),
  ('score_confirmation', 'fr', 'player', 'host', pg_temp.seat('player','joined') || 'INSERT INTO match_result (match_id, submitted_by) SELECT ''f7000000-0000-4000-8000-000000000001'', id FROM person WHERE name = ''player'';',
   'Confirme le score de ta partie', 'Bob a soumis un score pour ta partie de tennis. Confirme-le ou conteste-le.'),
  ('match_time_suggested', 'en', 'player', 'host', pg_temp.seat('player','pending') || pg_temp.suggestion('player','pending'),
   'Bob C suggested 19:15', 'Bob C can''t make tennis on March 5th at the current time and suggested 19:15 instead. Tap to accept or decline.'),
  ('match_time_suggested', 'fr', 'player', 'host', pg_temp.seat('player','pending') || pg_temp.suggestion('player','pending'),
   'Bob C propose 19:15', 'Bob C ne peut pas jouer au tennis le 5 mars à l''heure prévue et propose plutôt 19:15. Accepte ou refuse sa proposition.'),
  ('match_time_suggestion_accepted', 'en', 'host', 'guestp', pg_temp.seat('guestp','joined') || pg_temp.suggestion('guestp','accepted'),
   'Your time change was accepted', 'Your tennis game on March 5th now starts at 19:15.'),
  ('match_time_suggestion_accepted', 'fr', 'host', 'guestp', pg_temp.seat('guestp','joined') || pg_temp.suggestion('guestp','accepted'),
   'Ta proposition a été acceptée', 'Ta partie de tennis le 5 mars commence désormais à 19:15.'),
  ('match_time_suggestion_declined', 'en', 'host', 'guestp', pg_temp.seat('guestp','joined') || pg_temp.suggestion('guestp','declined'),
   'Time change declined', 'Your suggestion for the tennis game on March 5th wasn''t accepted. You can still join at the original time.'),
  ('match_time_suggestion_declined', 'fr', 'host', 'guestp', pg_temp.seat('guestp','joined') || pg_temp.suggestion('guestp','declined'),
   'Proposition refusée', 'Ta proposition pour la partie de tennis le 5 mars n''a pas été retenue. Tu peux quand même te joindre à l''heure originale.'),
  ('reference_request_received', 'en', 'player', 'host', pg_temp.ref('player','host','pending'),
   'Bob Cote asked you to verify their rating', 'Bob Cote listed you as a reference for their tennis level. Tap to confirm or decline.'),
  ('reference_request_received', 'fr', 'player', 'host', pg_temp.ref('player','host','pending'),
   'Bob Cote te demande de vérifier son niveau', 'Bob Cote t''a indiqué comme référence pour son niveau en tennis. Confirme ou refuse sa demande.'),
  ('reference_request_accepted', 'en', 'host', 'player', pg_temp.ref('player','host','completed'),
   'Ana Roy verified your rating', 'Ana Roy confirmed your tennis rating (NTRP 4.0). Keep collecting references to certify your level.'),
  ('reference_request_accepted', 'fr', 'host', 'player', pg_temp.ref('player','host','completed'),
   'Ana Roy a vérifié ton niveau', 'Ana Roy a confirmé ton niveau en tennis (NTRP 4.0). Continue à recueillir des références pour certifier ton niveau.'),
  ('reference_request_declined', 'en', 'host', 'player', pg_temp.ref('player','host','declined'),
   'Ana Roy declined your reference', 'Ana Roy couldn''t confirm your tennis rating. Tap to ask another player.'),
  ('reference_request_declined', 'fr', 'host', 'player', pg_temp.ref('player','host','declined'),
   'Ana Roy a refusé ta référence', 'Ana Roy n''a pas pu confirmer ton niveau en tennis. Demande à un autre joueur.'),
  ('reference_request_dismissed', 'en', 'host', 'player', pg_temp.ref('player','host','dismissed'),
   'Ana Roy passed on your request', 'Ana Roy didn''t weigh in on your tennis level. Ask a player you''ve already played with.'),
  ('reference_request_dismissed', 'fr', 'host', 'player', pg_temp.ref('player','host','dismissed'),
   'Ana Roy a passé son tour', 'Ana Roy ne s''est pas prononcé sur ton niveau en tennis. Demande à un joueur avec qui tu as déjà joué.'),
  ('booking_cancelled_by_player', 'en', 'player', 'clubowner', pg_temp.book('cancelled'),
   'Booking cancelled by Bob Cote', 'Bob Cote cancelled their booking for Court 9 on March 5th.'),
  ('booking_cancelled_by_player', 'fr', 'player', 'clubowner', pg_temp.book('cancelled'),
   'Réservation annulée par Bob Cote', 'Bob Cote a annulé sa réservation de Court 9 le 5 mars.'),
  ('booking_cancelled_by_org', 'en', 'clubowner', 'player', pg_temp.book('cancelled'),
   'Your booking was cancelled', 'Club N cancelled your booking for Court 9 on March 5th. Tap to rebook.'),
  ('booking_cancelled_by_org', 'fr', 'clubowner', 'player', pg_temp.book('cancelled'),
   'Ta réservation a été annulée', 'Club N a annulé ta réservation de Court 9 le 5 mars. Réserve un autre créneau.');
CREATE FUNCTION pg_temp.target(p_type text) RETURNS text LANGUAGE sql AS $$ SELECT 'f7000000-0000-4000-8000-00000000000' || CASE WHEN p_type LIKE 'reference%' THEN 2 WHEN p_type LIKE 'booking%' THEN 3 ELSE 1 END $$;
\set fake '{"matchId":"f7000000-0000-4000-8000-000000000009","playerName":"SPOOF","sportName":"SPOOF","locationName":"SPOOF","playerAvatarUrl":"https://SPOOF.test/a.png","suggestionNote":"SPOOF","responseMessage":"SPOOF","updatedFields":["SPOOF"],"url":"https://SPOOF.test","matchDate":"SPOOF","startTime":"SPOOF"}'
CREATE FUNCTION pg_temp.send(p_way text, p_type text, p_to text, p_payload text, p_target text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT CASE p_way
    WHEN 'list' THEN format('SELECT * FROM insert_notifications(%L)', jsonb_build_array(jsonb_build_object('user_id', pg_temp.person(p_to), 'type', p_type, 'target_id', coalesce(p_target, pg_temp.target(p_type)),
      'title', 'SPOOF', 'body', 'SPOOF', 'payload', p_payload::jsonb, 'priority', 'low', 'scheduled_at', '2040-01-01', 'expires_at', '2020-01-01')))
    ELSE format('SELECT insert_notification(p_user_id => %L, p_type => %L::%s, p_target_id => %L, p_title => ''SPOOF'', p_body => ''SPOOF'', p_payload => %L, p_priority => ''low''::%s, p_scheduled_at => ''2040-01-01'')',
      pg_temp.person(p_to), p_type, CASE p_way WHEN 'one' THEN 'notification_type_enum' ELSE 'text' END, coalesce(p_target, pg_temp.target(p_type)), p_payload, CASE p_way WHEN 'one' THEN 'notification_priority_enum' ELSE 'text' END) END $$;
CREATE FUNCTION pg_temp.got(p_to text, p_type text, p_more text) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM notification n WHERE user_id = %L AND type::text = %L AND %s)', pg_temp.person(p_to), p_type, p_more) $$;
CREATE FUNCTION pg_temp.speaks(p_to text, p_lang text) RETURNS text LANGUAGE sql AS $$ SELECT format('UPDATE profile SET preferred_locale = %L WHERE id = %L;', CASE p_lang WHEN 'fr' THEN 'fr-CA' ELSE 'en-US' END, pg_temp.person(p_to)) $$;

SELECT pg_temp.refused(format('%s writes their own words in a "%s" notice, sent %s', sender, type, way), sender, pg_temp.send(way, type, recipient, :'fake'),
    pg_temp.got(recipient, type, 'to_jsonb(n)::text LIKE ''%SPOOF%'''), pg_temp.speaks(recipient, lang) || setup)
  FROM notice, unnest(ARRAY['one','text','list']) way WHERE lang = 'en';
SELECT pg_temp.works(format('the "%s" notice arrives in %s, sent %s', type, lang, way), sender, pg_temp.send(way, type, recipient, '{}'),
    pg_temp.got(recipient, type, format('title = %L AND body = %L AND scheduled_at IS NULL AND expires_at IS NULL', title, body)), pg_temp.speaks(recipient, lang) || setup)
  FROM notice, unnest(ARRAY['one','text','list']) way WHERE way = 'list' OR lang = 'en';

-- What travels with the notice ------------------------------------------------------------------------
SELECT pg_temp.works('the invitation carries the facts of the game', 'host', pg_temp.send('one', 'match_invitation', 'guestp', :'fake'),
  pg_temp.got('guestp', 'match_invitation', format('priority = ''high'' AND payload = %L::jsonb', jsonb_build_object('matchId', :'game', 'sportName', 'tennis', 'matchDate', '2031-03-05', 'startTime', '18:30', 'locationName', 'Quiet court', 'playerName', 'Ana Roy'))), pg_temp.seat('guestp', 'pending'));
SELECT pg_temp.works('a join request carries the picture of the player', 'player', pg_temp.send('one', 'match_join_request', 'host', '{}'), pg_temp.got('host', 'match_join_request', 'payload ->> ''playerAvatarUrl'' = ''https://pictures.test/bob.jpg'''), pg_temp.seat('player', 'requested'));
SELECT pg_temp.refused('a picture link that is not a link travels with a notice', 'clubowner', pg_temp.send('one', 'match_join_request', 'host', '{}'), pg_temp.got('host', 'match_join_request', 'payload ? ''playerAvatarUrl'''), pg_temp.seat('clubowner', 'requested'));
SELECT pg_temp.works('a suggested time carries the note of the player', 'player', pg_temp.send('one', 'match_time_suggested', 'host', :'fake'), pg_temp.got('host', 'match_time_suggested', 'payload ->> ''suggestionNote'' = ''late bus'''), pg_temp.seat('player', 'pending') || pg_temp.suggestion('player', 'pending'));
SELECT pg_temp.works('a changed game is named by the day people knew', 'host', pg_temp.send('one', 'match_updated', 'guestp', '{"matchDate":"2031-03-01"}'), pg_temp.got('guestp', 'match_updated', 'body LIKE ''%March 1st%'''), pg_temp.seat('guestp', 'joined'));
SELECT pg_temp.works('a game without a place yet', 'host', pg_temp.send('one', 'match_invitation', 'guestp', '{}'), pg_temp.got('guestp', 'match_invitation', 'body = ''Ana Roy wants to play on March 5th at 18:30. Tap to accept.'''),
  pg_temp.seat('guestp', 'pending') || format('UPDATE match SET location_type = ''tbd'', location_name = NULL WHERE id = %L', :'game'));

-- Things that did not happen ----------------------------------------------------------------------------
SELECT pg_temp.refused(format('%s says "%s" when it is not so', v.who, v.type), v.who, pg_temp.send(way, v.type, v.recipient, '{}'), pg_temp.got(v.recipient, v.type, 'true'), v.setup)
  FROM unnest(ARRAY['one','list']) way, (VALUES
  ('player','match_cancelled','host', pg_temp.seat('player','joined')), ('host','match_cancelled','guestp', pg_temp.seat('guestp','joined')),
  ('player','match_updated','host', pg_temp.seat('player','joined')), ('player','player_kicked','host', pg_temp.seat('player','joined')),
  ('host','player_kicked','guestp', pg_temp.seat('guestp','joined')), ('host','match_join_accepted','guestp', pg_temp.seat('guestp','refused')),
  ('host','match_invitation','guestp', pg_temp.seat('guestp','declined')), ('player','match_invitation','host', pg_temp.seat('player','joined')),
  ('player','player_left','host', pg_temp.seat('player','joined')), ('player','score_confirmation','host', pg_temp.seat('player','joined')),
  ('player','match_time_suggested','host', pg_temp.seat('player','joined')), ('host','match_time_suggestion_accepted','guestp', pg_temp.seat('guestp','joined')),
  ('host','reference_request_accepted','player', pg_temp.ref('player','host','pending')), ('player','reference_request_accepted','host', pg_temp.ref('player','host','completed')),
  ('clubowner','booking_cancelled_by_org','player', pg_temp.book('confirmed')), ('clubowner','booking_confirmed','player', pg_temp.book('confirmed')),
  ('host','reminder','guestp', pg_temp.seat('guestp','joined')), ('host','feedback_request','guestp', pg_temp.seat('guestp','joined')), ('host','match_starting_soon','guestp', pg_temp.seat('guestp','joined'))) v(who, type, recipient, setup);
SELECT pg_temp.refused(who || ' writes to someone they share nothing with', who, pg_temp.send('one', 'match_invitation', 'guestp', '{}'), pg_temp.got('guestp', 'match_invitation', 'true')) FROM unnest(ARRAY['host','stranger','guest']) who;

-- The server keeps its own words -----------------------------------------------------------------------------
SELECT pg_temp.works('the server sends its own words, sent ' || way, 'server', pg_temp.send(way, 'reminder', 'guestp', '{"a":1}'), pg_temp.got('guestp', 'reminder', 'title = ''SPOOF'' AND payload = ''{"a":1}''')) FROM unnest(ARRAY['one','text','list']) way;

SELECT pg_temp.finish();
ROLLBACK;
