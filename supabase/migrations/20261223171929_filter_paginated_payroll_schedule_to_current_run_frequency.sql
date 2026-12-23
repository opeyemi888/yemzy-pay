create or replace function public.get_payroll_schedule_page(
  p_business_id uuid,
  p_from_date date,
  p_to_date date,
  p_page integer,
  p_page_size integer,
  p_search text,
  p_branch_id uuid,
  p_department_id uuid,
  p_pay_frequency text,
  p_custom_interval_value integer,
  p_custom_interval_unit text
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
     or p_page is null or p_page<0 or p_page_size is null or p_page_size not between 1 and 100
     or p_pay_frequency not in ('daily','weekly','monthly','quarterly','custom','mixed') then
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
    where s.period_start=p_from_date and s.period_end=p_to_date
      and (p_pay_frequency='mixed' or (s.pay_frequency=p_pay_frequency
        and s.custom_interval_value is not distinct from p_custom_interval_value
        and s.custom_interval_unit is not distinct from p_custom_interval_unit))
      and (p_branch_id is null or e.primary_branch_id=p_branch_id)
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
    where s.period_start=p_from_date and s.period_end=p_to_date
      and (p_pay_frequency='mixed' or (s.pay_frequency=p_pay_frequency
        and s.custom_interval_value is not distinct from p_custom_interval_value
        and s.custom_interval_unit is not distinct from p_custom_interval_unit))
      and (p_branch_id is null or e.primary_branch_id=p_branch_id)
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

revoke all on function public.get_payroll_schedule_page(uuid,date,date,integer,integer,text,uuid,uuid,text,integer,text) from public;
grant execute on function public.get_payroll_schedule_page(uuid,date,date,integer,integer,text,uuid,uuid,text,integer,text) to authenticated;
