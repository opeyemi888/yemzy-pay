CREATE TABLE private.payroll_idempotency_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
 payroll_run_id uuid NOT NULL,
 idempotency_key text NOT NULL CHECK (char_length(btrim(idempotency_key)) BETWEEN 12 AND 200),
 request_kind text NOT NULL CHECK (request_kind = ANY (ARRAY['create_individual','create_scheduled','create_combined','owner_approval','direct_owner_approval'])),
 request_hash text NOT NULL CHECK (char_length(request_hash)=64),
 result_payload jsonb NOT NULL,
 created_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE (business_id,idempotency_key),
 FOREIGN KEY (business_id,payroll_run_id) REFERENCES private.payroll_runs(business_id,id) ON DELETE RESTRICT
);
CREATE INDEX payroll_idempotency_requests_run_idx ON private.payroll_idempotency_requests(business_id,payroll_run_id,created_at DESC);
ALTER TABLE private.payroll_idempotency_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.payroll_idempotency_requests FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER payroll_idempotency_requests_immutable BEFORE UPDATE OR DELETE ON private.payroll_idempotency_requests
 FOR EACH ROW EXECUTE FUNCTION private.reject_payroll_ledger_mutation();

CREATE OR REPLACE FUNCTION public.confirm_payroll_for_release_idempotent(p_business_id uuid, p_payroll_run_id uuid, p_pin text, p_expected_version bigint, p_expected_total_kobo bigint, p_idempotency_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_hash text; v_run private.payroll_runs%rowtype;
 v_existing private.payroll_idempotency_requests%rowtype; v_result jsonb;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Only the business owner can confirm this payroll for release' USING errcode='42501'; END IF;
 IF p_idempotency_key IS NULL OR char_length(btrim(p_idempotency_key)) NOT BETWEEN 12 AND 200 THEN
  RAISE EXCEPTION 'A valid payroll approval request key is required' USING errcode='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text,0));
 SELECT * INTO v_run FROM private.payroll_runs WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payroll record not found' USING errcode='P0002'; END IF;
 v_hash:=encode(extensions.digest(convert_to(jsonb_build_object(
  'kind','direct_owner_approval','payroll_run_id',p_payroll_run_id,
  'expected_version',p_expected_version,'expected_total_kobo',p_expected_total_kobo
 )::text,'UTF8'),'sha256'),'hex');
 SELECT * INTO v_existing FROM private.payroll_idempotency_requests
 WHERE business_id=p_business_id AND idempotency_key=p_idempotency_key FOR UPDATE;
 IF FOUND THEN
  IF v_existing.request_kind<>'direct_owner_approval' OR v_existing.payroll_run_id<>p_payroll_run_id OR v_existing.request_hash<>v_hash THEN
   RAISE EXCEPTION 'This approval request key was already used for different payroll details' USING errcode='22023';
  END IF;
  RETURN v_existing.result_payload;
 END IF;
 v_result:=public.confirm_payroll_for_release(p_business_id,p_payroll_run_id,p_pin,p_expected_version,p_expected_total_kobo);
 IF v_result->>'status'='approved' THEN
  INSERT INTO private.payroll_idempotency_requests(business_id,payroll_run_id,idempotency_key,request_kind,request_hash,result_payload,created_by)
  VALUES(p_business_id,p_payroll_run_id,p_idempotency_key,'direct_owner_approval',v_hash,v_result,v_user);
 END IF;
 RETURN v_result;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.create_payroll_draft_idempotent(p_business_id uuid, p_period_start date, p_period_end date, p_pay_frequency text, p_custom_interval_value integer, p_custom_interval_unit text, p_employee_ids uuid[], p_idempotency_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_hash text; v_run_id uuid;
 v_existing private.payroll_idempotency_requests%rowtype;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null)
  OR NOT private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) THEN
  RAISE EXCEPTION 'Payroll preparation and salary-view permissions are required' USING errcode='42501';
 END IF;
 IF p_idempotency_key IS NULL OR char_length(btrim(p_idempotency_key)) NOT BETWEEN 12 AND 200 THEN
  RAISE EXCEPTION 'A valid payroll creation request key is required' USING errcode='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text,0));
 v_hash:=encode(extensions.digest(convert_to(jsonb_build_object(
  'kind','create_individual','period_start',p_period_start,'period_end',p_period_end,
  'pay_frequency',p_pay_frequency,'custom_interval_value',p_custom_interval_value,
  'custom_interval_unit',p_custom_interval_unit,
  'employee_ids',(SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM unnest(coalesce(p_employee_ids,'{}'::uuid[])) x)
 )::text,'UTF8'),'sha256'),'hex');
 SELECT * INTO v_existing FROM private.payroll_idempotency_requests
 WHERE business_id=p_business_id AND idempotency_key=p_idempotency_key FOR UPDATE;
 IF FOUND THEN
  IF v_existing.request_kind<>'create_individual' OR v_existing.request_hash<>v_hash THEN
   RAISE EXCEPTION 'This payroll request key was already used for different details. Reload the payroll page before starting a new request.' USING errcode='22023';
  END IF;
  RETURN (v_existing.result_payload->>'payroll_run_id')::uuid;
 END IF;
 v_run_id:=public.create_payroll_draft(p_business_id,p_period_start,p_period_end,p_pay_frequency,
  p_custom_interval_value,p_custom_interval_unit,p_employee_ids);
 INSERT INTO private.payroll_idempotency_requests(business_id,payroll_run_id,idempotency_key,request_kind,request_hash,result_payload,created_by)
 VALUES(p_business_id,v_run_id,p_idempotency_key,'create_individual',v_hash,jsonb_build_object('payroll_run_id',v_run_id),v_user);
 RETURN v_run_id;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.create_scheduled_payroll_draft_idempotent(p_business_id uuid, p_period_start date, p_period_end date, p_pay_frequency text, p_custom_interval_value integer, p_custom_interval_unit text, p_employee_ids uuid[], p_idempotency_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_hash text; v_run_id uuid;
 v_existing private.payroll_idempotency_requests%rowtype;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null)
  OR NOT private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) THEN
  RAISE EXCEPTION 'Payroll preparation and salary-view permissions are required' USING errcode='42501';
 END IF;
 IF p_idempotency_key IS NULL OR char_length(btrim(p_idempotency_key)) NOT BETWEEN 12 AND 200 THEN
  RAISE EXCEPTION 'A valid payroll creation request key is required' USING errcode='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text,0));
 v_hash:=encode(extensions.digest(convert_to(jsonb_build_object(
  'kind','create_scheduled','period_start',p_period_start,'period_end',p_period_end,
  'pay_frequency',p_pay_frequency,'custom_interval_value',p_custom_interval_value,
  'custom_interval_unit',p_custom_interval_unit,
  'employee_ids',(SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM unnest(coalesce(p_employee_ids,'{}'::uuid[])) x)
 )::text,'UTF8'),'sha256'),'hex');
 SELECT * INTO v_existing FROM private.payroll_idempotency_requests
 WHERE business_id=p_business_id AND idempotency_key=p_idempotency_key FOR UPDATE;
 IF FOUND THEN
  IF v_existing.request_kind<>'create_scheduled' OR v_existing.request_hash<>v_hash THEN
   RAISE EXCEPTION 'This payroll request key was already used for different details. Reload the payroll page before starting a new request.' USING errcode='22023';
  END IF;
  RETURN (v_existing.result_payload->>'payroll_run_id')::uuid;
 END IF;
 v_run_id:=public.create_scheduled_payroll_draft(p_business_id,p_period_start,p_period_end,p_pay_frequency,
  p_custom_interval_value,p_custom_interval_unit,p_employee_ids);
 INSERT INTO private.payroll_idempotency_requests(business_id,payroll_run_id,idempotency_key,request_kind,request_hash,result_payload,created_by)
 VALUES(p_business_id,v_run_id,p_idempotency_key,'create_scheduled',v_hash,jsonb_build_object('payroll_run_id',v_run_id),v_user);
 RETURN v_run_id;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.create_unified_payroll_draft_with_selection_idempotent(p_business_id uuid, p_window_start date, p_window_end date, p_employee_ids uuid[], p_excluded_employee_ids uuid[], p_exclusion_reason text, p_item_adjustments jsonb, p_idempotency_key text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_hash text; v_run_id uuid;
 v_existing private.payroll_idempotency_requests%rowtype;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null)
  OR NOT private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) THEN
  RAISE EXCEPTION 'Payroll preparation and salary-view permissions are required' USING errcode='42501';
 END IF;
 IF p_idempotency_key IS NULL OR char_length(btrim(p_idempotency_key)) NOT BETWEEN 12 AND 200 THEN
  RAISE EXCEPTION 'A valid payroll creation request key is required' USING errcode='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text,0));
 v_hash:=encode(extensions.digest(convert_to(jsonb_build_object(
  'kind','create_combined','period_start',p_window_start,'period_end',p_window_end,
  'employee_ids',(SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM unnest(coalesce(p_employee_ids,'{}'::uuid[])) x),
  'excluded_employee_ids',(SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM unnest(coalesce(p_excluded_employee_ids,'{}'::uuid[])) x),
  'exclusion_reason',nullif(btrim(p_exclusion_reason),''),
  'item_adjustments',coalesce(p_item_adjustments,'{}'::jsonb)
 )::text,'UTF8'),'sha256'),'hex');
 SELECT * INTO v_existing FROM private.payroll_idempotency_requests
 WHERE business_id=p_business_id AND idempotency_key=p_idempotency_key FOR UPDATE;
 IF FOUND THEN
  IF v_existing.request_kind<>'create_combined' OR v_existing.request_hash<>v_hash THEN
   RAISE EXCEPTION 'This payroll request key was already used for different details. Reload the payroll page before starting a new request.' USING errcode='22023';
  END IF;
  RETURN (v_existing.result_payload->>'payroll_run_id')::uuid;
 END IF;
 v_run_id:=public.create_unified_payroll_draft_with_selection(
  p_business_id,p_window_start,p_window_end,p_employee_ids,p_excluded_employee_ids,
  p_exclusion_reason,coalesce(p_item_adjustments,'{}'::jsonb)
 );
 INSERT INTO private.payroll_idempotency_requests(business_id,payroll_run_id,idempotency_key,request_kind,request_hash,result_payload,created_by)
 VALUES(p_business_id,v_run_id,p_idempotency_key,'create_combined',v_hash,jsonb_build_object('payroll_run_id',v_run_id),v_user);
 RETURN v_run_id;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.review_payroll_idempotent(p_business_id uuid, p_payroll_run_id uuid, p_decision text, p_reason text, p_pin text, p_idempotency_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_hash text; v_run private.payroll_runs%rowtype;
 v_existing private.payroll_idempotency_requests%rowtype; v_result jsonb;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Only the business owner can approve or reject payroll' USING errcode='42501'; END IF;
 IF p_idempotency_key IS NULL OR char_length(btrim(p_idempotency_key)) NOT BETWEEN 12 AND 200 THEN
  RAISE EXCEPTION 'A valid payroll approval request key is required' USING errcode='22023';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_business_id::text,0));
 SELECT * INTO v_run FROM private.payroll_runs WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Payroll record not found' USING errcode='P0002'; END IF;
 v_hash:=encode(extensions.digest(convert_to(jsonb_build_object(
  'kind','owner_approval','payroll_run_id',p_payroll_run_id,'decision',p_decision,
  'reason',nullif(btrim(p_reason),'')
 )::text,'UTF8'),'sha256'),'hex');
 SELECT * INTO v_existing FROM private.payroll_idempotency_requests
 WHERE business_id=p_business_id AND idempotency_key=p_idempotency_key FOR UPDATE;
 IF FOUND THEN
  IF v_existing.request_kind<>'owner_approval' OR v_existing.payroll_run_id<>p_payroll_run_id OR v_existing.request_hash<>v_hash THEN
   RAISE EXCEPTION 'This approval request key was already used for a different decision' USING errcode='22023';
  END IF;
  RETURN v_existing.result_payload;
 END IF;
 v_result:=public.review_payroll(p_business_id,p_payroll_run_id,p_decision,p_reason,p_pin);
 IF v_result->>'decision' IN ('approved','rejected') THEN
  INSERT INTO private.payroll_idempotency_requests(business_id,payroll_run_id,idempotency_key,request_kind,request_hash,result_payload,created_by)
  VALUES(p_business_id,p_payroll_run_id,p_idempotency_key,'owner_approval',v_hash,v_result,v_user);
 END IF;
 RETURN v_result;
END;
$function$
;

REVOKE ALL ON FUNCTION public.create_payroll_draft_idempotent(uuid,date,date,text,integer,text,uuid[],text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_scheduled_payroll_draft_idempotent(uuid,date,date,text,integer,text,uuid[],text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.create_unified_payroll_draft_with_selection_idempotent(uuid,date,date,uuid[],uuid[],text,jsonb,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.review_payroll_idempotent(uuid,uuid,text,text,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.confirm_payroll_for_release_idempotent(uuid,uuid,text,bigint,bigint,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.create_payroll_draft_idempotent(uuid,date,date,text,integer,text,uuid[],text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_scheduled_payroll_draft_idempotent(uuid,date,date,text,integer,text,uuid[],text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_unified_payroll_draft_with_selection_idempotent(uuid,date,date,uuid[],uuid[],text,jsonb,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.review_payroll_idempotent(uuid,uuid,text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_payroll_for_release_idempotent(uuid,uuid,text,bigint,bigint,text) TO authenticated;
