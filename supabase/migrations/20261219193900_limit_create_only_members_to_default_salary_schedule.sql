-- A registration-only role may create an employee with no salary information.
-- Without salary.manage, force a zero salary and the neutral default schedule.
do $migration$
declare
  v_definition text;
  v_old_create text := 'OR (coalesce(p_salary_kobo,0)>0 AND NOT private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL)) THEN';
  v_new_create text := 'OR (NOT private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL) AND (coalesce(p_salary_kobo,0)>0 OR lower(coalesce(p_pay_frequency,''monthly''))<>''monthly'' OR p_custom_interval_value IS NOT NULL OR p_custom_interval_unit IS NOT NULL)) THEN';
  v_old_schedule text := '(coalesce(p_salary_kobo,0)>0 and not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL))';
  v_new_schedule text := '(not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL) and (coalesce(p_salary_kobo,0)>0 or lower(coalesce(p_pay_frequency,''monthly''))<>''monthly'' or p_custom_interval_value is not null or p_custom_interval_unit is not null or p_payday_weekday is not null or p_payday_day_of_month is not null or coalesce(p_payday_month_end,false) is not true or p_working_days is distinct from array[1,2,3,4,5]::smallint[] or p_payday_time is distinct from time ''09:00'' or coalesce(p_payday_timezone,''Africa/Lagos'')<>''Africa/Lagos''))';
  v_old_structure text := '(coalesce(p_salary_kobo,0)>0 and not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',null,null))';
  v_new_structure text := '(not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',null,null) and (coalesce(p_salary_kobo,0)>0 or lower(coalesce(p_pay_frequency,''monthly''))<>''monthly'' or p_custom_interval_value is not null or p_custom_interval_unit is not null or p_payday_weekday is not null or p_payday_day_of_month is not null or coalesce(p_payday_month_end,false) is not true or p_working_days is distinct from array[1,2,3,4,5]::smallint[] or p_payday_time is distinct from time ''09:00'' or coalesce(p_payday_timezone,''Africa/Lagos'')<>''Africa/Lagos''))';
begin
  v_definition := pg_get_functiondef('public.create_employee(uuid,text,text,text,text,text,text,bigint,text,integer,text,date)'::regprocedure);
  if position(v_old_create in v_definition)=0 then raise exception 'create_employee salary guard not found'; end if;
  execute replace(v_definition,v_old_create,v_new_create);

  v_definition := pg_get_functiondef('public.create_employee_with_schedule(uuid,text,text,text,text,text,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text)'::regprocedure);
  if position(v_old_schedule in v_definition)=0 then raise exception 'create_employee_with_schedule salary guard not found'; end if;
  execute replace(v_definition,v_old_schedule,v_new_schedule);

  v_definition := pg_get_functiondef('public.create_employee_with_structure(uuid,text,text,text,text,text,uuid,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text)'::regprocedure);
  if position(v_old_structure in v_definition)=0 then raise exception 'create_employee_with_structure salary guard not found'; end if;
  execute replace(v_definition,v_old_structure,v_new_structure);
end
$migration$;
