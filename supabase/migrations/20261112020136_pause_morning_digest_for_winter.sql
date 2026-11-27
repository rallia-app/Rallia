-- Pause the morning digest for the off-season so Resend fits its free tier (100/day).
-- To resume, re-run the DO block from 20260701000000_shard_morning_digest_cron.sql in a new migration.
DO $$
BEGIN
  PERFORM cron.unschedule(jobname)
  FROM cron.job
  WHERE jobname = 'send-morning-digest-daily'
     OR jobname LIKE 'send-morning-digest-shard-%';
END $$;
