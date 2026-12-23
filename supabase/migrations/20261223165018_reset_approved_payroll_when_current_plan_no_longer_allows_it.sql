create or replace function private.revalidate_payroll_run_entitlement(
  p_business_id uuid,
  p_payroll_run_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid := auth.uid();
  v_run private.payroll_runs%rowtype;
  v_item_count bigint;
  v_ineligible_count bigint;
  v_limit bigint;
  v_draft_mode text;
  v_entitlement record;
  v_invalid boolean := false;
  v_reason text;
begin
  select * into v_run
  from private.payroll_runs
  where business_id=p_business_id and id=p_payroll_run_id
  for update;
  if not found then raise exception 'Payroll draft not found' using errcode='P0002'; end if;

  select count(*) into v_item_count
  from private.payroll_items i
  where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id;
  if v_item_count<1 then raise exception 'A payroll draft must contain at least one employee' using errcode='22023'; end if;

  select * into v_entitlement
  from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  if not found then raise exception 'Current payroll entitlement could not be verified' using errcode='55000'; end if;

  v_draft_mode := coalesce(v_entitlement.config->>'draft_mode','');
  v_limit := nullif(v_entitlement.config->>'payroll_run_employee_limit','')::bigint;
  if v_limit is null then
    select limit_value into v_limit
    from private.resolve_business_entitlement(p_business_id,'workforce.employee_limit');
  end if;

  if v_limit is not null and v_item_count>v_limit then
    v_invalid := true;
    v_reason := format('Payroll contains %s employees; current plan limit is %s.',v_item_count,v_limit);
  elsif v_draft_mode='per_employee' and v_item_count>1 then
    v_invalid := true;
    v_reason := 'Current plan requires individual payroll drafts.';
  else
    select count(*) into v_ineligible_count
    from private.payroll_items i
    left join public.employees e on e.id=i.employee_id and e.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
      and (e.id is null or e.archived_at is not null or e.status<>'active');
    if v_ineligible_count>0 then
      v_invalid := true;
      v_reason := format('Payroll contains %s employee(s) who are now inactive or archived.',v_ineligible_count);
    end if;
  end if;

  if not v_invalid then return true; end if;

  if v_run.status in ('pending_approval','approved') then
    update public.payroll_run_approval_steps
    set status='skipped',decided_by=v_actor,decided_at=now(),
        decision_note='Approval reset because the payroll no longer fits the current plan.'
    where business_id=p_business_id and payroll_run_id=p_payroll_run_id
      and status in ('pending','approved');

    update private.payroll_runs
    set status='draft',submitted_at=null,reviewed_at=null,reviewed_by=null,
        review_note='Plan entitlement changed. Review the employee selection and submit again.',
        approval_workflow_id_snapshot=null,updated_by=v_actor,updated_at=now()
    where business_id=p_business_id and id=p_payroll_run_id;

    insert into private.payroll_audit_log(
      business_id,payroll_run_id,actor_user_id,action,reason,after_data
    ) values (
      p_business_id,p_payroll_run_id,v_actor,'entitlement_revalidation_reset',v_reason,
      jsonb_build_object('previous_status',v_run.status,'item_count',v_item_count,
        'current_employee_limit',v_limit,'current_draft_mode',v_draft_mode)
    );
  end if;

  return false;
end;
$function$;

revoke all on function private.revalidate_payroll_run_entitlement(uuid,uuid) from public, anon, authenticated;

alter table private.payroll_audit_log
  drop constraint if exists payroll_audit_log_action_check;
alter table private.payroll_audit_log
  add constraint payroll_audit_log_action_check
  check (action = any(array[
    'created','item_updated','submitted','approved','rejected',
    'released_for_payment','payment_recorded','payment_failed','cancelled',
    'employee_excluded_from_draft','entitlement_revalidation_reset'
  ]::text[]));

do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.notify_payroll_audit_event()'::regprocedure) into v_def;
  v_old := 'when ''cancelled'' then v_title:=''Payroll draft cancelled''; v_body:=''A payroll draft was cancelled.'';';
  v_new := v_old || ' when ''entitlement_revalidation_reset'' then v_title:=''Payroll draft needs review''; v_body:=''The current plan no longer supports this payroll draft. Review the employee selection and submit it again.'';';
  if position(v_old in v_def)=0 then raise exception 'Payroll audit notification case point not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.submit_payroll_for_approval(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'perform private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id);';
  v_new := 'if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); end if;';
  if position(v_old in v_def)=0 then raise exception 'Payroll submit entitlement assertion not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.confirm_payroll_for_release(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'PERFORM private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id);';
  v_new := 'IF NOT private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) THEN RETURN jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); END IF;';
  if position(v_old in v_def)=0 then raise exception 'Payroll confirmation entitlement assertion not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
  v_old := 'if p_decision=''approve'' then perform private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id); end if;';
  v_new := 'if p_decision=''approve'' and not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); end if;';
  if position(v_old in v_def)=0 then raise exception 'Payroll review entitlement assertion not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.release_payroll_for_payment(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'perform private.assert_payroll_run_entitlement(p_business_id,p_payroll_run_id);';
  v_new := 'if not private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) then return jsonb_build_object(''payroll_run_id'',p_payroll_run_id,''status'',''draft'',''message'',''Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.''); end if;';
  if position(v_old in v_def)=0 then raise exception 'Payroll release entitlement assertion not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;
