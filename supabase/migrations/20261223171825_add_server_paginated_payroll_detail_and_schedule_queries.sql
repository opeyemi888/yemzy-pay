create or replace function public.get_payroll_run_overview(
  p_business_id uuid,
  p_payroll_run_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_cutoff timestamptz;
  v_result jsonb;
begin
  perform private.assert_payroll_business_verified(p_business_id);
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null)
     or not exists (
       select 1 from private.payroll_runs access_run
       where access_run.id=p_payroll_run_id and access_run.business_id=p_business_id
         and private.user_can_manage_owned_business_work(p_business_id,access_run.created_by,'payroll.prepare',array['payroll.view'],null,null)
     ) then
    raise exception 'Not authorised to view salary details' using errcode='42501';
  end if;

  v_cutoff:=private.payroll_history_cutoff(p_business_id);
  select jsonb_build_object(
    'run',to_jsonb(r),
    'selected_employee_ids',coalesce((
      select jsonb_agg(i.employee_id order by i.employee_name_snapshot,i.employee_id)
      from private.payroll_items i where i.business_id=p_business_id and i.payroll_run_id=r.id
    ),'[]'::jsonb),
    'items_total',(select count(*) from private.payroll_items i where i.business_id=p_business_id and i.payroll_run_id=r.id),
    'audit',coalesce((
      select jsonb_agg(jsonb_build_object('action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id) order by a.created_at desc)
      from private.payroll_audit_log a where a.business_id=p_business_id and a.payroll_run_id=r.id
    ),'[]'::jsonb)
  ) into v_result
  from private.payroll_runs r
  where r.id=p_payroll_run_id and r.business_id=p_business_id
    and (v_cutoff is null or r.period_end>=timezone('Africa/Lagos',v_cutoff)::date);

  if v_result is null then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  return v_result;
end;
$function$;

create or replace function public.get_payroll_run_items_page(
  p_business_id uuid,
  p_payroll_run_id uuid,
  p_page integer default 0,
  p_page_size integer default 100,
  p_search text default null,
  p_branch_id uuid default null,
  p_department_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_cutoff timestamptz;
  v_total bigint;
  v_items jsonb;
  v_branches jsonb;
  v_departments jsonb;
  v_search text:=nullif(btrim(p_search),'');
begin
  perform private.assert_payroll_business_verified(p_business_id);
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then
    raise exception 'Choose a valid payroll page' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null)
     or not exists (
       select 1 from private.payroll_runs access_run
       where access_run.id=p_payroll_run_id and access_run.business_id=p_business_id
         and private.user_can_manage_owned_business_work(p_business_id,access_run.created_by,'payroll.prepare',array['payroll.view'],null,null)
     ) then
    raise exception 'Not authorised to view salary details' using errcode='42501';
  end if;

  v_cutoff:=private.payroll_history_cutoff(p_business_id);
  if not exists(
    select 1 from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id
      and (v_cutoff is null or r.period_end>=timezone('Africa/Lagos',v_cutoff)::date)
  ) then raise exception 'Payroll record not found' using errcode='P0002'; end if;

  select count(*) into v_total
  from private.payroll_items i
  left join public.branches b on b.id=i.branch_id_snapshot and b.business_id=i.business_id
  where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
    and (p_branch_id is null or i.branch_id_snapshot=p_branch_id)
    and (p_department_id is null or i.department_id_snapshot=p_department_id)
    and (v_search is null or i.employee_name_snapshot ilike '%'||v_search||'%'
      or coalesce(i.job_title_snapshot,'') ilike '%'||v_search||'%'
      or coalesce(i.department_snapshot,'') ilike '%'||v_search||'%'
      or coalesce(b.name,'') ilike '%'||v_search||'%');

  select coalesce(jsonb_agg(x.item order by x.employee_name),'[]'::jsonb) into v_items
  from (
    select i.employee_name_snapshot as employee_name,
      jsonb_build_object(
        'id',i.id,'employee_id',i.employee_id,'employee_name',i.employee_name_snapshot,
        'job_title',i.job_title_snapshot,'department',i.department_snapshot,
        'department_name',d.name,'branch_name',b.name,'branch_id',i.branch_id_snapshot,
        'department_id',i.department_id_snapshot,
        'pay_frequency',i.pay_frequency_snapshot,'base_salary_kobo',i.base_salary_kobo,
        'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,'net_pay_kobo',i.net_pay_kobo,
        'compensation_components',i.compensation_components_snapshot,
        'amount_paid_kobo',i.amount_paid_kobo,'payment_status',i.payment_status,
        'payday_date',i.payday_date_snapshot,'payday_time',i.payday_time_snapshot,'payday_timezone',i.payday_timezone_snapshot,
        'pay_period_start',coalesce(i.pay_period_start_snapshot,r.period_start),
        'pay_period_end',coalesce(i.pay_period_end_snapshot,r.period_end),
        'payments',coalesce((select jsonb_agg(to_jsonb(p) order by p.payment_date desc,p.created_at desc) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb),
        'payment_failures',coalesce((select jsonb_agg(to_jsonb(f) order by f.attempt_date desc,f.created_at desc) from private.payroll_payment_failures f where f.payroll_item_id=i.id),'[]'::jsonb)
      ) as item
    from private.payroll_items i
    join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    left join public.branches b on b.id=i.branch_id_snapshot and b.business_id=i.business_id
    left join public.departments d on d.id=i.department_id_snapshot and d.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id
      and (p_branch_id is null or i.branch_id_snapshot=p_branch_id)
      and (p_department_id is null or i.department_id_snapshot=p_department_id)
      and (v_search is null or i.employee_name_snapshot ilike '%'||v_search||'%'
        or coalesce(i.job_title_snapshot,'') ilike '%'||v_search||'%'
        or coalesce(i.department_snapshot,'') ilike '%'||v_search||'%'
        or coalesce(b.name,'') ilike '%'||v_search||'%')
    order by i.employee_name_snapshot,i.id
    limit p_page_size offset (p_page*p_page_size)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) into v_branches
  from (select distinct b.id,b.name from private.payroll_items i
    join public.branches b on b.id=i.branch_id_snapshot and b.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id and b.name is not null) x;
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) into v_departments
  from (select distinct d.id,d.name from private.payroll_items i
    join public.departments d on d.id=i.department_id_snapshot and d.business_id=i.business_id
    where i.business_id=p_business_id and i.payroll_run_id=p_payroll_run_id and d.name is not null) x;

  return jsonb_build_object('items',v_items,'total_count',v_total,'page',p_page,'page_size',p_page_size,
    'branch_options',v_branches,'department_options',v_departments);
end;
$function$;

create or replace function public.get_payroll_schedule_page(
  p_business_id uuid,
  p_from_date date,
  p_to_date date,
  p_page integer default 0,
  p_page_size integer default 100,
  p_search text default null,
  p_branch_id uuid default null,
  p_department_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_total bigint;
  v_rows jsonb;
  v_branches jsonb;
  v_departments jsonb;
  v_search text:=nullif(btrim(p_search),'');
begin
  perform private.assert_payroll_business_verified(p_business_id);
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or not private.user_has_business_permission(p_business_id,auth.uid(),'payroll.prepare',null,null)
     or not private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',null,null) then
    raise exception 'Only the business owner can view payroll schedules' using errcode='42501';
  end if;
  if p_from_date is null or p_to_date is null or p_to_date<p_from_date or p_to_date-p_from_date>92
     or p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100 then
    raise exception 'Choose a valid payroll schedule page and date range' using errcode='22023';
  end if;

  with scheduled as (
    select distinct on (s.employee_id)
      s.employee_id,s.employee_name,s.job_title,s.salary_kobo,s.pay_frequency,
      s.custom_interval_value,s.custom_interval_unit,s.payday_date,s.payday_time,
      s.payday_timezone,s.period_start,s.period_end,s.existing_run_id,s.existing_run_status,
      e.primary_branch_id,e.department_id,b.name as branch_name,d.name as department_name
    from public.get_payroll_schedule(p_business_id,p_from_date,p_to_date) s
    join public.employees e on e.id=s.employee_id and e.business_id=p_business_id
    left join public.branches b on b.id=e.primary_branch_id and b.business_id=e.business_id
    left join public.departments d on d.id=e.department_id and d.business_id=e.business_id
    where (p_branch_id is null or e.primary_branch_id=p_branch_id)
      and (p_department_id is null or e.department_id=p_department_id)
      and (v_search is null or s.employee_name ilike '%'||v_search||'%'
        or coalesce(s.job_title,'') ilike '%'||v_search||'%'
        or coalesce(d.name,'') ilike '%'||v_search||'%'
        or coalesce(b.name,'') ilike '%'||v_search||'%')
    order by s.employee_id,s.payday_date desc
  )
  select count(*) into v_total from scheduled;

  with scheduled as (
    select distinct on (s.employee_id)
      s.employee_id,s.employee_name,s.job_title,s.salary_kobo,s.pay_frequency,
      s.custom_interval_value,s.custom_interval_unit,s.payday_date,s.payday_time,
      s.payday_timezone,s.period_start,s.period_end,s.existing_run_id,s.existing_run_status,
      e.primary_branch_id,e.department_id,b.name as branch_name,d.name as department_name
    from public.get_payroll_schedule(p_business_id,p_from_date,p_to_date) s
    join public.employees e on e.id=s.employee_id and e.business_id=p_business_id
    left join public.branches b on b.id=e.primary_branch_id and b.business_id=e.business_id
    left join public.departments d on d.id=e.department_id and d.business_id=e.business_id
    where (p_branch_id is null or e.primary_branch_id=p_branch_id)
      and (p_department_id is null or e.department_id=p_department_id)
      and (v_search is null or s.employee_name ilike '%'||v_search||'%'
        or coalesce(s.job_title,'') ilike '%'||v_search||'%'
        or coalesce(d.name,'') ilike '%'||v_search||'%'
        or coalesce(b.name,'') ilike '%'||v_search||'%')
    order by s.employee_id,s.payday_date desc
  )
  select coalesce(jsonb_agg(to_jsonb(page_rows) order by page_rows.employee_name),'[]'::jsonb) into v_rows
  from (select * from scheduled order by employee_name,employee_id limit p_page_size offset (p_page*p_page_size)) page_rows;

  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) into v_branches
  from (select distinct b.id,b.name from public.employees e join public.branches b on b.id=e.primary_branch_id and b.business_id=e.business_id
    where e.business_id=p_business_id and e.archived_at is null and e.status='active' and e.pay_schedule_configured and b.name is not null) x;
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name) order by x.name),'[]'::jsonb) into v_departments
  from (select distinct d.id,d.name from public.employees e join public.departments d on d.id=e.department_id and d.business_id=e.business_id
    where e.business_id=p_business_id and e.archived_at is null and e.status='active' and e.pay_schedule_configured and d.name is not null) x;

  return jsonb_build_object('rows',v_rows,'total_count',v_total,'page',p_page,'page_size',p_page_size,
    'branch_options',v_branches,'department_options',v_departments);
end;
$function$;

revoke all on function public.get_payroll_run_overview(uuid,uuid) from public;
revoke all on function public.get_payroll_run_items_page(uuid,uuid,integer,integer,text,uuid,uuid) from public;
revoke all on function public.get_payroll_schedule_page(uuid,date,date,integer,integer,text,uuid,uuid) from public;
grant execute on function public.get_payroll_run_overview(uuid,uuid) to authenticated;
grant execute on function public.get_payroll_run_items_page(uuid,uuid,integer,integer,text,uuid,uuid) to authenticated;
grant execute on function public.get_payroll_schedule_page(uuid,date,date,integer,integer,text,uuid,uuid) to authenticated;
