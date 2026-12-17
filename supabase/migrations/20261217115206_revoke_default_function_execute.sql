-- New functions get no client access by default: each migration grants EXECUTE explicitly.
-- Per-schema defaults cannot remove the built-in PUBLIC grant, so that revoke is global.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated;
