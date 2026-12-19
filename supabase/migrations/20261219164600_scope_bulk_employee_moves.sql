
do $patch$
declare
  v_definition text;
  v_old text;
  v_new text;
begin
  v_definition:=pg_get_functiondef('public.move_employees_to_group(uuid,uuid[],text,uuid,boolean)'::regprocedure);

  v_old:=$old$  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null) then
    raise exception 'Employee management permission required' using errcode='42501';
  end if;$old$;
  v_new:=$new$  if not public.is_business_member(p_business_id) then
    raise exception 'Business membership required' using errcode='42501';
  end if;$new$;
  if position(v_old in v_definition)=0 then raise exception 'Could not locate bulk move permission guard'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$    select e.id,e.primary_branch_id
    from public.employees e$old$;
  v_new:=$new$    select e.id,e.primary_branch_id,e.department_id
    from public.employees e$new$;
  if position(v_old in v_definition)=0 then raise exception 'Could not locate bulk move employee scope query'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:=$old$  loop
    if not p_keep_current_branch and p_branch_id is distinct from v_employee.primary_branch_id then$old$;
  v_new:=$new$  loop
    if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_employee.primary_branch_id,v_employee.department_id) then
      raise exception 'Employee management permission required for one or more selected employees' using errcode='42501';
    end if;
    if not p_keep_current_branch and p_branch_id is distinct from v_employee.primary_branch_id then$new$;
  if position(v_old in v_definition)=0 then raise exception 'Could not locate bulk move employee loop'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  execute v_definition;
end;
$patch$;
