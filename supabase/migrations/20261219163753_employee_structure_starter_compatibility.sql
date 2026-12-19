
create or replace function public.create_employee_with_structure(
  p_business_id uuid,
  p_full_name text,
  p_email text,
  p_phone text,
  p_job_title text,
  p_department_name text,
  p_branch_id uuid,
  p_employment_type text,
  p_salary_kobo bigint,
  p_pay_frequency text,
  p_custom_interval_value integer,
  p_custom_interval_unit text,
  p_start_date date,
  p_payday_weekday smallint,
  p_payday_day_of_month smallint,
  p_payday_month_end boolean,
  p_working_days smallint[],
  p_payday_time time without time zone,
  p_payday_timezone text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employee_id uuid;
  v_department text := nullif(btrim(p_department_name),'');
  v_departments_enabled boolean;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',null,null)
     or not private.user_has_business_permission(p_business_id,auth.uid(),'salary.manage',null,null) then
    raise exception 'Employee registration permission required' using errcode='42501';
  end if;

  select coalesce(is_enabled,false) into v_departments_enabled
  from private.resolve_business_entitlement(p_business_id,'business.departments');

  if p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active' and archived_at is null) then
      raise exception 'Choose an active branch belonging to this business' using errcode='22023';
    end if;
    if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',p_branch_id,null) then
      raise exception 'You do not have employee-management permission for this branch' using errcode='42501';
    end if;
  end if;

  v_employee_id := public.create_employee_with_schedule(
    p_business_id,p_full_name,p_email,p_phone,p_job_title,
    case when p_branch_id is null then v_department else null end,
    p_employment_type,p_salary_kobo,p_pay_frequency,p_custom_interval_value,
    p_custom_interval_unit,p_start_date,p_payday_weekday,p_payday_day_of_month,
    p_payday_month_end,p_working_days,p_payday_time,p_payday_timezone
  );

  if p_branch_id is not null then
    perform public.assign_employee_to_branch(
      p_business_id,v_employee_id,p_branch_id,coalesce(p_start_date,current_date),
      null,null,true,'Primary branch assigned during employee registration'
    );
    update public.employees
       set department=v_department,updated_at=now()
     where id=v_employee_id and business_id=p_business_id;
  end if;

  return v_employee_id;
end;
$function$;

revoke all on function public.create_employee_with_structure(uuid,text,text,text,text,text,uuid,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time without time zone,text) from public,anon;
grant execute on function public.create_employee_with_structure(uuid,text,text,text,text,text,uuid,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time without time zone,text) to authenticated;
