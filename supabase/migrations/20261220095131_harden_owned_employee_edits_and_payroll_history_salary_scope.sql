do $migration$
declare
  v_definition text;
  v_old text;
  v_new text;
begin
  v_definition:=pg_get_functiondef('public.update_employee_directory_details(uuid,uuid,text,text,text,text,text,uuid,text,date)'::regprocedure);

  v_old:='v_current_department uuid;';
  v_new:='v_current_department uuid;
  v_current_department_name text;
  v_destination_department uuid;';
  if position(v_old in v_definition)=0 then raise exception 'Employee department declaration not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='select primary_branch_id,department_id into v_current_branch,v_current_department
  from public.employees
  where id=p_employee_id and business_id=p_business_id and archived_at is null
  for update;';
  v_new:='select e.primary_branch_id,e.department_id,d.name into v_current_branch,v_current_department,v_current_department_name
  from public.employees e
  left join public.departments d on d.id=e.department_id and d.business_id=e.business_id
  where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null
  for update of e;';
  if position(v_old in v_definition)=0 then raise exception 'Employee department lookup not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='if not private.user_has_business_permission(p_business_id,v_actor,''employees.edit'',v_current_branch,v_current_department) then';
  v_new:='if not (
    private.user_has_business_permission(p_business_id,v_actor,''employees.edit'',v_current_branch,v_current_department)
    or private.user_has_business_permission(p_business_id,v_actor,''employees.manage'',v_current_branch,v_current_department)
  ) then';
  if position(v_old in v_definition)=0 then raise exception 'Employee edit permission guard not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_old:='  if p_branch_id is distinct from v_current_branch and p_branch_id is null';
  v_new:='  if lower(coalesce(nullif(btrim(p_department_name),''''),'''')) is distinct from lower(coalesce(v_current_department_name,''''))
     and not public.is_business_owner(p_business_id) then
    if not private.user_has_business_permission(p_business_id,v_actor,''employees.move'',v_current_branch,v_current_department) then
      raise exception ''Employee move permission required to change department'' using errcode=''42501'';
    end if;
    select d.id into v_destination_department from public.departments d
    where d.business_id=p_business_id and d.status=''active''
      and lower(btrim(d.name))=lower(btrim(p_department_name))
    limit 1;
    if v_destination_department is not null
       and not private.user_has_business_permission(p_business_id,v_actor,''employees.move'',coalesce(p_branch_id,v_current_branch),v_destination_department) then
      raise exception ''Employee move permission required for the destination department'' using errcode=''42501'';
    end if;
  end if;

  if p_branch_id is distinct from v_current_branch and p_branch_id is null';
  if position(v_old in v_definition)=0 then raise exception 'Employee branch move guard insertion point not found.'; end if;
  v_definition:=replace(v_definition,v_old,v_new);

  v_definition:=pg_get_functiondef('public.get_payroll_history(uuid,integer,integer)'::regprocedure);
  v_old:='and not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null) then';
  v_new:='and (not private.user_has_business_permission(p_business_id,v_user,''payroll.prepare'',null,null)
         or not private.user_has_business_permission(p_business_id,v_user,''salary.view'',null,null)) then';
  if position(v_old in v_definition)=0 then raise exception 'Payroll own-history salary guard not found.'; end if;
  execute replace(v_definition,v_old,v_new);
end
$migration$;
