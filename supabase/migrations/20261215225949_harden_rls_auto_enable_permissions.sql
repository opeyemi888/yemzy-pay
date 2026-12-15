-- The ensure_rls event trigger executes this helper internally.
-- It is not an RPC endpoint and must not be callable by API roles.
REVOKE ALL ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated, service_role;
