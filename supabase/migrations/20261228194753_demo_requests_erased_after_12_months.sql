-- Demo requests hold a name, an e-mail and an IP address: kept 12 months.
SELECT cron.schedule('erase-old-demo-requests', '45 4 * * *',
  $$DELETE FROM public.organizer_demo_request WHERE created_at < now() - interval '12 months'$$);
