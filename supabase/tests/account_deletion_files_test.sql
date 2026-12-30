-- ============================================
-- Account deletion: the files go after the account, and are tried again until none is left
-- ============================================
--   psql "postgresql://postgres:postgres@127.0.0.1:54322/postgres" \
--        -v ON_ERROR_STOP=1 -f supabase/tests/account_deletion_files_test.sql
--
-- One transaction, ROLLBACK at the end: nothing is sent, nothing is erased.
-- ============================================

BEGIN;

DO $$
DECLARE
  v uuid := gen_random_uuid();
  v_other uuid := gen_random_uuid();
BEGIN
  DELETE FROM private.account_cleanup;
  INSERT INTO auth.users (id, email, instance_id, aud, role)
  SELECT id, 'files-' || id || '@example.test', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated' FROM unnest(ARRAY[v, v_other]) id;
  INSERT INTO player (id) VALUES (v), (v_other) ON CONFLICT DO NOTHING;
  INSERT INTO storage.objects (bucket_id, name)
  SELECT b, id || '/' || n || '.jpg' FROM unnest(ARRAY['profile-pictures', 'group-images', 'tournament-logos', 'league-logos', 'report-evidence',
    'feedback-screenshots', 'rating-proof-images', 'rating-proof-documents', 'rating-proof-videos', 'facility-images']) b,
    generate_series(1, 120) n, unnest(ARRAY[v, v_other]) id;

  ASSERT NOT EXISTS (SELECT 1 FROM deleted_account_files(v)), 'the files of an open account are never listed';
  PERFORM private.request_account_cleanup();

  PERFORM anonymize_account(v);
  ASSERT (SELECT array_agg(p) = ARRAY[v] FROM pending_account_cleanups() p), 'pending as soon as the account is closed';
  ASSERT (SELECT count(*) = 1080 FROM deleted_account_files(v, 5000)), 'every file, past 100 of a kind, in every bucket of a person';
  ASSERT NOT EXISTS (SELECT 1 FROM deleted_account_files(v, 5000) f WHERE f.bucket_id = 'facility-images' OR f.name NOT LIKE v || '/%'),
    'never a club file, never someone else''s';
  ASSERT (SELECT count(*) = 500 FROM deleted_account_files(v)), 'by pages';
  ASSERT NOT EXISTS (SELECT 1 FROM deleted_account_files(v_other)), 'someone else';

  ASSERT NOT record_account_cleanup(v, 'storage down'), 'a failure stays pending';
  ASSERT NOT record_account_cleanup(v), 'so does an account that still has files';
  ASSERT (SELECT attempts = 2 AND done_at IS NULL FROM private.account_cleanup WHERE user_id = v), 'attempts counted';
  PERFORM set_config('storage.allow_delete_query', 'true', true);
  DELETE FROM storage.objects WHERE name LIKE v || '/%' AND bucket_id <> 'facility-images';
  ASSERT record_account_cleanup(v), 'done once nothing is left';
  ASSERT NOT EXISTS (SELECT 1 FROM pending_account_cleanups()), 'and not asked again';
END $$;

-- The proof videos, which live at Backblaze.
DO $$
DECLARE
  v uuid := gen_random_uuid();
  v_other uuid := gen_random_uuid();
BEGIN
  DELETE FROM private.account_cleanup;
  INSERT INTO auth.users (id, email, instance_id, aud, role)
  SELECT id, 'videos-' || id || '@example.test', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated' FROM unnest(ARRAY[v, v_other]) id;
  INSERT INTO player (id) VALUES (v), (v_other) ON CONFLICT DO NOTHING;
  INSERT INTO file (uploaded_by, storage_key, url, original_name, file_type, mime_type, file_size, storage_provider)
  SELECT id, 'backblaze/rating-proofs/' || id || '/' || n || '.mp4', 'https://video.test', 'v.mp4', 'video', 'video/mp4', 1, 'backblaze'
    FROM unnest(ARRAY[v, v_other]) id, generate_series(1, 2) n;

  ASSERT NOT EXISTS (SELECT 1 FROM deleted_account_videos(v)), 'the videos of an open account are never listed';
  PERFORM anonymize_account(v);
  ASSERT (SELECT count(*) = 2 AND bool_and(storage_key LIKE '%' || v || '%') FROM deleted_account_videos(v)), 'both videos, only theirs';
  ASSERT NOT record_account_cleanup(v), 'pending while a video is left';
  ASSERT NOT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE key = 'account_files_waiting:' || v), 'nothing to report on the first day';
  PERFORM record_account_cleanup(v, 'BACKBLAZE_ERASE_KEY_ID is not set');
  UPDATE private.account_cleanup SET requested_at = now() - interval '2 days' WHERE user_id = v;
  ASSERT EXISTS (SELECT 1 FROM lt_money_watchlist() WHERE key = 'account_files_waiting:' || v AND detail LIKE '%BACKBLAZE%'), 'the team is told after a day';
  DELETE FROM file WHERE id IN (SELECT file_id FROM deleted_account_videos(v));
  ASSERT record_account_cleanup(v), 'done once the videos are gone';
  ASSERT (SELECT count(*) = 2 FROM file WHERE uploaded_by = v_other), 'someone else keeps theirs';
END $$;

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.pending_account_cleanups(integer)', 'public.deleted_account_files(uuid, integer)', 'public.record_account_cleanup(uuid, text)',
    'public.deleted_account_videos(uuid)'] LOOP
    ASSERT has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE')
       AND NOT has_function_privilege('anon', f, 'EXECUTE'), f || ' is for the server only';
  END LOOP;
  ASSERT NOT has_table_privilege('authenticated', 'private.account_cleanup', 'SELECT'), 'the list is private';
  ASSERT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'clean-deleted-accounts' AND command LIKE '%request_account_cleanup%'), 'tried again every hour';
END $$;

ROLLBACK;
