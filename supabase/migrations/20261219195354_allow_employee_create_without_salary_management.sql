-- Allow members with employees.create to register employees without salary access.
-- A positive salary amount still requires salary.manage. The underlying create_employee
-- function independently enforces the same boundary.
do $migration$
declare
  v_definition text;
  v_old_schedule text := 'not private.user_has_business_permission(p_business_id,auth.uid(),''employees.create'',NULL,NULL) or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL)';
  v_new_schedule text := 'not private.user_has_business_permission(p_business_id,auth.uid(),''employees.create'',NULL,NULL) or (coalesce(p_salary_kobo,0)>0 and not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',NULL,NULL))';
  v_old_structure text := 'not private.user_has_business_permission(p_business_id,auth.uid(),''employees.create'',null,null)
     or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',null,null)';
  v_new_structure text := 'not private.user_has_business_permission(p_business_id,auth.uid(),''employees.create'',null,null)
     or (coalesce(p_salary_kobo,0)>0 and not private.user_has_business_permission(p_business_id,auth.uid(),''salary.manage'',null,null))';
begin
  v_definition := pg_get_functiondef('public.create_employee_with_schedule(uuid,text,text,text,text,text,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text)'::regprocedure);
  if position(v_old_schedule in v_definition)=0 then
    raise exception 'Expected create_employee_with_schedule permission guard was not found.';
  end if;
  execute replace(v_definition,v_old_schedule,v_new_schedule);

  v_definition := pg_get_functiondef('public.create_employee_with_structure(uuid,text,text,text,text,text,uuid,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text)'::regprocedure);
  if position(v_old_structure in v_definition)=0 then
    raise exception 'Expected create_employee_with_structure permission guard was not found.';
  end if;
  execute replace(v_definition,v_old_structure,v_new_structure);
end
$migration$;
