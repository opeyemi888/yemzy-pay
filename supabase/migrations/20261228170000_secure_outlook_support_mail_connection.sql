-- Secure Microsoft Graph support-mail connection.
CREATE TABLE IF NOT EXISTS private.support_mail_oauth_connection (
  id boolean PRIMARY KEY DEFAULT true CHECK (id),
  vault_secret_id uuid NOT NULL,
  mailbox_email text NOT NULL CHECK (lower(mailbox_email)='yemzycare@outlook.com'),
  connected_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON private.support_mail_oauth_connection FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.store_support_mail_refresh_token(
  p_refresh_token text,
  p_mailbox_email text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_secret_id uuid; v_old_secret_id uuid;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required' USING errcode='42501'; END IF;
  IF p_refresh_token IS NULL OR length(p_refresh_token)<20
     OR lower(coalesce(p_mailbox_email,'')) <> 'yemzycare@outlook.com' THEN
    RAISE EXCEPTION 'Invalid support mailbox credentials' USING errcode='22023';
  END IF;
  SELECT vault_secret_id INTO v_old_secret_id FROM private.support_mail_oauth_connection WHERE id=true;
  IF v_old_secret_id IS NULL THEN
    v_secret_id := vault.create_secret(p_refresh_token,'yemzy_pay_support_mail_refresh_token','OAuth refresh token for yemzycare@outlook.com',NULL);
  ELSE
    PERFORM vault.update_secret(v_old_secret_id,p_refresh_token,'yemzy_pay_support_mail_refresh_token','OAuth refresh token for yemzycare@outlook.com',NULL);
    v_secret_id := v_old_secret_id;
  END IF;
  INSERT INTO private.support_mail_oauth_connection(id,vault_secret_id,mailbox_email,connected_at,updated_at)
  VALUES(true,v_secret_id,'yemzycare@outlook.com',now(),now())
  ON CONFLICT(id) DO UPDATE SET vault_secret_id=excluded.vault_secret_id,
    mailbox_email=excluded.mailbox_email,connected_at=now(),updated_at=now();
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_support_mail_refresh_token()
RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_token text;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required' USING errcode='42501'; END IF;
  SELECT d.decrypted_secret INTO v_token
  FROM private.support_mail_oauth_connection c
  JOIN vault.decrypted_secrets d ON d.id=c.vault_secret_id
  WHERE c.id=true AND c.mailbox_email='yemzycare@outlook.com';
  RETURN v_token;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_support_mail_connection_status()
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v jsonb;
BEGIN
  IF auth.role() <> 'service_role' THEN RAISE EXCEPTION 'Service role required' USING errcode='42501'; END IF;
  SELECT jsonb_build_object('connected',true,'mailbox_email',mailbox_email,'connected_at',connected_at)
  INTO v FROM private.support_mail_oauth_connection WHERE id=true;
  RETURN coalesce(v,jsonb_build_object('connected',false,'mailbox_email','yemzycare@outlook.com'));
END;
$function$;

REVOKE ALL ON FUNCTION public.store_support_mail_refresh_token(text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.store_support_mail_refresh_token(text,text) TO service_role;
REVOKE ALL ON FUNCTION public.get_support_mail_refresh_token() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.get_support_mail_refresh_token() TO service_role;
REVOKE ALL ON FUNCTION public.get_support_mail_connection_status() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.get_support_mail_connection_status() TO service_role;
