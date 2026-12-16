-- get_morning_digest_eligible_users is SECURITY DEFINER and returns every
-- eligible user's email and home coordinates. It was created without a
-- REVOKE, so PUBLIC (hence anon and authenticated) could call it over
-- PostgREST. Only the send-morning-digest edge function (service_role) uses it.
-- Named without an argument list so this still applies if a later migration
-- changes the signature first.
REVOKE EXECUTE ON FUNCTION public.get_morning_digest_eligible_users FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_morning_digest_eligible_users TO service_role;
