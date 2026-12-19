-- Replace owner-only payroll draft creation with granular permissions.
-- A member needs payroll.prepare and salary.view, and can only prepare
-- employees within the branch/department scope granted by those permissions.
do $migration$
declare
  v_definition text;
  v_old_owner text := 'select bm.role into v_role from public.business_members bm
   where bm.business_id=p_business_id and bm.user_id=v_user;
  if coalesce(v_role,'''') <> ''owner'' then
    raise exception ''Only the business owner can prepare payroll until team salary permissions are configured'' using errcode=''42501'';
  end if;';
  v_new_permission text := 'if not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null)
     or not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null) then
    raise exception ''Payroll preparation and salary-view permissions are required'' using errcode=''42501'';
  end if;';
  v_old_filter text := 'and (p_employee_ids is null or e.id=any(p_employee_ids))';
  v_new_filter text := 'and (p_employee_ids is null or e.id=any(p_employee_ids))
     and private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',e.primary_branch_id,e.department_id)
     and private.user_has_business_permission(p_business_id,v_user,''salary.view'',e.primary_branch_id,e.department_id)';
  v_old_scheduled text := 'if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception ''Only the business owner can create payroll'' using errcode = ''42501'';
  end if;';
  v_new_scheduled text := 'if p_business_id is null
     or not private.user_has_business_permission(p_business_id,auth.uid(),''payroll.prepare'',null,null)
     or not private.user_has_business_permission(p_business_id,auth.uid(),''salary.view'',null,null) then
    raise exception ''Payroll preparation and salary-view permissions are required'' using errcode = ''42501'';
  end if;';
begin
  v_definition := pg_get_functiondef('public.create_payroll_draft(uuid,date,date,text,integer,text,uuid[])'::regprocedure);
  if position(v_old_owner in v_definition)=0 then raise exception 'create_payroll_draft owner-only guard not found'; end if;
  v_definition := replace(v_definition,v_old_owner,v_new_permission);
  if position(v_old_filter in v_definition)=0 then raise exception 'create_payroll_draft employee filter not found'; end if;
  v_definition := replace(v_definition,v_old_filter,v_new_filter);
  execute v_definition;

  v_definition := pg_get_functiondef('public.create_scheduled_payroll_draft(uuid,date,date,text,integer,text,uuid[])'::regprocedure);
  if position(v_old_scheduled in v_definition)=0 then raise exception 'create_scheduled_payroll_draft owner-only guard not found'; end if;
  execute replace(v_definition,v_old_scheduled,v_new_scheduled);
end
$migration$;
