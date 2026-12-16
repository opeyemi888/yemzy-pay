-- Add the second founder-controlled account to Development-only developer access.
-- Production is not modified by this migration.
CREATE OR REPLACE FUNCTION public.yemzy_maintenance_guard()
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, auth
AS $function$
DECLARE
  request_role text := COALESCE(auth.jwt() ->> 'role', '');
  request_email text := lower(COALESCE(auth.jwt() ->> 'email', ''));
BEGIN
  IF request_role = 'service_role' THEN
    RETURN;
  END IF;

  IF request_role = 'authenticated'
     AND request_email IN (
       'opeyemirufai884@gmail.com',
       'rufaimuhammed234@gmail.com'
     ) THEN
    RETURN;
  END IF;

  RAISE SQLSTATE 'PGRST'
    USING
      MESSAGE = json_build_object(
        'code', 'YEMZY_MAINTENANCE',
        'message', 'YEMZY PAY is under maintenance. Please check back later.'
      )::text,
      DETAIL = json_build_object('status', 503)::text;
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_dev_payroll_preview(p_business_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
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
        and lower(u.email) in (
          'opeyemirufai884@gmail.com',
          'rufaimuhammed234@gmail.com'
        )
        and u.email_confirmed_at is not null
    );
$function$;

NOTIFY pgrst, 'reload config';
