ALTER TABLE private.business_payroll_approval_pins
  ADD COLUMN IF NOT EXISTS sensitive_actions_blocked_until timestamptz;

CREATE TABLE IF NOT EXISTS private.owner_pin_recovery_codes (
  business_id uuid PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  owner_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  code_hash text, expires_at timestamptz,
  failed_attempts smallint NOT NULL DEFAULT 0,
  send_count smallint NOT NULL DEFAULT 0,
  send_window_started_at timestamptz, last_sent_at timestamptz,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.owner_pin_recovery_codes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.owner_pin_recovery_codes FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS private.business_security_audit_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  actor_user_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  event text NOT NULL, metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE private.business_security_audit_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.business_security_audit_log FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_payroll_approval_pin_status(p_business_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_owner uuid; v_pin private.business_payroll_approval_pins%rowtype;
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 SELECT user_id INTO v_owner FROM public.business_members
  WHERE business_id=p_business_id AND role='owner' ORDER BY created_at LIMIT 1;
 IF v_owner IS NULL OR v_owner<>v_user THEN RAISE EXCEPTION 'Only the business owner can view Owner Security PIN settings' USING errcode='42501'; END IF;
 SELECT * INTO v_pin FROM private.business_payroll_approval_pins WHERE business_id=p_business_id AND owner_user_id=v_owner;
 RETURN jsonb_build_object('configured',FOUND,'sensitive_actions_blocked_until',v_pin.sensitive_actions_blocked_until);
END;
$function$;

CREATE OR REPLACE FUNCTION public.change_owner_security_pin(p_business_id uuid,p_current_pin text,p_new_pin text,p_confirm_pin text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_owner uuid; v_pin private.business_payroll_approval_pins%rowtype;
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 SELECT user_id INTO v_owner FROM public.business_members WHERE business_id=p_business_id AND role='owner' ORDER BY created_at LIMIT 1;
 IF v_owner IS NULL OR v_owner<>v_user THEN RAISE EXCEPTION 'Only the business owner can change the Owner Security PIN' USING errcode='42501'; END IF;
 IF p_new_pin IS NULL OR p_confirm_pin IS NULL OR p_new_pin !~ '^[0-9]{6}$' OR p_new_pin<>p_confirm_pin
   OR p_new_pin IN ('000000','111111','123456','654321','121212','112233') THEN
   RAISE EXCEPTION 'Choose and confirm a valid, non-obvious six-digit PIN' USING errcode='22023';
 END IF;
 SELECT * INTO v_pin FROM private.business_payroll_approval_pins WHERE business_id=p_business_id AND owner_user_id=v_owner FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','pin_setup_required'); END IF;
 IF v_pin.locked_until IS NOT NULL AND v_pin.locked_until>now() THEN RETURN jsonb_build_object('status','pin_locked','locked_until',v_pin.locked_until); END IF;
 IF p_current_pin IS NULL OR p_current_pin !~ '^[0-9]{6}$' OR extensions.crypt(p_current_pin,v_pin.pin_hash)<>v_pin.pin_hash THEN
  UPDATE private.business_payroll_approval_pins SET failed_attempts=least(failed_attempts+1,5),
   locked_until=CASE WHEN failed_attempts+1>=5 THEN now()+interval '15 minutes' ELSE locked_until END,updated_at=now()
   WHERE business_id=p_business_id AND owner_user_id=v_owner;
  RETURN jsonb_build_object('status','pin_invalid','message','The current PIN is incorrect.');
 END IF;
 UPDATE private.business_payroll_approval_pins SET pin_hash=extensions.crypt(p_new_pin,extensions.gen_salt('bf',12)),
  failed_attempts=0,locked_until=NULL,updated_at=now() WHERE business_id=p_business_id AND owner_user_id=v_owner;
 INSERT INTO private.business_security_audit_log(business_id,actor_user_id,event,metadata)
  VALUES(p_business_id,v_user,'owner_security_pin_changed',jsonb_build_object('method','current_pin'));
 RETURN jsonb_build_object('status','updated','message','Owner Security PIN updated.');
END;
$function$;

CREATE OR REPLACE FUNCTION public.begin_owner_pin_recovery(p_business_id uuid,p_code text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_owner uuid; v_email text; v_confirmed timestamptz; v_recovery private.owner_pin_recovery_codes%rowtype;
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF p_code IS NULL OR p_code !~ '^[0-9]{6}$' THEN RAISE EXCEPTION 'Invalid recovery request' USING errcode='22023'; END IF;
 SELECT user_id INTO v_owner FROM public.business_members WHERE business_id=p_business_id AND role='owner' ORDER BY created_at LIMIT 1;
 IF v_owner IS NULL OR v_owner<>v_user THEN RAISE EXCEPTION 'Only the business owner can recover this PIN' USING errcode='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM private.business_payroll_approval_pins WHERE business_id=p_business_id AND owner_user_id=v_user)
  THEN RETURN jsonb_build_object('status','pin_setup_required'); END IF;
 SELECT email,email_confirmed_at INTO v_email,v_confirmed FROM auth.users WHERE id=v_user;
 IF v_email IS NULL OR v_confirmed IS NULL THEN RAISE EXCEPTION 'A verified account email is required for PIN recovery' USING errcode='42501'; END IF;
 SELECT * INTO v_recovery FROM private.owner_pin_recovery_codes WHERE business_id=p_business_id FOR UPDATE;
 IF FOUND THEN
  IF v_recovery.last_sent_at IS NOT NULL AND v_recovery.last_sent_at>now()-interval '60 seconds'
   THEN RETURN jsonb_build_object('status','cooldown','retry_after_seconds',greatest(1,ceil(extract(epoch from (v_recovery.last_sent_at+interval '60 seconds'-now())))::int)); END IF;
  IF v_recovery.send_window_started_at IS NOT NULL AND v_recovery.send_window_started_at>now()-interval '1 hour' AND v_recovery.send_count>=3
   THEN RETURN jsonb_build_object('status','rate_limited','message','Too many recovery emails. Try again later.'); END IF;
  UPDATE private.owner_pin_recovery_codes SET owner_user_id=v_user,code_hash=extensions.crypt(p_code,extensions.gen_salt('bf',10)),
   expires_at=now()+interval '10 minutes',failed_attempts=0,
   send_count=CASE WHEN send_window_started_at IS NULL OR send_window_started_at<=now()-interval '1 hour' THEN 1 ELSE send_count+1 END,
   send_window_started_at=CASE WHEN send_window_started_at IS NULL OR send_window_started_at<=now()-interval '1 hour' THEN now() ELSE send_window_started_at END,
   last_sent_at=now(),updated_at=now() WHERE business_id=p_business_id;
 ELSE
  INSERT INTO private.owner_pin_recovery_codes(business_id,owner_user_id,code_hash,expires_at,send_count,send_window_started_at,last_sent_at)
   VALUES(p_business_id,v_user,extensions.crypt(p_code,extensions.gen_salt('bf',10)),now()+interval '10 minutes',1,now(),now());
 END IF;
 RETURN jsonb_build_object('status','sent','email',v_email,'expires_in_seconds',600);
END;
$function$;

CREATE OR REPLACE FUNCTION public.cancel_owner_pin_recovery(p_business_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_user uuid:=auth.uid();
BEGIN
 IF v_user IS NULL OR NOT EXISTS(SELECT 1 FROM public.business_members WHERE business_id=p_business_id AND user_id=v_user AND role='owner')
  THEN RAISE EXCEPTION 'Only the business owner can cancel PIN recovery' USING errcode='42501'; END IF;
 UPDATE private.owner_pin_recovery_codes SET code_hash=NULL,expires_at=NULL,updated_at=now() WHERE business_id=p_business_id AND owner_user_id=v_user;
 RETURN jsonb_build_object('cancelled',true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.complete_owner_pin_recovery(p_business_id uuid,p_code text,p_new_pin text,p_confirm_pin text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_user uuid:=auth.uid(); v_owner uuid; v_recovery private.owner_pin_recovery_codes%rowtype;
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 SELECT user_id INTO v_owner FROM public.business_members WHERE business_id=p_business_id AND role='owner' ORDER BY created_at LIMIT 1;
 IF v_owner IS NULL OR v_owner<>v_user THEN RAISE EXCEPTION 'Only the business owner can recover this PIN' USING errcode='42501'; END IF;
 IF p_new_pin IS NULL OR p_confirm_pin IS NULL OR p_new_pin !~ '^[0-9]{6}$' OR p_new_pin<>p_confirm_pin
  OR p_new_pin IN ('000000','111111','123456','654321','121212','112233')
  THEN RAISE EXCEPTION 'Choose and confirm a valid, non-obvious six-digit PIN' USING errcode='22023'; END IF;
 SELECT * INTO v_recovery FROM private.owner_pin_recovery_codes WHERE business_id=p_business_id AND owner_user_id=v_user FOR UPDATE;
 IF NOT FOUND OR v_recovery.code_hash IS NULL OR v_recovery.expires_at IS NULL OR v_recovery.expires_at<=now()
  THEN RETURN jsonb_build_object('status','code_expired','message','This recovery code has expired. Request a new one.'); END IF;
 IF v_recovery.failed_attempts>=5 THEN RETURN jsonb_build_object('status','attempts_exceeded','message','Too many incorrect codes. Request a new recovery code later.'); END IF;
 IF p_code IS NULL OR p_code !~ '^[0-9]{6}$' OR extensions.crypt(p_code,v_recovery.code_hash)<>v_recovery.code_hash THEN
  UPDATE private.owner_pin_recovery_codes SET failed_attempts=least(failed_attempts+1,5),updated_at=now() WHERE business_id=p_business_id;
  INSERT INTO private.business_security_audit_log(business_id,actor_user_id,event,metadata) VALUES(p_business_id,v_user,'owner_security_pin_recovery_failed','{}'::jsonb);
  RETURN jsonb_build_object('status','code_invalid','message','The recovery code is incorrect.');
 END IF;
 UPDATE private.business_payroll_approval_pins SET pin_hash=extensions.crypt(p_new_pin,extensions.gen_salt('bf',12)),
  failed_attempts=0,locked_until=NULL,sensitive_actions_blocked_until=now()+interval '30 minutes',updated_at=now()
  WHERE business_id=p_business_id AND owner_user_id=v_user;
 IF NOT FOUND THEN RAISE EXCEPTION 'Owner Security PIN is not configured for this business' USING errcode='55000'; END IF;
 UPDATE private.owner_pin_recovery_codes SET code_hash=NULL,expires_at=NULL,failed_attempts=0,updated_at=now() WHERE business_id=p_business_id;
 INSERT INTO private.business_security_audit_log(business_id,actor_user_id,event,metadata)
  VALUES(p_business_id,v_user,'owner_security_pin_recovered',jsonb_build_object('sensitive_action_hold_minutes',30));
 RETURN jsonb_build_object('status','reset','sensitive_actions_blocked_until',now()+interval '30 minutes',
  'message','PIN reset successfully. Sensitive actions are temporarily locked for 30 minutes.');
END;
$function$;

CREATE OR REPLACE FUNCTION private.assert_owner_sensitive_actions_available(p_business_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_blocked_until timestamptz;
BEGIN
 SELECT sensitive_actions_blocked_until INTO v_blocked_until FROM private.business_payroll_approval_pins
  WHERE business_id=p_business_id AND owner_user_id=auth.uid();
 IF v_blocked_until IS NOT NULL AND v_blocked_until>now() THEN
  RAISE EXCEPTION 'Sensitive actions are temporarily locked after Owner Security PIN recovery. Try again after %.',
   to_char(v_blocked_until AT TIME ZONE 'Africa/Lagos','DD Mon YYYY HH24:MI') USING errcode='42501';
 END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION private.enforce_owner_pin_recovery_hold_on_payroll_approval()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE v_blocked_until timestamptz;
BEGIN
 IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status='approved' THEN
  SELECT sensitive_actions_blocked_until INTO v_blocked_until FROM private.business_payroll_approval_pins
   WHERE business_id=NEW.business_id AND owner_user_id=auth.uid();
  IF v_blocked_until IS NOT NULL AND v_blocked_until>now() THEN
   RAISE EXCEPTION 'Payroll approval is temporarily locked after Owner Security PIN recovery. Try again after %.',
    to_char(v_blocked_until AT TIME ZONE 'Africa/Lagos','DD Mon YYYY HH24:MI') USING errcode='42501';
  END IF;
 END IF;
 RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_owner_pin_recovery_hold_payroll ON private.payroll_runs;
CREATE TRIGGER trg_owner_pin_recovery_hold_payroll BEFORE UPDATE OF status ON private.payroll_runs
 FOR EACH ROW EXECUTE FUNCTION private.enforce_owner_pin_recovery_hold_on_payroll_approval();

REVOKE ALL ON FUNCTION public.change_owner_security_pin(uuid,text,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.begin_owner_pin_recovery(uuid,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.cancel_owner_pin_recovery(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.complete_owner_pin_recovery(uuid,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.change_owner_security_pin(uuid,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.begin_owner_pin_recovery(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_owner_pin_recovery(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.complete_owner_pin_recovery(uuid,text,text,text) TO authenticated;
