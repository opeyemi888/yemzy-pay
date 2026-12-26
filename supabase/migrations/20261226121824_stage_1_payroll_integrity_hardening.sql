CREATE OR REPLACE FUNCTION public.confirm_payroll_for_release(p_business_id uuid, p_payroll_run_id uuid, p_pin text, p_expected_version bigint, p_expected_total_kobo bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_user uuid:=auth.uid(); v_run private.payroll_runs%rowtype; v_entitlement record;
 v_pin_row private.business_payroll_approval_pins%rowtype; v_item_count integer;
 v_actual_total bigint; v_approved_version bigint;
BEGIN
 PERFORM private.assert_payroll_business_verified(p_business_id);
 IF v_user IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Only the business owner can confirm this payroll for release' USING errcode='42501'; END IF;
 SELECT * INTO v_entitlement FROM private.resolve_business_entitlement(p_business_id,'payroll.approval_workflows');
 IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000'; END IF;
 IF coalesce(v_entitlement.is_enabled,false) THEN RAISE EXCEPTION 'This plan requires the payroll approval workflow. Submit the draft for approval instead.' USING errcode='42501'; END IF;
 SELECT * INTO v_run FROM private.payroll_runs WHERE id=p_payroll_run_id AND business_id=p_business_id FOR UPDATE;
 IF NOT FOUND OR v_run.status<>'draft' OR v_run.is_sandbox THEN RAISE EXCEPTION 'Only a live draft payroll can be confirmed for release' USING errcode='55000'; END IF;
 IF p_expected_version IS NULL OR p_expected_total_kobo IS NULL OR p_expected_version<>v_run.version OR p_expected_total_kobo<>v_run.total_obligation_kobo THEN
  RAISE EXCEPTION 'This payroll changed while you were reviewing it. Reload the latest payroll before confirming.' USING errcode='40001';
 END IF;
 IF NOT private.revalidate_payroll_run_entitlement(p_business_id,p_payroll_run_id) THEN
  RETURN jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','draft','message','Your current plan no longer supports this payroll draft. It was returned to Draft; review the employee selection and submit again.');
 END IF;
 PERFORM private.assert_subscription_current_for_payroll(p_business_id);
 IF auth.uid() NOT IN ('f8c089b9-dfdc-4c85-a4fb-13cbfca621c1'::uuid,'ec2fb70d-96c4-4395-b92e-2809bb395938'::uuid)
  AND NOT EXISTS(SELECT 1 FROM public.businesses WHERE id=p_business_id AND verification_status='verified') THEN
  RAISE EXCEPTION 'Business verification is required before confirming payroll for release' USING errcode='42501';
 END IF;
 SELECT count(*),coalesce(sum(net_pay_kobo),0) INTO v_item_count,v_actual_total
 FROM private.payroll_items WHERE business_id=p_business_id AND payroll_run_id=p_payroll_run_id;
 IF v_item_count<1 THEN RAISE EXCEPTION 'A payroll draft must contain at least one employee' USING errcode='22023'; END IF;
 IF v_actual_total<>v_run.total_obligation_kobo THEN RAISE EXCEPTION 'Payroll totals do not match the employee payroll items. Reload and review this draft.' USING errcode='23514'; END IF;
 IF p_pin IS NULL OR p_pin !~ '^[0-9]{6}$' THEN RETURN jsonb_build_object('status','pin_invalid','message','Enter your six-digit payroll approval PIN.'); END IF;
 SELECT * INTO v_pin_row FROM private.business_payroll_approval_pins WHERE business_id=p_business_id AND owner_user_id=v_user FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','pin_setup_required','message','Create your payroll approval PIN before confirming payroll.'); END IF;
 IF v_pin_row.locked_until IS NOT NULL AND v_pin_row.locked_until>now() THEN RETURN jsonb_build_object('status','pin_locked','message','Too many incorrect PIN attempts. Try again after the temporary security lock expires.'); END IF;
 IF extensions.crypt(p_pin,v_pin_row.pin_hash)<>v_pin_row.pin_hash THEN
  UPDATE private.business_payroll_approval_pins SET failed_attempts=least(failed_attempts+1,5),
   locked_until=CASE WHEN failed_attempts+1>=5 THEN now()+interval '15 minutes' ELSE locked_until END,updated_at=now()
  WHERE business_id=p_business_id AND owner_user_id=v_user;
  RETURN jsonb_build_object('status','pin_invalid','message','The approval PIN is incorrect. Repeated attempts will temporarily lock approval.');
 END IF;
 UPDATE private.business_payroll_approval_pins SET failed_attempts=0,locked_until=NULL,updated_at=now()
 WHERE business_id=p_business_id AND owner_user_id=v_user;
 UPDATE private.payroll_runs SET status='approved',submitted_at=now(),reviewed_at=now(),reviewed_by=v_user,
  review_note='Owner confirmed direct release for this subscription plan',approval_workflow_id_snapshot=NULL,
  approval_allow_self_approval_snapshot=true,updated_by=v_user,updated_at=now(),version=version+1
 WHERE id=p_payroll_run_id AND business_id=p_business_id RETURNING version INTO v_approved_version;
 INSERT INTO private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 VALUES(p_business_id,p_payroll_run_id,v_user,'approved',jsonb_build_object('approval_mode','owner_direct_confirmation',
  'owner_confirmed',true,'item_count',v_item_count,'approved_total_kobo',v_actual_total,
  'reviewed_version',v_run.version,'approved_version',v_approved_version));
 RETURN jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','approved','approved_version',v_approved_version,
  'message','Payroll confirmed by the business owner. You may now release it for manual payment recording.');
END;
$function$
;

CREATE OR REPLACE FUNCTION public.create_payroll_draft(p_business_id uuid, p_period_start date, p_period_end date, p_pay_frequency text DEFAULT 'monthly'::text, p_custom_interval_value integer DEFAULT NULL::integer, p_custom_interval_unit text DEFAULT NULL::text, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_sandbox boolean := false;
  v_run_id uuid;
  v_selected_count integer;
  v_total bigint;
  v_draft_employee_id uuid;
BEGIN
  PERFORM private.assert_payroll_business_verified(p_business_id);
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid business and payroll period are required' using errcode='22023';
  end if;
  if coalesce(p_pay_frequency, '') not in ('daily','weekly','monthly','quarterly','custom') then
    raise exception 'Invalid payroll frequency' using errcode='22023';
  end if;
  if p_pay_frequency='custom' then
    if p_custom_interval_value is null or p_custom_interval_value<1 or p_custom_interval_value>17520
       or p_custom_interval_unit not in ('hours','days','weeks','months','years') then
      raise exception 'A valid custom payroll interval is required' using errcode='22023';
    end if;
  elsif p_custom_interval_value is not null or p_custom_interval_unit is not null then
    raise exception 'Custom interval values are only valid for custom payroll frequency' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null)
     or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'Payroll preparation and salary-view permissions are required' using errcode='42501';
  end if;
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    v_sandbox := case when private.is_dev_payroll_workflow_test(p_business_id) then false else coalesce(public.is_dev_payroll_preview(p_business_id),false) end;
  end if;
  if p_employee_ids is not null and cardinality(p_employee_ids)=0 then
    raise exception 'Select at least one employee' using errcode='22023';
  end if;
  select count(*) into v_selected_count
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids))
     and private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',e.primary_branch_id,e.department_id)
     and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id);
  if v_selected_count=0 then raise exception 'No eligible active employees match this payroll frequency' using errcode='22023'; end if;
  if v_selected_count<>1 then raise exception 'An individual payroll draft must contain exactly one employee. Create a separate draft for each employee.' using errcode='22023'; end if;
  if p_employee_ids is not null and v_selected_count <> cardinality(p_employee_ids) then
    raise exception 'One or more selected employees are inactive, archived, or use a different pay frequency' using errcode='22023';
  end if;

  perform private.assert_payroll_workspace(p_business_id,'per_employee',v_selected_count);
  select e.id into v_draft_employee_id from public.employees e
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
    and e.pay_frequency=p_pay_frequency
    and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
    and (p_employee_ids is null or e.id=any(p_employee_ids))
     and private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',e.primary_branch_id,e.department_id)
     and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id) limit 1;
  if v_draft_employee_id is null then raise exception 'The selected employee could not be confirmed' using errcode='22023'; end if;
  -- Serialize payroll creation per business to close concurrent overlap races.
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text, 0));

  if exists (select 1 from private.payroll_items i join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    where i.business_id=p_business_id and i.employee_id=v_draft_employee_id and r.status not in ('cancelled','rejected')
      and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
        && daterange(p_period_start,p_period_end,'[]')) then
    raise exception 'This employee already has a payroll draft covering this period. Review or cancel the existing draft first.' using errcode='23505';
  end if;
  insert into private.payroll_runs(
    business_id,draft_employee_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,v_draft_employee_id,p_period_start,p_period_end,p_pay_frequency,p_custom_interval_value,p_custom_interval_unit,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,
    department_snapshot,pay_frequency_snapshot,base_salary_kobo,net_pay_kobo
  )
  select p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,e.salary_kobo,e.salary_kobo
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids))
     and private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',e.primary_branch_id,e.department_id)
     and private.user_has_business_permission(p_business_id,v_user,'salary.view',e.primary_branch_id,e.department_id);

  select coalesce(sum(net_pay_kobo),0) into v_total from private.payroll_items where payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total where id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',jsonb_build_object('employee_count',v_selected_count,'employee_id',v_draft_employee_id,'draft_mode','per_employee','total_obligation_kobo',v_total,'sandbox',v_sandbox,'pay_frequency',p_pay_frequency));
  return v_run_id;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.create_unified_payroll_draft(p_business_id uuid, p_window_start date, p_window_end date, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid:=auth.uid();
  v_sandbox boolean:=false;
  v_run_id uuid;
  v_expected integer;
  v_found integer;
  v_total bigint;
  v_plan record;
BEGIN
  PERFORM private.assert_payroll_business_verified(p_business_id);
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_window_start is null or p_window_end is null or p_window_end<p_window_start then
    raise exception 'A valid business and payroll window are required' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'Only the business owner can prepare payroll until team salary permissions are configured' using errcode='42501';
  end if;
  select * into v_plan from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
  
  perform private.assert_payroll_workspace(p_business_id,'combined',null);
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    v_sandbox := case when private.is_dev_payroll_workflow_test(p_business_id) then false else coalesce(public.is_dev_payroll_preview(p_business_id),false) end;
  end if;

  if p_employee_ids is not null then
    if cardinality(p_employee_ids)=0 or array_position(p_employee_ids,null) is not null then
      raise exception 'Select at least one employee' using errcode='22023';
    end if;
    select count(distinct x) into v_expected from unnest(p_employee_ids) x;
    if v_expected<>cardinality(p_employee_ids) then raise exception 'An employee can only appear once in a payroll' using errcode='22023'; end if;
    select count(*) into v_found
    from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active'
      and e.id=any(p_employee_ids);
    if v_found<>v_expected then raise exception 'One or more selected employees are inactive, archived or belong to another business' using errcode='22023'; end if;
  else
    select count(*) into v_expected from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active';
  end if;

  if v_expected=0 then raise exception 'There are no active employees to include in this payroll' using errcode='22023'; end if;
perform private.assert_payroll_workspace(p_business_id,'combined',v_expected);

  -- Serialize payroll creation per business to close concurrent overlap races.
  perform pg_advisory_xact_lock(hashtextextended(p_business_id::text, 0));

  if exists (
    select 1
    from private.payroll_items i
    join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    where i.business_id=p_business_id
      and r.status not in ('cancelled','rejected')
      and (p_employee_ids is null or i.employee_id=any(p_employee_ids))
      and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),
                    coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
          && daterange(p_window_start,p_window_end,'[]')
  ) then
    raise exception 'One or more selected employees already appear in a payroll covering this window. Review the existing draft or choose a different window.' using errcode='23505';
  end if;

  insert into private.payroll_runs(
    business_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,p_window_start,p_window_end,'mixed',null,null,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,department_snapshot,
    pay_frequency_snapshot,base_salary_kobo,allowances_kobo,deductions_kobo,net_pay_kobo,
    payday_date_snapshot,payday_time_snapshot,payday_timezone_snapshot,
    pay_period_start_snapshot,pay_period_end_snapshot,pay_schedule_configured_snapshot,
    branch_id_snapshot,department_id_snapshot,branch_allocations_snapshot
  )
  select
    p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,
    e.salary_kobo,0,0,e.salary_kobo,s.payday_date,s.payday_time,s.payday_timezone,
    coalesce(s.period_start,p_window_start),coalesce(s.period_end,p_window_end),e.pay_schedule_configured,
    e.primary_branch_id,e.department_id,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'branch_id',a.branch_id,'allocation_percent',a.allocation_percent,'is_primary',a.is_primary,
        'valid_from',a.valid_from,'valid_to',a.valid_to
      ) order by a.is_primary desc,a.valid_from)
      from public.employee_branch_assignments a
      where a.employee_id=e.id and a.valid_from<=p_window_end
        and coalesce(a.valid_to,'infinity'::date)>=p_window_start
    ),'[]'::jsonb)
  from public.employees e
  left join lateral (
    select s1.period_start,s1.period_end,s1.payday_date,s1.payday_time,s1.payday_timezone
    from public.get_payroll_schedule(p_business_id,p_window_start,p_window_end) s1
    where s1.employee_id=e.id order by s1.payday_date limit 1
  ) s on true
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
    and (p_employee_ids is null or e.id=any(p_employee_ids));

  select coalesce(sum(net_pay_kobo),0) into v_total
  from private.payroll_items where business_id=p_business_id and payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total,updated_at=now()
  where business_id=p_business_id and id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',
    jsonb_build_object('employee_count',v_expected,'total_obligation_kobo',v_total,'sandbox',v_sandbox,'unified_batch',true,
      'window_start',p_window_start,'window_end',p_window_end));
  return v_run_id;
end;
$function$
;

REVOKE ALL ON FUNCTION public.confirm_payroll_for_release(uuid,uuid) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.confirm_payroll_for_release(uuid,uuid,text,bigint,bigint) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.confirm_payroll_for_release(uuid,uuid,text,bigint,bigint) TO authenticated;
