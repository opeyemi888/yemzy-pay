-- Development-only payroll preview access.
-- Never apply this migration to Production.
CREATE OR REPLACE FUNCTION public.is_dev_payroll_preview(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  select
    auth.uid() is not null
    and p_business_id is not null
    and exists (
      select 1
      from auth.users as u
      join public.business_members as bm
        on bm.user_id = u.id
       and bm.business_id = p_business_id
       and bm.role = 'owner'
      where u.id = auth.uid()
        and lower(u.email) = 'opeyemirufai884@gmail.com'
        and u.email_confirmed_at is not null
    );
$function$;

COMMENT ON FUNCTION public.is_dev_payroll_preview(uuid) IS
'DEVELOPMENT-ONLY UI PREVIEW FLAG. Created only in yemzy-pay-development. Confirms the authenticated, email-confirmed developer owns the requested business. Does not verify the business, grant payroll execution, bypass payroll RPC/RLS rules, or authorise payments. Never migrate this function to Production.';

REVOKE ALL ON FUNCTION public.is_dev_payroll_preview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_dev_payroll_preview(uuid) TO authenticated;
