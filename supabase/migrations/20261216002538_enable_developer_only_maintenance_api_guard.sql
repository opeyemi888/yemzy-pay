CREATE OR REPLACE FUNCTION public.yemzy_maintenance_guard()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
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
     AND request_email = 'opeyemirufai884@gmail.com' THEN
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

REVOKE ALL ON FUNCTION public.yemzy_maintenance_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.yemzy_maintenance_guard()
  TO anon, authenticated, service_role;

ALTER ROLE authenticator
  SET pgrst.db_pre_request = 'public.yemzy_maintenance_guard';

NOTIFY pgrst, 'reload config';
