
drop function if exists public.move_employees_to_group(uuid,uuid[],text,uuid,boolean);

create function public.move_employees_to_group(
  p_business_id uuid,
  p_employee_ids uuid[],
  p_department_name text,
  p_branch_id uuid,
  p_keep_current_branch boolean,
  p_keep_current_department boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_plan text;
  v_count integer;
  v_moved integer:=0;
  v_employee record;
  v_assignment record;
  v_department text:=nullif(btrim(p_department_name),'');
  v_target_department text;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_employee_ids is null or cardinality(p_employee_ids)<1 or cardinality(p_employee_ids)>5000 then
    raise exception 'Select between 1 and 5,000 employees' using errcode='22023';
  end if;
  if not public.is_business_member(p_business_id) then
    raise exception 'Business membership required' using errcode='42501';
  end if;

  select plan_code into v_plan
  from private.resolve_business_entitlement(p_business_id,'business.departments');
  if v_plan not in ('professional','business') then
    raise exception 'Department folders are available on Professional and Business/Enterprise plans' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.departments',1);

  if not coalesce(p_keep_current_branch,false) and p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active' and archived_at is null) then
      raise exception 'Choose an active branch belonging to this business' using errcode='22023';
    end if;
    if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',p_branch_id,null) then
      raise exception 'Employee management permission required for the destination branch' using errcode='42501';
    end if;
  end if;

  select count(*) into v_count
  from public.employees e
  where e.business_id=p_business_id and e.id=any(p_employee_ids) and e.archived_at is null;
  if v_count<>cardinality(p_employee_ids) then
    raise exception 'One or more selected employees are unavailable in this business' using errcode='22023';
  end if;

  for v_employee in
    select e.id,e.primary_branch_id,e.department_id,e.department
    from public.employees e
    where e.business_id=p_business_id and e.id=any(p_employee_ids) and e.archived_at is null
    for update
  loop
    if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_employee.primary_branch_id,v_employee.department_id) then
      raise exception 'Employee management permission required for one or more selected employees' using errcode='42501';
    end if;

    if not p_keep_current_branch and p_branch_id is distinct from v_employee.primary_branch_id then
      update public.employees set department=null where id=v_employee.id and business_id=p_business_id;

      select a.id,a.valid_from,a.branch_id into v_assignment
      from public.employee_branch_assignments a
      where a.business_id=p_business_id and a.employee_id=v_employee.id
        and a.is_primary and a.valid_to is null
      order by a.created_at desc limit 1 for update;

      if p_branch_id is null then
        if v_assignment.id is not null then
          update public.employee_branch_assignments
             set valid_to=greatest(valid_from,current_date),notes='Moved to unassigned branch directory',assigned_by=v_actor
           where id=v_assignment.id;
        end if;
        update public.employees set primary_branch_id=null where id=v_employee.id and business_id=p_business_id;
      elsif v_assignment.id is not null and v_assignment.valid_from>=current_date then
        update public.employee_branch_assignments
           set branch_id=p_branch_id,notes='Branch changed through employee directory',assigned_by=v_actor
         where id=v_assignment.id;
        update public.employees set primary_branch_id=p_branch_id where id=v_employee.id and business_id=p_business_id;
      else
        perform public.assign_employee_to_branch(
          p_business_id,v_employee.id,p_branch_id,current_date,null,null,true,
          'Branch changed through employee directory'
        );
      end if;
    end if;

    v_target_department:=case when coalesce(p_keep_current_department,false) then v_employee.department else v_department end;
    if not coalesce(p_keep_current_department,false)
       or (not p_keep_current_branch and p_branch_id is distinct from v_employee.primary_branch_id) then
      update public.employees
         set department=v_target_department,updated_at=now()
       where id=v_employee.id and business_id=p_business_id;
    end if;

    v_moved:=v_moved+1;
  end loop;

  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employees.directory_group_changed','employee_group',null,
    jsonb_build_object('employee_ids',to_jsonb(p_employee_ids),'department',v_department,'branch_id',p_branch_id,
      'keep_current_branch',coalesce(p_keep_current_branch,false),
      'keep_current_department',coalesce(p_keep_current_department,false),'count',v_moved));

  return jsonb_build_object('moved_count',v_moved,'department',v_department,'branch_id',p_branch_id,
    'keep_current_branch',coalesce(p_keep_current_branch,false),
    'keep_current_department',coalesce(p_keep_current_department,false));
end;
$function$;

revoke all on function public.move_employees_to_group(uuid,uuid[],text,uuid,boolean,boolean) from public,anon;
grant execute on function public.move_employees_to_group(uuid,uuid[],text,uuid,boolean,boolean) to authenticated;
