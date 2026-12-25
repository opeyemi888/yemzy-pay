-- RLS policies call this helper for scoped business, team and employee access.
-- Allow authenticated sessions to execute the helper while keeping anon denied.
GRANT EXECUTE ON FUNCTION private.user_has_business_permission(uuid, uuid, text, uuid, uuid) TO authenticated;
