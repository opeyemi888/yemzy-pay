insert into public.access_permissions(permission_key,category,description)
values ('payroll.guardian.manage','Payroll','Run and review explainable payroll anomaly checks.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

create table if not exists private.payroll_guardian_findings (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  payroll_run_id uuid not null,
  payroll_item_id uuid not null references private.payroll_items(id) on delete cascade,
  employee_id uuid not null references public.employees(id) on delete restrict,
  code text not null,
  severity text not null check (severity in ('info','warning','critical')),
  message text not null,
  comparison_basis text not null check (comparison_basis in ('base_salary','net_pay','gross_pay','deductions','allowances')),
  previous_value_kobo bigint,
  current_value_kobo bigint not null,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details)='object'),
  status text not null default 'open' check (status in ('open','acknowledged','resolved')),
  detected_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id) on delete restrict,
  reviewed_at timestamptz,
  review_reason text,
  constraint payroll_guardian_findings_run_business_fk
    foreign key(business_id,payroll_run_id) references private.payroll_runs(business_id,id) on delete cascade,
  constraint payroll_guardian_findings_unique unique(payroll_run_id,payroll_item_id,code)
);
create index if not exists payroll_guardian_findings_business_run_idx
  on private.payroll_guardian_findings(business_id,payroll_run_id,severity,status,detected_at desc);
alter table private.payroll_guardian_findings enable row level security;
revoke all on private.payroll_guardian_findings from public,anon,authenticated;

create or replace function public.run_payroll_guardian_check(p_business_id uuid,p_payroll_run_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_run_status text; v_count integer; v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_actor,'payroll.guardian.manage') then
    raise exception 'Payroll Guardian permission required' using errcode='42501';
  end if;
  if not public.is_business_owner(p_business_id) and not exists(
    select 1 from public.get_my_business_permissions(p_business_id) p where p.permission_key='salary.view'
  ) then raise exception 'Salary visibility permission is required to run Payroll Guardian' using errcode='42501'; end if;
  perform private.assert_business_entitlement(p_business_id,'payroll.guardian',null);
  select status into v_run_status from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id;
  if not found then raise exception 'Payroll run not found' using errcode='P0002'; end if;
  if v_run_status not in ('draft','pending_approval','approved') then
    raise exception 'Payroll Guardian checks are only available before payroll processing' using errcode='55000';
  end if;
  delete from private.payroll_guardian_findings where business_id=p_business_id and payroll_run_id=p_payroll_run_id;
  with current_items as (
    select pi.*,e.primary_branch_id,e.department_id
    from private.payroll_items pi
    join public.employees e on e.id=pi.employee_id and e.business_id=pi.business_id
    where pi.business_id=p_business_id and pi.payroll_run_id=p_payroll_run_id
      and (public.is_business_owner(p_business_id) or (
        private.user_has_business_permission(p_business_id,v_actor,'payroll.guardian.manage',e.primary_branch_id,e.department_id)
        and private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id)
      ))
  ), compared as (
    select ci.*,prev.payroll_run_id as previous_run_id,
      prev.base_salary_kobo as previous_base_salary_kobo,prev.net_pay_kobo as previous_net_pay_kobo
    from current_items ci
    left join lateral (
      select pi2.payroll_run_id,pi2.base_salary_kobo,pi2.net_pay_kobo
      from private.payroll_items pi2
      join private.payroll_runs pr2 on pr2.business_id=pi2.business_id and pr2.id=pi2.payroll_run_id
      where pi2.business_id=ci.business_id and pi2.employee_id=ci.employee_id
        and pi2.payroll_run_id<>p_payroll_run_id
        and pr2.status in ('processing','partially_paid','paid') and pr2.executed_at is not null
      order by pr2.executed_at desc,pr2.created_at desc limit 1
    ) prev on true
  ), flags as (
    select business_id,p_payroll_run_id as payroll_run_id,id as payroll_item_id,employee_id,
      case when base_salary_kobo>previous_base_salary_kobo*1.5 then 'salary_increase_over_50_percent' else 'salary_increase_over_20_percent' end as code,
      case when base_salary_kobo>previous_base_salary_kobo*1.5 then 'critical' else 'warning' end as severity,
      'Base salary increased materially compared with the employee’s most recent completed payroll.' as message,
      'base_salary'::text as comparison_basis,previous_base_salary_kobo as previous_value_kobo,base_salary_kobo as current_value_kobo,
      jsonb_build_object('previous_run_id',previous_run_id,'threshold_percent',20) as details
    from compared where previous_base_salary_kobo is not null and previous_base_salary_kobo>0 and base_salary_kobo>previous_base_salary_kobo*1.2
    union all
    select business_id,p_payroll_run_id,id,employee_id,
      case when base_salary_kobo<previous_base_salary_kobo*0.5 then 'salary_decrease_over_50_percent' else 'salary_decrease_over_20_percent' end,
      case when base_salary_kobo<previous_base_salary_kobo*0.5 then 'critical' else 'warning' end,
      'Base salary decreased materially compared with the employee’s most recent completed payroll.',
      'base_salary',previous_base_salary_kobo,base_salary_kobo,jsonb_build_object('previous_run_id',previous_run_id,'threshold_percent',20)
    from compared where previous_base_salary_kobo is not null and previous_base_salary_kobo>0 and base_salary_kobo<previous_base_salary_kobo*0.8
    union all
    select business_id,p_payroll_run_id,id,employee_id,'net_pay_change_over_25_percent',
      case when abs(net_pay_kobo-previous_net_pay_kobo)*100.0/greatest(previous_net_pay_kobo,1)>50 then 'critical' else 'warning' end,
      'Net pay changed materially compared with the employee’s most recent completed payroll.',
      'net_pay',previous_net_pay_kobo,net_pay_kobo,jsonb_build_object('previous_run_id',previous_run_id,'threshold_percent',25)
    from compared where previous_net_pay_kobo is not null and abs(net_pay_kobo-previous_net_pay_kobo)*100.0/greatest(previous_net_pay_kobo,1)>25
    union all
    select business_id,p_payroll_run_id,id,employee_id,'deductions_over_50_percent_of_gross',
      case when deductions_kobo>(base_salary_kobo+allowances_kobo)*0.75 then 'critical' else 'warning' end,
      'Deductions exceed half of this payroll item’s gross pay.',
      'deductions',null,deductions_kobo,jsonb_build_object('gross_pay_kobo',base_salary_kobo+allowances_kobo,'threshold_percent',50)
    from compared where deductions_kobo>(base_salary_kobo+allowances_kobo)*0.5
    union all
    select business_id,p_payroll_run_id,id,employee_id,'allowances_over_50_percent_of_base',
      case when allowances_kobo>base_salary_kobo then 'critical' else 'warning' end,
      'Allowances exceed half of this payroll item’s base salary.',
      'allowances',null,allowances_kobo,jsonb_build_object('base_salary_kobo',base_salary_kobo,'threshold_percent',50)
    from compared where allowances_kobo>base_salary_kobo*0.5
  )
  insert into private.payroll_guardian_findings(
    business_id,payroll_run_id,payroll_item_id,employee_id,code,severity,message,
    comparison_basis,previous_value_kobo,current_value_kobo,details
  )
  select business_id,payroll_run_id,payroll_item_id,employee_id,code,severity,message,
         comparison_basis,previous_value_kobo,current_value_kobo,details from flags
  on conflict(payroll_run_id,payroll_item_id,code) do update
  set severity=excluded.severity,message=excluded.message,previous_value_kobo=excluded.previous_value_kobo,
      current_value_kobo=excluded.current_value_kobo,details=excluded.details,detected_at=now(),
      status='open',reviewed_by=null,reviewed_at=null,review_reason=null;
  get diagnostics v_count=row_count;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,p_payroll_run_id,v_actor,'payroll.guardian_scan_completed',jsonb_build_object('finding_count',v_count));
  select jsonb_build_object('payroll_run_id',p_payroll_run_id,'finding_count',count(*),
    'findings',coalesce(jsonb_agg(jsonb_build_object(
      'id',id,'payroll_item_id',payroll_item_id,'employee_id',employee_id,'code',code,
      'severity',severity,'message',message,'comparison_basis',comparison_basis,
      'previous_value_kobo',previous_value_kobo,'current_value_kobo',current_value_kobo,
      'status',status,'detected_at',detected_at
    ) order by case severity when 'critical' then 0 when 'warning' then 1 else 2 end,detected_at desc),'[]'::jsonb))
  into v_result from private.payroll_guardian_findings
  where business_id=p_business_id and payroll_run_id=p_payroll_run_id;
  return v_result;
end;
$function$;

create or replace function public.get_payroll_guardian_findings(p_business_id uuid,p_payroll_run_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_actor,'payroll.guardian.manage') then
    raise exception 'Payroll Guardian permission required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'payroll.guardian',null);
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',f.id,'payroll_item_id',f.payroll_item_id,'employee_id',f.employee_id,
    'code',f.code,'severity',f.severity,'message',f.message,'comparison_basis',f.comparison_basis,
    'previous_value_kobo',f.previous_value_kobo,'current_value_kobo',f.current_value_kobo,
    'status',f.status,'detected_at',f.detected_at,'reviewed_by',f.reviewed_by,
    'reviewed_at',f.reviewed_at,'review_reason',f.review_reason
  ) order by case f.severity when 'critical' then 0 when 'warning' then 1 else 2 end,f.detected_at desc),'[]'::jsonb)
  into v_result from private.payroll_guardian_findings f
  where f.business_id=p_business_id and f.payroll_run_id=p_payroll_run_id
    and (public.is_business_owner(p_business_id) or exists(
      select 1 from private.payroll_items pi join public.employees e on e.id=pi.employee_id and e.business_id=pi.business_id
      where pi.id=f.payroll_item_id and private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id)
    ));
  return v_result;
end;
$function$;

create or replace function public.review_payroll_guardian_finding(p_business_id uuid,p_finding_id uuid,p_status text,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_rows integer;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_status not in ('acknowledged','resolved') then raise exception 'Status must be acknowledged or resolved' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A review reason of at least 8 characters is required' using errcode='22023'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_actor,'payroll.guardian.manage') then raise exception 'Payroll Guardian permission required' using errcode='42501'; end if;
  perform private.assert_business_entitlement(p_business_id,'payroll.guardian',null);
  update private.payroll_guardian_findings set status=p_status,reviewed_by=v_actor,reviewed_at=now(),review_reason=btrim(p_reason)
  where id=p_finding_id and business_id=p_business_id and status<>'resolved';
  get diagnostics v_rows=row_count;
  if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason,after_data)
    values(p_business_id,v_actor,'payroll.guardian_finding_'||p_status,'payroll_guardian_finding',p_finding_id,btrim(p_reason),jsonb_build_object('status',p_status)); end if;
  return v_rows=1;
end;
$function$;

revoke all on function public.run_payroll_guardian_check(uuid,uuid) from public,anon;
revoke all on function public.get_payroll_guardian_findings(uuid,uuid) from public,anon;
revoke all on function public.review_payroll_guardian_finding(uuid,uuid,text,text) from public,anon;
grant execute on function public.run_payroll_guardian_check(uuid,uuid) to authenticated;
grant execute on function public.get_payroll_guardian_findings(uuid,uuid) to authenticated;
grant execute on function public.review_payroll_guardian_finding(uuid,uuid,text,text) to authenticated;
