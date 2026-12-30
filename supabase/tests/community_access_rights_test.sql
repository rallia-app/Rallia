-- Who may read and change a community, its members and what is posted in it.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['founder','mod','member','asker','refused','gone','outsider','friend']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
SELECT id AS court FROM facility LIMIT 1 \gset
\set open f2000000-0000-4000-8000-000000000001
\set closed f2000000-0000-4000-8000-000000000002
\set crew f2000000-0000-4000-8000-000000000003
\set game f3000000-0000-4000-8000-000000000001
\set other f3000000-0000-4000-8000-000000000002
\set empty f1000000-0000-4000-8000-000000000001
\set team f1000000-0000-4000-8000-000000000002

INSERT INTO facility (id, name, slug, address, city)
SELECT 'fa000000-0000-4000-8000-000000000001', 'Test courts', 'test-courts-access', '1 Test St', 'Montreal'
 WHERE NOT EXISTS (SELECT 1 FROM facility);
SELECT id AS court FROM facility LIMIT 1 \gset

INSERT INTO network (id, name, network_type_id, created_by, is_private, sport_id, invite_code)
SELECT v.id::uuid, v.name, nt.id, pg_temp.person('founder'), v.private, :'sport', v.code
  FROM (VALUES (:'open', 'Open community', 'community', false, 'OPENCODE1'),
               (:'closed', 'Private community', 'community', true, 'SHUTCODE1'),
               (:'crew', 'Friends group', 'player_group', true, 'CREWCODE1')) v(id, name, type, private, code)
  JOIN network_type nt ON nt.name = v.type;
INSERT INTO network_member (network_id, player_id, status, role, request_type)
SELECT n.id, p.id, v.status::network_member_status, v.role::network_member_role_enum, 'join_request'
  FROM (VALUES ('mod','active','moderator'), ('member','active','member'), ('asker','pending','member'),
               ('refused','blocked','member'), ('gone','removed','member')) v(who, status, role)
  JOIN person p ON p.name = v.who, network n WHERE n.id IN (:'open', :'closed', :'crew');
INSERT INTO network_favorite_facility (network_id, facility_id) SELECT id, :'court' FROM network WHERE id IN (:'open', :'closed', :'crew');
INSERT INTO match (id, sport_id, match_date, start_time, end_time, created_by, visibility, join_mode, format, location_type)
VALUES (:'game', :'sport', current_date + 5, '10:00', '11:00', pg_temp.person('member'), 'public', 'direct', 'singles', 'tbd'),
       (:'other', :'sport', current_date + 6, '10:00', '11:00', pg_temp.person('outsider'), 'private', 'direct', 'singles', 'tbd');
INSERT INTO match_participant (match_id, player_id, status) VALUES (:'other', pg_temp.person('gone'), 'left');
INSERT INTO conversation (id, conversation_type, created_by, title)
VALUES (:'empty', 'direct', pg_temp.person('founder'), NULL), (:'team', 'group', pg_temp.person('founder'), 'Team');
INSERT INTO conversation_participant (conversation_id, player_id) VALUES (:'team', pg_temp.person('founder')), (:'team', pg_temp.person('member'));
INSERT INTO message (conversation_id, sender_id, content) VALUES (:'team', pg_temp.person('member'), 'hello');

CREATE FUNCTION pg_temp.seat(p_net text, p_who text) RETURNS uuid LANGUAGE sql AS
$$ SELECT id FROM network_member WHERE network_id = p_net::uuid AND player_id = pg_temp.person(p_who) $$;
CREATE FUNCTION pg_temp.has(p_net text, p_who text, p_status text DEFAULT 'active', p_role text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT format('EXISTS (SELECT 1 FROM network_member WHERE network_id = %L AND player_id = %L AND status::text = %L AND (%L IS NULL OR role::text = %4$L))',
                p_net, pg_temp.person(p_who), p_status, p_role) $$;
CREATE FUNCTION pg_temp.members_of(p_net text, p_where text DEFAULT 'true') RETURNS text LANGUAGE sql AS
$$ SELECT format('SELECT 1 FROM network_member WHERE network_id = %L AND %s', p_net, p_where) $$;

-- The member list --------------------------------------------------------------
SELECT pg_temp.reads(who || ' reads who asked, was refused or was removed in a public community', who,
  pg_temp.members_of(:'open', 'status <> ''active'''), 0) FROM unnest(ARRAY['guest','outsider','member']) who;
SELECT pg_temp.reads(who || ' reads the active members of a public community', who, pg_temp.members_of(:'open', 'status = ''active'''), 3)
  FROM unnest(ARRAY['guest','outsider','member','mod','asker']) who;
SELECT pg_temp.reads('someone who asked reads their own request', 'asker', pg_temp.members_of(:'open', format('player_id = %L', pg_temp.person('asker'))), 1);
SELECT pg_temp.reads('someone who left reads their own row', 'gone', pg_temp.members_of(:'closed'), 1);
SELECT pg_temp.reads(who || ' reads every member row', who, pg_temp.members_of(:'closed'), 6) FROM unnest(ARRAY['mod','founder']) who;
SELECT pg_temp.reads(who || ' reads the members of a private community', who, pg_temp.members_of(:'closed', format('player_id <> COALESCE(auth.uid(), %L)', :'closed')), 0)
  FROM unnest(ARRAY['guest','outsider','asker','refused','gone']) who;
SELECT pg_temp.reads('a member reads the active members of a private community', 'member', pg_temp.members_of(:'closed'), 3);

-- The community itself ---------------------------------------------------------
SELECT pg_temp.reads(who || ' reads a public community', who, format('SELECT 1 FROM network WHERE id = %L', :'open'), 1) FROM unnest(ARRAY['guest','outsider']) who;
SELECT pg_temp.reads(who || ' reads a private ' || n.kind, who, format('SELECT 1 FROM network WHERE id = %L', n.id), 0)
  FROM unnest(ARRAY['guest','outsider','gone']) who, (VALUES ('community', :'closed'), ('group', :'crew')) n(kind, id);
SELECT pg_temp.reads(who || ' reads a friends group left without a privacy value, and its code', who, format('SELECT invite_code FROM network WHERE id = %L', :'crew'), 0,
  format('UPDATE network SET is_private = NULL WHERE id = %L', :'crew')) FROM unnest(ARRAY['guest','outsider']) who;
SELECT pg_temp.reads(who || ' reads the favourite courts of a private ' || n.kind, who, format('SELECT 1 FROM network_favorite_facility WHERE network_id = %L', n.id), 0)
  FROM unnest(ARRAY['guest','outsider','gone']) who, (VALUES ('community', :'closed'), ('group', :'crew')) n(kind, id);
SELECT pg_temp.reads(who || ' reads the favourite courts of a public community', who, format('SELECT 1 FROM network_favorite_facility WHERE network_id = %L', :'open'), 1)
  FROM unnest(ARRAY['guest','outsider','member']) who;
SELECT pg_temp.reads('a member reads the favourite courts of their private ' || n.kind, 'member', format('SELECT 1 FROM network_favorite_facility WHERE network_id = %L', n.id), 1)
  FROM (VALUES ('community', :'closed'), ('group', :'crew')) n(kind, id);

-- Joining ----------------------------------------------------------------------
SELECT pg_temp.refused(who || ' sends a join request in the name of someone else', who,
  format('SELECT request_to_join_community(%L, %L)', :'open', pg_temp.person('friend')), pg_temp.has(:'open', 'friend', 'pending')) FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.works('a player asks to join' || v.how, 'outsider', format('SELECT request_to_join_community(%L%s)', :'open', v.arg), pg_temp.has(:'open', 'outsider', 'pending', 'member'))
  FROM (VALUES (' with their id', format(', %L', pg_temp.person('outsider'))), (' without an id', '')) v(how, arg);
SELECT pg_temp.refused(who || ' accepts a request by naming a moderator', who,
  format('SELECT approve_community_member(%L, %L, %L)', :'open', pg_temp.seat(:'open', 'asker'), pg_temp.person('mod')), pg_temp.has(:'open', 'asker')) FROM unnest(ARRAY['outsider','asker','member','guest']) who;
SELECT pg_temp.refused(who || ' refuses a request by naming a moderator', who,
  format('SELECT reject_community_member(%L, %L, %L)', :'open', pg_temp.seat(:'open', 'asker'), pg_temp.person('mod')), 'NOT ' || pg_temp.has(:'open', 'asker', 'pending')) FROM unnest(ARRAY['outsider','member','guest']) who;
SELECT pg_temp.reads(who || ' reads the waiting list by naming a moderator', who,
  format('SELECT * FROM get_pending_community_members(%L, %L)', :'open', pg_temp.person('mod')), 0) FROM unnest(ARRAY['outsider','member','guest']) who;
SELECT pg_temp.works('a moderator accepts a request', 'mod', format('SELECT approve_community_member(%L, %L, %L)', :'open', pg_temp.seat(:'open', 'asker'), pg_temp.person('mod')), pg_temp.has(:'open', 'asker'));
SELECT pg_temp.works('a moderator refuses a request', 'mod', format('SELECT reject_community_member(%L, %L, %L)', :'open', pg_temp.seat(:'open', 'asker'), pg_temp.person('mod')), 'NOT ' || pg_temp.has(:'open', 'asker', 'pending'));
SELECT pg_temp.reads('a moderator reads the waiting list', 'mod', format('SELECT * FROM get_pending_community_members(%L, %L)', :'open', pg_temp.person('mod')), 1);
SELECT pg_temp.refused('someone suggests a player by naming a member', 'outsider',
  format('SELECT refer_player_to_community(%L, %L, %L)', :'open', pg_temp.person('friend'), pg_temp.person('member')), pg_temp.has(:'open', 'friend', 'pending'));
SELECT pg_temp.works('a member suggests a player', 'member',
  format('SELECT refer_player_to_community(%L, %L, %L)', :'open', pg_temp.person('friend'), pg_temp.person('member')), pg_temp.has(:'open', 'friend', 'pending'));
SELECT pg_temp.reads(who || ' asks whether someone was refused by a community', who,
  format('SELECT 1 FROM check_community_access(%L, %L) WHERE membership_status IS NOT NULL', :'open', pg_temp.person('refused')), 0) FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.reads(who || ' reads the communities someone else belongs to', who, format('SELECT 1 FROM get_player_communities(%L)', pg_temp.person('member')), 0) FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.reads(who || ' reads the groups someone else belongs to', who, format('SELECT 1 FROM get_player_groups(%L)', pg_temp.person('member')), 0) FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.reads(who || ' reads the status of someone else in the list of communities', who,
  format('SELECT 1 FROM get_public_communities(%L) WHERE membership_status IS NOT NULL', pg_temp.person('asker')), 0) FROM unnest(ARRAY['outsider','guest']) who;
SELECT pg_temp.reads('a player reads their own access', 'asker', format('SELECT 1 FROM check_community_access(%L, %L) WHERE membership_status = ''pending'' AND can_access', :'open', pg_temp.person('asker')), 1);
SELECT pg_temp.reads('a guest reads the access to a public community', 'guest', format('SELECT 1 FROM check_community_access(%L, NULL) WHERE can_access', :'open'), 1);
SELECT pg_temp.reads('a player reads their own communities', 'member', format('SELECT 1 FROM get_player_communities(%L)', pg_temp.person('member')), 2);
SELECT pg_temp.reads('a player sees their status in the list of communities', 'asker', format('SELECT 1 FROM get_public_communities(%L) WHERE id = %L AND membership_status = ''pending''', pg_temp.person('asker'), :'open'), 1);
SELECT pg_temp.reads('a guest reads the list of communities', 'guest', format('SELECT 1 FROM get_public_communities(NULL) WHERE id = %L', :'open'), 1);

-- Adding, promoting and removing -------------------------------------------------
CREATE FUNCTION pg_temp.put(p_net text, p_who text, p_by text, p_role text DEFAULT 'member') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO network_member (network_id, player_id, status, role, added_by, request_type, joined_at) VALUES (%L, %L, ''active'', %L, %L, ''direct_add'', now())',
                p_net, pg_temp.person(p_who), p_role, pg_temp.person(p_by)) $$;
SELECT pg_temp.refused('a plain member adds a player to a community', 'member', pg_temp.put(net, 'friend', 'member'), pg_temp.has(net, 'friend')) FROM unnest(ARRAY[:'open', :'closed']) net;
SELECT pg_temp.refused('an outsider adds themselves to a community', 'outsider', pg_temp.put(:'open', 'outsider', 'mod'), pg_temp.has(:'open', 'outsider'));
SELECT pg_temp.works(who || ' adds a ' || role, who, pg_temp.put(:'open', 'friend', who, role), pg_temp.has(:'open', 'friend', 'active', role)) FROM unnest(ARRAY['mod','founder']) who, unnest(ARRAY['member','moderator']) role;
SELECT pg_temp.works('a member adds a friend to a group', 'member', pg_temp.put(:'crew', 'friend', 'member') || ' ON CONFLICT (network_id, player_id) DO UPDATE SET status = EXCLUDED.status RETURNING *', pg_temp.has(:'crew', 'friend'));
SELECT pg_temp.refused('a member signs an addition with another name', 'member', pg_temp.put(:'crew', 'friend', 'mod'),
  format('EXISTS (SELECT 1 FROM network_member WHERE network_id = %L AND player_id = %L AND added_by = %L)', :'crew', pg_temp.person('friend'), pg_temp.person('mod')));
SELECT pg_temp.works('a moderator takes back someone who left', 'mod',
  format('UPDATE network_member SET status = ''active'', role = ''member'', joined_at = now(), added_by = %L, request_type = ''direct_add'' WHERE id = %L', pg_temp.person('mod'), pg_temp.seat(:'open', 'gone')), pg_temp.has(:'open', 'gone'));
CREATE FUNCTION pg_temp.set_seat(p_net text, p_who text, p_set text) RETURNS text LANGUAGE sql AS
$$ SELECT format('UPDATE network_member SET %s WHERE network_id = %L AND player_id = %L', p_set, p_net, pg_temp.person(p_who)) $$;
SELECT pg_temp.works('a member leaves', 'member', pg_temp.set_seat(net, 'member', 'status = ''removed'''), pg_temp.has(net, 'member', 'removed')) FROM unnest(ARRAY[:'open', :'crew']) net;
SELECT pg_temp.refused('a member leaves with a moderator role for later', 'member', pg_temp.set_seat(:'crew', 'member', 'status = ''removed'', role = ''moderator'''), pg_temp.has(:'crew', 'member', 'removed', 'moderator'));
SELECT pg_temp.refused('a member takes the seat of someone else', 'member',
  pg_temp.set_seat(:'open', 'member', format('status = ''removed'', player_id = %L', pg_temp.person('friend'))), pg_temp.has(:'open', 'friend', 'removed'));
SELECT pg_temp.refused('a moderator who left comes back as moderator ' || v.how, 'mod', v.sql, pg_temp.has(v.net, 'mod', v.status, 'moderator'), pg_temp.set_seat(v.net, 'mod', 'status = ''removed'''))
  FROM (VALUES ('with the group code', :'crew', format('SELECT join_group_by_invite_code(''CREWCODE1'', %L)', pg_temp.person('mod')), 'active'),
               ('by asking again', :'open', format('SELECT request_to_join_community(%L)', :'open'), 'pending')) v(how, net, sql, status);
SELECT pg_temp.works('a player joins a group with its code', 'outsider', format('SELECT join_group_by_invite_code(''CREWCODE1'', %L)', pg_temp.person('outsider')), pg_temp.has(:'crew', 'outsider', 'active', 'member'));
SELECT pg_temp.works('a moderator promotes a member', 'mod', pg_temp.set_seat(net, 'member', 'role = ''moderator'''), pg_temp.has(net, 'member', 'active', 'moderator')) FROM unnest(ARRAY[:'open', :'crew']) net;
SELECT pg_temp.works('a moderator removes a member', 'mod', pg_temp.set_seat(net, 'member', 'status = ''removed'''), pg_temp.has(net, 'member', 'removed')) FROM unnest(ARRAY[:'open', :'crew']) net;
SELECT pg_temp.refused('a moderator ' || v.what || ' the founder of a community', 'mod', pg_temp.set_seat(:'open', 'founder', v.set), 'NOT ' || pg_temp.has(:'open', 'founder', 'active', 'moderator'))
  FROM (VALUES ('removes', 'status = ''removed'''), ('demotes', 'role = ''member''')) v(what, set);
SELECT pg_temp.refused('a moderator demotes another moderator of a community', 'mod', pg_temp.set_seat(:'open', 'member', 'role = ''member'''), pg_temp.has(:'open', 'member', 'active', 'member'), pg_temp.set_seat(:'open', 'member', 'role = ''moderator'''));
SELECT pg_temp.works('the founder demotes a moderator', 'founder', pg_temp.set_seat(:'open', 'mod', 'role = ''member'''), pg_temp.has(:'open', 'mod', 'active', 'member'));
SELECT pg_temp.works('a moderator demotes a moderator of a group', 'mod', pg_temp.set_seat(:'crew', 'member', 'role = ''member'''), pg_temp.has(:'crew', 'member', 'active', 'member'), pg_temp.set_seat(:'crew', 'member', 'role = ''moderator'''));

-- What a moderator may change ----------------------------------------------------
CREATE FUNCTION pg_temp.edit(p_net text, p_set text) RETURNS text LANGUAGE sql AS $$ SELECT format('UPDATE network SET %s WHERE id = %L', p_set, p_net) $$;
SELECT pg_temp.refused(who || ' changes the ' || v.what || ' of their community', who, pg_temp.edit(:'open', v.set), format('EXISTS (SELECT 1 FROM network WHERE id = %L AND %s)', :'open', v.seen))
  FROM unnest(ARRAY['mod','founder']) who, (VALUES
    ('badge', 'is_certified = true, certified_at = now()', 'is_certified'),
    ('founder', format('created_by = %L', pg_temp.person('member')), format('created_by = %L', pg_temp.person('member'))),
    ('chat', format('conversation_id = %L', :'empty'), format('conversation_id = %L', :'empty')),
    ('type', format('network_type_id = %L', (SELECT id FROM network_type WHERE name = 'player_group')), format('network_type_id = %L', (SELECT id FROM network_type WHERE name = 'player_group'))),
    ('member count', 'member_count = 5000', 'member_count = 5000'),
    ('code', 'invite_code = ''MINE''', 'invite_code = ''MINE'''),
    ('city', 'market_id = NULL, zone = ''ouest''', 'zone = ''ouest''')) v(what, set, seen);
SELECT pg_temp.works('a moderator edits the community', 'mod',
  pg_temp.edit(:'open', format('name = ''New'', description = ''d'', cover_image_url = ''https://example.test/a.png'', is_private = true, sport_id = %L, min_rating_score_id = NULL, require_certified_rating = false, updated_at = now()', :'sport')) || ' RETURNING *',
  format('EXISTS (SELECT 1 FROM network WHERE id = %L AND name = ''New'' AND is_private)', :'open'));
SELECT pg_temp.works('a moderator edits the group', 'mod', pg_temp.edit(:'crew', 'name = ''New'', updated_at = now()'), format('EXISTS (SELECT 1 FROM network WHERE id = %L AND name = ''New'')', :'crew'));
SELECT pg_temp.refused('a moderator opens a friends group to everyone', 'mod', pg_temp.edit(:'crew', 'is_private = false'), format('EXISTS (SELECT 1 FROM network WHERE id = %L AND NOT is_private)', :'crew'));
SELECT pg_temp.works('a player creates a community', 'outsider',
  format('INSERT INTO network (name, network_type_id, created_by, is_private, max_members) SELECT ''Mine'', id, %L, false, NULL FROM network_type WHERE name = ''community'' RETURNING *', pg_temp.person('outsider')),
  format('EXISTS (SELECT 1 FROM network n JOIN network_member m ON m.network_id = n.id WHERE n.name = ''Mine'' AND n.member_count = 1 AND n.conversation_id IS NOT NULL AND m.player_id = %L AND m.role = ''moderator'')', pg_temp.person('outsider')));
SELECT pg_temp.refused('a player creates a community ' || v.what, 'outsider',
  format('INSERT INTO network (name, network_type_id, created_by, is_private, %s) SELECT ''Mine'', id, %L, false, %s FROM network_type WHERE name = ''community''', v.col, pg_temp.person('outsider'), v.val),
  format('EXISTS (SELECT 1 FROM network WHERE name = ''Mine'' AND %s)', v.seen))
  FROM (VALUES ('with the badge', 'is_certified', 'true', 'is_certified'),
               ('on top of a chat of other people', 'conversation_id', format('%L', :'team'), format('conversation_id = %L', :'team'))) v(what, col, val, seen);
SELECT pg_temp.works('the server gives the badge', 'server', pg_temp.edit(:'open', 'is_certified = true'), format('EXISTS (SELECT 1 FROM network WHERE id = %L AND is_certified)', :'open'));

-- Games posted in it --------------------------------------------------------------
CREATE FUNCTION pg_temp.post(p_match text, p_net text, p_by text) RETURNS text LANGUAGE sql AS
$$ SELECT format('INSERT INTO match_network (match_id, network_id, posted_by) VALUES (%L, %L, %L)', p_match, p_net, pg_temp.person(p_by)) $$;
CREATE FUNCTION pg_temp.posted(p_match text, p_net text) RETURNS text LANGUAGE sql AS
$$ SELECT format('EXISTS (SELECT 1 FROM match_network WHERE match_id = %L AND network_id = %L)', p_match, p_net) $$;
SELECT pg_temp.refused('a member posts a game they are not in', 'member', pg_temp.post(:'other', :'open', 'member'), pg_temp.posted(:'other', :'open'));
SELECT pg_temp.refused('someone posts their game in a community they are not in', 'member', pg_temp.post(:'game', :'closed', 'member'), pg_temp.posted(:'game', :'closed'), pg_temp.set_seat(:'closed', 'member', 'status = ''removed'''));
SELECT pg_temp.refused('a member posts a game they left', 'gone', pg_temp.post(:'other', :'open', 'gone'), pg_temp.posted(:'other', :'open'), pg_temp.set_seat(:'open', 'gone', 'status = ''active'''));
SELECT pg_temp.refused('a member posts a game in the name of someone else', 'member', pg_temp.post(:'game', :'open', 'mod'), pg_temp.posted(:'game', :'open'));
SELECT pg_temp.works('a member posts their game', 'member', pg_temp.post(:'game', net, 'member'), pg_temp.posted(:'game', net)) FROM unnest(ARRAY[:'open', :'crew']) net;

-- Chats ----------------------------------------------------------------------------
CREATE FUNCTION pg_temp.erase(p_chat text) RETURNS text LANGUAGE sql AS $$ SELECT format('DELETE FROM conversation WHERE id = %L', p_chat) $$;
SELECT pg_temp.refused('the person who started a chat erases it with its messages', 'founder', pg_temp.erase(c.id::text), format('NOT EXISTS (SELECT 1 FROM conversation WHERE id = %L)', c.id),
  format('INSERT INTO message (conversation_id, sender_id, content) VALUES (%L, %L, ''hi'')', c.id, pg_temp.person('member')))
  FROM (SELECT :'team'::uuid AS id UNION ALL SELECT conversation_id FROM network WHERE id = :'open') c;
SELECT pg_temp.refused('the person who started a community erases its empty chat', 'founder', pg_temp.erase(conversation_id::text), format('NOT EXISTS (SELECT 1 FROM conversation WHERE id = %L)', conversation_id)) FROM network WHERE id = :'open';
SELECT pg_temp.works('the app undoes a chat it could not finish creating', 'founder', pg_temp.erase(:'empty'), format('NOT EXISTS (SELECT 1 FROM conversation WHERE id = %L)', :'empty'));
CREATE FUNCTION pg_temp.say(p_chars int, p_type text DEFAULT 'user') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO message (conversation_id, sender_id, content, message_type) VALUES (''f1000000-0000-4000-8000-000000000002'', %L, repeat(''é'', %s), %L)', pg_temp.person('member'), p_chars, p_type) $$;
SELECT pg_temp.refused('a message of ' || n || ' characters', 'member', pg_temp.say(n), format('EXISTS (SELECT 1 FROM message WHERE length(content) = %s)', n)) FROM unnest(ARRAY[2001, 100000]) n;
SELECT pg_temp.works('a message of 2000 characters', 'member', pg_temp.say(2000), 'EXISTS (SELECT 1 FROM message WHERE length(content) = 2000)');
SELECT pg_temp.refused('a message grows past the limit when edited', 'member', 'UPDATE message SET content = repeat(''x'', 2001) WHERE sender_id = auth.uid()', 'EXISTS (SELECT 1 FROM message WHERE length(content) = 2001)');
SELECT pg_temp.works('an older long message can still be deleted', 'member', 'UPDATE message SET content = '''', deleted_at = now() WHERE length(content) = 3000', 'EXISTS (SELECT 1 FROM message WHERE deleted_at IS NOT NULL)', pg_temp.say(3000));

-- The activity log ------------------------------------------------------------------
SELECT pg_temp.reads(who || ' reads the log of who joined and left a public community', who, format('SELECT 1 FROM group_activity WHERE network_id = %L', :'open'), 0) FROM unnest(ARRAY['guest','outsider']) who;
SELECT pg_temp.reads('a member reads in the log who asked to join', 'member', format('SELECT 1 FROM network_activity WHERE network_id = %L', :'open'), 0,
  format('INSERT INTO network_activity (network_id, activity_type, actor_id) VALUES (%L, ''member_joined'', %L)', :'open', pg_temp.person('asker')));
SELECT pg_temp.refused('someone writes in the log of a community', 'outsider',
  format('INSERT INTO network_activity (network_id, activity_type, actor_id) VALUES (%L, ''member_joined'', %L)', :'open', pg_temp.person('mod')), format('EXISTS (SELECT 1 FROM network_activity WHERE network_id = %L)', :'open'));

SELECT pg_temp.finish();
ROLLBACK;
