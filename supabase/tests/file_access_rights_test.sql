-- Who can open, list, replace or delete a picture, a proof or a screenshot by a direct request.
\set QUIET on
BEGIN;
\ir helpers/access_checks.sql
-- Storage refuses any direct delete without this, whoever asks.
SET LOCAL storage.allow_delete_query = 'true';

SELECT pg_temp.add_person(n) FROM unnest(ARRAY['owner','other','moderator','support']) n;
SELECT id AS sport FROM sport WHERE name = 'tennis' \gset
SET LOCAL session_replication_role = replica;
INSERT INTO admin (id, role) VALUES (pg_temp.person('moderator'), 'moderator'), (pg_temp.person('support'), 'support');

CREATE TEMP TABLE prs AS SELECT p.id AS player_id, p.name, gen_random_uuid() AS id FROM person p WHERE name IN ('owner','other');
INSERT INTO player_rating_score (id, player_id, rating_score_id) SELECT id, player_id, (SELECT id FROM rating_score LIMIT 1) FROM prs;

CREATE TEMP TABLE pf (kind text PRIMARY KEY, id uuid DEFAULT gen_random_uuid(), proof uuid DEFAULT gen_random_uuid());
INSERT INTO pf (kind) VALUES ('approved'),('waiting'),('refused'),('deleted');
CREATE FUNCTION pg_temp.f(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM pf WHERE kind = p_kind $$;
CREATE FUNCTION pg_temp.p(p_kind text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT proof FROM pf WHERE kind = p_kind $$;
CREATE FUNCTION pg_temp.path(p_who text, p_file text) RETURNS text LANGUAGE sql STABLE AS $$ SELECT pg_temp.person(p_who) || '/' || p_file $$;
INSERT INTO file (id, uploaded_by, storage_key, url, thumbnail_url, original_name, file_type, mime_type, file_size, storage_provider)
SELECT id, pg_temp.person('owner'), 'rating-proof-images/' || pg_temp.path('owner', kind || '.jpg'), 'http://x/' || kind,
       'http://x/storage/v1/object/public/rating-proof-images/' || pg_temp.path('owner', kind || '-thumb.jpg'), kind, 'image', 'image/jpeg', 1, 'supabase' FROM pf;
INSERT INTO file (id, uploaded_by, storage_key, url, original_name, file_type, mime_type, file_size, storage_provider)
VALUES (gen_random_uuid(), pg_temp.person('owner'), 'loose/' || pg_temp.path('owner','a.jpg'), 'x', 'loose', 'image', 'image/jpeg', 1, 'supabase'),
       (gen_random_uuid(), pg_temp.person('owner'), 'facility-images/ct/a.jpg', 'x', 'court', 'image', 'image/jpeg', 1, 'supabase');
INSERT INTO rating_proof (id, player_rating_score_id, proof_type, file_id, title, status, is_active)
SELECT proof, (SELECT id FROM prs WHERE name = 'owner'), 'file', id, kind,
       (CASE kind WHEN 'approved' THEN 'approved' WHEN 'refused' THEN 'rejected' ELSE 'pending' END)::proof_status_enum, kind <> 'deleted' FROM pf;
INSERT INTO storage.objects (bucket_id, name, owner_id)
SELECT 'rating-proof-images', pg_temp.path('owner', kind || s), pg_temp.person('owner')::text FROM pf CROSS JOIN unnest(ARRAY['.jpg','-thumb.jpg']) s;
INSERT INTO storage.objects (bucket_id, name, owner_id)
SELECT b, pg_temp.path('owner', 'a.jpg'), pg_temp.person('owner')::text
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos','feedback-screenshots','report-evidence','rating-proof-documents','rating-proof-videos']) b;
SET LOCAL session_replication_role = origin;
-- The server writes the notes the way the team and the automatic check do.
UPDATE rating_proof SET review_notes = 'a private note' WHERE id = pg_temp.p('approved');
UPDATE rating_proof SET auto_flag_status = 'implausible', auto_flag_reason = 'a private reason', auto_flag_confidence = 0.9 WHERE id = pg_temp.p('waiting');
GRANT SELECT ON pf, prs TO anon, authenticated, service_role;

-- Proofs ----------------------------------------------------------------------------------
SELECT pg_temp.reads(who || ' reads the ' || kind || ' proof', who, format('SELECT 1 FROM rating_proof WHERE id = %L', pg_temp.p(kind)), n)
  FROM (VALUES ('approved','other',1),('waiting','other',1),('refused','other',0),('deleted','other',0),('refused','support',0),
               ('approved','owner',1),('refused','owner',1),('deleted','owner',1),('refused','moderator',1),('approved','guest',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads the notes of the team', who, 'SELECT 1 FROM rating_proof WHERE review_notes IS NOT NULL OR auto_flag_reason IS NOT NULL OR auto_flag_status <> ''pending''', 0)
  FROM unnest(ARRAY['other','owner','guest']) who;
SELECT pg_temp.refused(who || ' reads the private notes', who, 'SELECT set_config(''test.rows'', (SELECT count(*) FROM rating_proof_review)::text, true)', 'COALESCE(NULLIF(current_setting(''test.rows'', true), ''''), ''0'')::int > 0')
  FROM unnest(ARRAY['other','owner','guest','support']) who;
SELECT pg_temp.reads('the admin pages keep the notes', 'server', format('SELECT 1 FROM rating_proof_review WHERE (proof_id = %L AND review_notes = ''a private note'') OR (proof_id = %L AND auto_flag_status = ''implausible'' AND auto_flag_reason = ''a private reason'')', pg_temp.p('approved'), pg_temp.p('waiting')), 2);
SELECT pg_temp.works('a new file clears the notes of the old one', 'owner', format('UPDATE rating_proof SET file_id = %L WHERE id = %L', pg_temp.f('approved'), pg_temp.p('waiting')),
  format('NOT EXISTS (SELECT 1 FROM rating_proof_review WHERE proof_id = %L)', pg_temp.p('waiting')));
SELECT pg_temp.works('a player deletes a proof as the app does', 'owner', format('UPDATE rating_proof SET is_active = false WHERE id = %L', pg_temp.p('approved')),
  format('NOT (SELECT is_active FROM rating_proof WHERE id = %L)', pg_temp.p('approved')));
SELECT pg_temp.works('a player adds a proof as the app does', 'owner',
  format('INSERT INTO rating_proof (player_rating_score_id, proof_type, external_url, title, status) VALUES (%L, ''external_link'', ''http://x'', ''new'', ''pending'') RETURNING id', (SELECT id FROM prs WHERE name = 'owner')),
  'EXISTS (SELECT 1 FROM rating_proof WHERE title = ''new'')');

-- The file list ---------------------------------------------------------------------------
SELECT pg_temp.reads(who || ' reads the file of the ' || kind || ' proof', who, format('SELECT 1 FROM file WHERE id = %L', pg_temp.f(kind)), n)
  FROM (VALUES ('approved','other',1),('waiting','other',1),('refused','other',0),('deleted','other',0),('refused','owner',1),('refused','moderator',1),('approved','guest',0)) c(kind, who, n);
SELECT pg_temp.reads(who || ' reads a file shown nowhere', who, 'SELECT 1 FROM file WHERE original_name = ''loose''', n) FROM (VALUES ('other',0),('support',0),('owner',1)) c(who, n);
SELECT pg_temp.reads('a court picture stays listed', 'other', 'SELECT 1 FROM file WHERE original_name = ''court''', 1);
SELECT pg_temp.refused('a player opens a refused file through a proof of their own', 'other', format('SELECT set_config(''test.rows'', (SELECT count(*) FROM file WHERE id = %L)::text, true)', pg_temp.f('refused')),
  'COALESCE(NULLIF(current_setting(''test.rows'', true), ''''), ''0'')::int > 0',
  format('INSERT INTO rating_proof (player_rating_score_id, proof_type, file_id, title) VALUES (%L, ''file'', %L, ''mine'')', (SELECT id FROM prs WHERE name = 'other'), pg_temp.f('refused')));
SELECT pg_temp.works('a player records a file as the app does', 'other',
  format('INSERT INTO file (uploaded_by, storage_key, url, original_name, file_type, mime_type, file_size, storage_provider) VALUES (%L, ''rating-proof-images/new'', ''x'', ''new'', ''image'', ''image/jpeg'', 1, ''supabase'') RETURNING id', pg_temp.person('other')),
  'EXISTS (SELECT 1 FROM file WHERE original_name = ''new'')');

-- Stored files ------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.obj(p_bucket text, p_file text) RETURNS text LANGUAGE sql AS $$ SELECT format('SELECT 1 FROM storage.objects WHERE bucket_id = %L AND name = %L', p_bucket, pg_temp.path('owner', p_file)) $$;
SELECT pg_temp.reads(who || ' opens the ' || file, who, pg_temp.obj('rating-proof-images', file), n)
  FROM (VALUES ('approved.jpg','other',1),('approved-thumb.jpg','other',1),('waiting.jpg','other',1),('refused.jpg','other',0),('refused-thumb.jpg','other',0),('deleted.jpg','other',0),
               ('refused.jpg','owner',1),('refused.jpg','moderator',1),('refused.jpg','support',0),('approved.jpg','guest',0)) c(file, who, n);
SELECT pg_temp.reads(who || ' opens a file of ' || b || ' that is on no proof', who, pg_temp.obj(b, 'a.jpg'), n)
  FROM unnest(ARRAY['rating-proof-documents','rating-proof-videos']) b CROSS JOIN (VALUES ('other',0),('owner',1),('moderator',1)) c(who, n);
SELECT pg_temp.reads(who || ' opens a file of ' || b, who, pg_temp.obj(b, 'a.jpg'), n)
  FROM unnest(ARRAY['feedback-screenshots','report-evidence']) b CROSS JOIN (VALUES ('other',0),('guest',0),('support',0),('owner',1),('moderator',1)) c(who, n);
SELECT pg_temp.reads(who || ' lists ' || b, who, pg_temp.obj(b, 'a.jpg'), n)
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos']) b CROSS JOIN (VALUES ('other',0),('guest',0),('owner',1)) c(who, n);

SELECT pg_temp.refused('someone deletes a picture of ' || b, 'other', format('DELETE FROM storage.objects WHERE bucket_id = %L AND name = %L', b, pg_temp.path('owner','a.jpg')),
  format('NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = %L AND name = %L)', b, pg_temp.path('owner','a.jpg')))
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos','feedback-screenshots','report-evidence','rating-proof-documents']) b;
SELECT pg_temp.refused('someone replaces a picture of ' || b, 'other', format('UPDATE storage.objects SET version = ''mine'' WHERE bucket_id = %L AND name = %L', b, pg_temp.path('owner','a.jpg')),
  format('EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = %L AND version = ''mine'')', b))
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos']) b;
SELECT pg_temp.refused('someone adds a file in the folder of another in ' || b, 'other', format('INSERT INTO storage.objects (bucket_id, name) VALUES (%L, %L)', b, pg_temp.path('owner','b.jpg')),
  format('EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = %L AND name = %L)', b, pg_temp.path('owner','b.jpg')))
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos','feedback-screenshots','report-evidence']) b;
SELECT pg_temp.works('a player adds a file to ' || b, 'other', format('INSERT INTO storage.objects (bucket_id, name) VALUES (%L, %L) RETURNING id', b, pg_temp.path('other','b.jpg')),
  format('EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = %L AND name = %L)', b, pg_temp.path('other','b.jpg')))
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos','feedback-screenshots','report-evidence','rating-proof-images','rating-proof-documents','rating-proof-videos']) b;
SELECT pg_temp.works('a player deletes their own picture of ' || b, 'owner', format('DELETE FROM storage.objects WHERE bucket_id = %L AND name = %L', b, pg_temp.path('owner','a.jpg')),
  format('NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = %L AND name = %L)', b, pg_temp.path('owner','a.jpg')))
  FROM unnest(ARRAY['group-images','tournament-logos','league-logos']) b;

SELECT pg_temp.works('the automatic check of proofs is on hold', 'server', 'SELECT 1',
  '(SELECT count(*) = 2 FROM pg_trigger WHERE tgrelid = ''rating_proof''::regclass AND tgname LIKE ''trg_dispatch_rating_proof_auto_flag_%'' AND tgenabled = ''D'')');

SELECT pg_temp.finish();
ROLLBACK;
