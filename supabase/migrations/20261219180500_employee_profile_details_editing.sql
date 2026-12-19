
create or replace function public.update_employee_directory_details(
  p_business_id uuid,
  p_employee_id uuid,
  p_full_name text,
  p_email text,
  p_phone text,
  p_job_title text,
  p_department_name text,
  p_branch_id uuid,
  p_employment_type text,
  p_start_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_current_branch uuid;
  v_current_department uuid;
  v_assignment record;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_full_name is null or char_length(btrim(p_full_name)) not between 2 and 150 then
    raise exception 'Employee name must contain between 2 and 150 characters' using errcode='22023';
  end if;
  if p_employment_type not in ('full-time','part-time','contract') then
    raise exception 'Choose a valid employment type' using errcode='22023';
  end if;

  select primary_branch_id,department_id into v_current_branch,v_current_department
  from public.employees
  where id=p_employee_id and business_id=p_business_id and archived_at is null
  for update;
  if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;

  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_current_branch,v_current_department) then
    raise exception 'Employee management permission required for this employee' using errcode='42501';
  end if;

  if p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active' and archived_at is null) then
      raise exception 'Choose an active branch belonging to this business' using errcode='22023';
    end if;
    if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',p_branch_id,null) then
      raise exception 'Employee management permission required for the destination branch' using errcode='42501';
    end if;
  end if;

  if p_branch_id is distinct from v_current_branch then
    update public.employees set department=null where id=p_employee_id and business_id=p_business_id;

    select a.id,a.valid_from,a.branch_id into v_assignment
    from public.employee_branch_assignments a
    where a.business_id=p_business_id and a.employee_id=p_employee_id
      and a.is_primary and a.valid_to is null
    order by a.created_at desc limit 1 for update;

    if p_branch_id is null then
      if v_assignment.id is not null then
        update public.employee_branch_assignments
           set valid_to=greatest(valid_from,current_date),notes='Moved to unassigned branch from employee profile',assigned_by=v_actor
         where id=v_assignment.id;
      end if;
      update public.employees set primary_branch_id=null where id=p_employee_id and business_id=p_business_id;
    elsif v_assignment.id is not null and v_assignment.valid_from>=current_date then
      update public.employee_branch_assignments
         set branch_id=p_branch_id,notes='Branch changed from employee profile',assigned_by=v_actor
       where id=v_assignment.id;
      update public.employees set primary_branch_id=p_branch_id where id=p_employee_id and business_id=p_business_id;
    else
      perform public.assign_employee_to_branch(
        p_business_id,p_employee_id,p_branch_id,current_date,null,null,true,
        'Branch changed from employee profile'
      );
    end if;
  end if;

  update public.employees
     set full_name=btrim(p_full_name),
         email=nullif(btrim(p_email),''),
         phone=nullif(btrim(p_phone),''),
         job_title=nullif(btrim(p_job_title),''),
         department=nullif(btrim(p_department_name),''),
         employment_type=p_employment_type,
         start_date=p_start_date,
         updated_at=now()
   where id=p_employee_id and business_id=p_business_id;

  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.directory_details_updated','employee',p_employee_id,
    jsonb_build_object('department',nullif(btrim(p_department_name),''),'branch_id',p_branch_id,'employment_type',p_employment_type));
end;
$function$;

revoke all on function public.update_employee_directory_details(uuid,uuid,text,text,text,text,text,uuid,text,date) from public,anon;
grant execute on function public.update_employee_directory_details(uuid,uuid,text,text,text,text,text,uuid,text,date) to authenticated;
