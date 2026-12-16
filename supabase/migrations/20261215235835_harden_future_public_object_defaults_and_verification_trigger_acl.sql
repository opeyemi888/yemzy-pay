-- YEMZY PAY DEVELOPMENT
-- Records the security hardening applied to the development Supabase project.
-- This migration has already been applied to development project:
-- ufvgojmafmmwgfuohxph
-- Do not apply this migration to production without a separate review and approval.

BEGIN;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres
IN SCHEMA public
REVOKE ALL ON TABLES
FROM anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres
IN SCHEMA public
REVOKE ALL ON SEQUENCES
FROM anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres
IN SCHEMA public
REVOKE EXECUTE ON FUNCTIONS
FROM anon, authenticated, service_role;

ALTER DEFAULT PRIVILEGES FOR ROLE postgres
REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

REVOKE EXECUTE
ON FUNCTION public.protect_business_verification()
FROM PUBLIC;

COMMIT;
