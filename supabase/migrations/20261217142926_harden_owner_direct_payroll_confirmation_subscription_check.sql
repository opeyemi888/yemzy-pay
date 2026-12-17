-- Require a resolved subscription entitlement before allowing direct owner confirmation.
CREATE OR REPLACE FUNCTION public.confirm_payroll_for_release(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid();
 v_run private.payroll_runs%rowtype;
 v_entitlement record;
 v_approval_enabled boolean;
 v_item_count integer;
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Only the business owner can confirm this payroll for release' USING errcode='42501'; END IF;
 SELECT * INTO v_entitlement FROM private.resolve_business_entitlement(p_business_id,'payroll.approval_workflows');
 IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000'; END IF;
 v_approval_enabled:=coalesce(v_entitlement.is_enabled,false);
 IF coalesce(v_approval_enabled,false) THEN
   RAISE EXCEPTION 'This plan requires the payroll approval workflow. Submit the draft for approval instead.' USING errcode='42501';
 END IF;
 SELECT * INTO v_run FROM private.payroll_runs
 WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
 IF NOT FOUND OR v_run.status<>'draft' OR v_run.is_sandbox THEN
   RAISE EXCEPTION 'Only a live draft payroll can be confirmed for release' USING errcode='55000';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.businesses WHERE id=p_business_id AND verification_status='verified') THEN
   RAISE EXCEPTION 'Business verification is required before confirming payroll for release' USING errcode='42501';
 END IF;
 SELECT count(*) INTO v_item_count FROM private.payroll_items
 WHERE business_id=p_business_id AND payroll_run_id=p_payroll_run_id;
 IF v_item_count<1 THEN RAISE EXCEPTION 'A payroll draft must contain at least one employee' USING errcode='22023'; END IF;
 UPDATE private.payroll_runs
 SET status='approved',submitted_at=now(),reviewed_at=now(),reviewed_by=v_user,
     review_note='Owner confirmed direct release for this subscription plan',
     approval_workflow_id_snapshot=NULL,approval_allow_self_approval_snapshot=true,
     updated_by=v_user,updated_at=now()
 WHERE id=p_payroll_run_id AND business_id=p_business_id;
 INSERT INTO private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 VALUES(p_business_id,p_payroll_run_id,v_user,'approved',
   jsonb_build_object('approval_mode','owner_direct_confirmation','owner_confirmed',true,'item_count',v_item_count));
 RETURN jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','approved',
   'message','Payroll confirmed by the business owner. You may now release it for manual payment recording.');
END;
$function$;
REVOKE ALL ON FUNCTION public.confirm_payroll_for_release(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.confirm_payroll_for_release(uuid,uuid) TO authenticated;
