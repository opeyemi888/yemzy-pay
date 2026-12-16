-- The maintenance pre-request check only reads JWT claims and raises an exception.
-- It does not need elevated privileges; run it with the caller's permissions.
ALTER FUNCTION public.yemzy_maintenance_guard() SECURITY INVOKER;
