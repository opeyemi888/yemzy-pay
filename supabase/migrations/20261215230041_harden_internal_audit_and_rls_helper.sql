-- Internal event-trigger helper: never expose as a callable API function.
REVOKE ALL ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated, service_role;

-- Private audit records remain inaccessible to client roles; enable RLS as defense in depth.
ALTER TABLE private.bank_details_audit_log ENABLE ROW LEVEL SECURITY;
