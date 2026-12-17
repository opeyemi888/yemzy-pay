-- Add a simple owner-confirmation path for Free and Starter; approval workflows remain a paid feature.
CREATE OR REPLACE FUNCTION public.review_payroll(p_business_id uuid, p_payroll_run_id uuid, p_decision text, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_run private.payroll_runs%rowtype; v_step public.payroll_run_approval_steps%rowtype;
 v_stage public.business_payroll_approval_stages%rowtype; v_approval_count integer; v_next integer; v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'payroll.approval_workflows',1);
 if p_decision is null or p_decision not in ('approve','reject') then raise exception 'Decision must be approve or reject' using errcode='22023'; end if;
 if p_decision='reject' and char_length(btrim(coalesce(p_reason,'')))<10 then raise exception 'Please provide a rejection reason of at least 10 characters' using errcode='22023'; end if;
 if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then raise exception 'Business verification is required before reviewing payroll' using errcode='42501'; end if;
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'pending_approval' or v_run.is_sandbox then raise exception 'This payroll is not awaiting a live review' using errcode='55000'; end if;
 select * into v_step from public.payroll_run_approval_steps where business_id=p_business_id and payroll_run_id=p_payroll_run_id and status='pending' order by stage_order limit 1 for update;
 if not found then raise exception 'No pending approval stage exists for this payroll' using errcode='55000'; end if;
 if v_step.assigned_user_id is not null and v_step.assigned_user_id<>v_user then raise exception 'This approval stage is assigned to another user' using errcode='42501'; end if;
 if v_step.stage_id is not null then
  select * into v_stage from public.business_payroll_approval_stages where id=v_step.stage_id;
  if v_stage.approver_user_id is not null and v_stage.approver_user_id<>v_user then raise exception 'You are not the assigned approver for this stage' using errcode='42501'; end if;
  if v_stage.approver_role_id is not null and not exists(
   select 1 from public.business_member_role_assignments a
   join public.access_role_permissions rp on rp.role_id=a.role_id and rp.permission_key='payroll.approve'
   where a.business_id=p_business_id and a.user_id=v_user and a.role_id=v_stage.approver_role_id
  ) then raise exception 'You do not hold the payroll.approve role assigned to this stage' using errcode='42501'; end if;
 end if;
 if v_run.created_by=v_user and not v_run.approval_allow_self_approval_snapshot then raise exception 'The payroll preparer cannot approve their own payroll under this workflow' using errcode='42501'; end if;
 insert into public.payroll_run_approval_decisions(business_id,payroll_run_id,approval_step_id,approver_user_id,decision,reason)
 values(p_business_id,p_payroll_run_id,v_step.id,v_user,p_decision,nullif(btrim(p_reason),''));
 if p_decision='reject' then
  update public.payroll_run_approval_steps set status='rejected',decided_by=v_user,decided_at=now(),decision_note=nullif(btrim(p_reason),'') where id=v_step.id;
  update private.payroll_runs set status='rejected',reviewed_at=now(),reviewed_by=v_user,review_note=btrim(p_reason),updated_by=v_user,updated_at=now() where id=p_payroll_run_id and business_id=p_business_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,reason,after_data)
  values(p_business_id,p_payroll_run_id,v_user,'rejected',btrim(p_reason),jsonb_build_object('approval_step_id',v_step.id,'stage_order',v_step.stage_order));
  return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','rejected','stage_order',v_step.stage_order);
 end if;
 select count(*) into v_approval_count from public.payroll_run_approval_decisions where approval_step_id=v_step.id and decision='approve';
 if v_approval_count>=v_step.required_approvals then
  update public.payroll_run_approval_steps set status='approved',decided_by=v_user,decided_at=now() where id=v_step.id;
  select min(stage_order) into v_next from public.payroll_run_approval_steps where business_id=p_business_id and payroll_run_id=p_payroll_run_id and status='pending';
  if v_next is null then
   update private.payroll_runs set status='approved',reviewed_at=now(),reviewed_by=v_user,review_note=null,updated_by=v_user,updated_at=now() where id=p_payroll_run_id and business_id=p_business_id;
   v_status:='approved';
  else v_status:='pending_approval'; end if;
 else v_status:='pending_approval'; end if;
 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'approved',jsonb_build_object('approval_step_id',v_step.id,'stage_order',v_step.stage_order,'approval_count',v_approval_count,'required_approvals',v_step.required_approvals,'status',v_status));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status',v_status,'stage_order',v_step.stage_order,'approval_count',v_approval_count,'required_approvals',v_step.required_approvals);
end;
$function$;
CREATE OR REPLACE FUNCTION public.confirm_payroll_for_release(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid();
 v_run private.payroll_runs%rowtype;
 v_approval_enabled boolean;
 v_item_count integer;
BEGIN
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Only the business owner can confirm this payroll for release' USING errcode='42501'; END IF;
 SELECT coalesce(is_enabled,false) INTO v_approval_enabled
 FROM private.resolve_business_entitlement(p_business_id,'payroll.approval_workflows');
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
