
create or replace function public.list_employee_directory(
  p_business_id uuid,
  p_include_archived boolean default false
)
returns table(
  id uuid,business_id uuid,full_name text,email text,phone text,job_title text,
  department text,department_id uuid,primary_branch_id uuid,branch_name text,
  employment_type text,salary_kobo bigint,pay_frequency text,
  custom_interval_value integer,custom_interval_unit text,start_date date,
  status text,archived_at timestamptz,created_at timestamptz,updated_at timestamptz,
  payday_weekday smallint,payday_day_of_month smallint,payday_month_end boolean,
  working_days smallint[],payday_time time,payday_timezone text,
  pay_schedule_anchor_date date,pay_schedule_configured boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_salary_visible boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_member(p_business_id) then
    raise exception 'Business membership required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.departments',1);
  v_salary_visible := private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',null,null);

  return query
  select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,
         e.department_id,e.primary_branch_id,br.name,e.employment_type,
         case when v_salary_visible then e.salary_kobo else null end,
         e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.start_date,
         e.status,e.archived_at,e.created_at,e.updated_at,e.payday_weekday,
         e.payday_day_of_month,e.payday_month_end,e.working_days,e.payday_time,
         e.payday_timezone,e.pay_schedule_anchor_date,e.pay_schedule_configured
  from public.employees e
  left join public.branches br on br.id=e.primary_branch_id and br.business_id=e.business_id
  where e.business_id=p_business_id
    and ((p_include_archived and e.archived_at is not null) or (not p_include_archived and e.archived_at is null))
    and (
      private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',e.primary_branch_id,e.department_id)
      or private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',e.primary_branch_id,e.department_id)
    )
  order by coalesce(br.name,''),coalesce(e.department,''),e.full_name,e.id;
end;
$function$;

revoke all on function public.list_employee_directory(uuid,boolean) from public,anon;
grant execute on function public.list_employee_directory(uuid,boolean) to authenticated;
