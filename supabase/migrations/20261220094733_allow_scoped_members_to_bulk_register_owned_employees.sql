-- Bulk registration is an employee-creation action. Salary fields and bank details
-- remain independently guarded by create_employee_with_schedule and the internal
-- row-level validation. Create-only members use zero/monthly/default schedule values.
do $migration$
declare v_definition text; v_old text; v_new text;
begin
  v_definition:=pg_get_functiondef('public.save_bulk_employee_import_draft(uuid,uuid,jsonb)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null)
    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null)
    or not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then';
  v_new:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null) then';
  if position(v_old in v_definition)=0 then raise exception 'Expected bulk draft permission guard was not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.bulk_register_employees(uuid,uuid,jsonb)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null)
     or not private.user_has_business_permission(p_business_id,v_actor,''salary.view'',null,null) then';
  v_new:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null) then';
  if position(v_old in v_definition)=0 then raise exception 'Expected bulk registration permission guard was not found.'; end if;
  execute replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('private.bulk_register_employees_unchecked(uuid,uuid,jsonb)'::regprocedure);
  v_old:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.manage'',null,null)
    or not private.user_has_business_permission(p_business_id,v_actor,''salary.manage'',null,null) then';
  v_new:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.create'',null,null) then';
  if position(v_old in v_definition)=0 then raise exception 'Expected internal bulk registration permission guard was not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;
