create or replace function public.restore_business_department(
  p_business_id uuid,
  p_department_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_branch_id uuid;
  v_name text;
  v_status text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  select branch_id,name,status into v_branch_id,v_name,v_status
  from public.departments
  where id=p_department_id and business_id=p_business_id
  for update;

  if not found then raise exception 'Department not found' using errcode='P0002'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'departments.manage',v_branch_id,p_department_id) then
    raise exception 'Department management permission required' using errcode='42501';
  end if;
  if v_status='active' then raise exception 'This department is already active' using errcode='22023'; end if;

  begin
    update public.departments set status='active',updated_at=now()
    where id=p_department_id and business_id=p_business_id;
  exception when unique_violation then
    raise exception 'A department with this name already exists in this location. Rename the existing department before restoring this one.' using errcode='23505';
  end;

  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,auth.uid(),'department.restored','department',p_department_id,jsonb_build_object('name',v_name));
end;
$function$;

create or replace function public.permanently_delete_business_department(
  p_business_id uuid,
  p_department_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_branch_id uuid;
  v_name text;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;

  select branch_id,name into v_branch_id,v_name
  from public.departments
  where id=p_department_id and business_id=p_business_id
  for update;

  if not found then raise exception 'Department not found' using errcode='P0002'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'departments.manage',v_branch_id,p_department_id) then
    raise exception 'Department management permission required' using errcode='42501';
  end if;
  if exists(select 1 from public.employees where business_id=p_business_id and department_id=p_department_id) then
    raise exception 'This department still has employees. Move them to another department or Unassigned, or archive the department instead.' using errcode='23503';
  end if;

  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,auth.uid(),'department.permanently_deleted','department',p_department_id,
    jsonb_build_object('name',v_name,'branch_id',v_branch_id));

  delete from public.departments where id=p_department_id and business_id=p_business_id;
end;
$function$;

revoke all on function public.restore_business_department(uuid,uuid) from public,anon;
revoke all on function public.permanently_delete_business_department(uuid,uuid) from public,anon;
grant execute on function public.restore_business_department(uuid,uuid) to authenticated;
grant execute on function public.permanently_delete_business_department(uuid,uuid) to authenticated;