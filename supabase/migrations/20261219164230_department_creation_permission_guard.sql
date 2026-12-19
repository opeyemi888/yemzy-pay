
create or replace function private.sync_employee_department_reference()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_enabled boolean;
  v_department_id uuid;
  v_department_name text;
  v_status text;
  v_actor uuid := coalesce(auth.uid(), new.created_by);
begin
  if new.primary_branch_id is not null then
    perform private.assert_business_entitlement(new.business_id,'business.branches',1);
    if not exists (
      select 1 from public.branches
      where id=new.primary_branch_id and business_id=new.business_id
        and status='active' and archived_at is null
    ) then
      raise exception 'The selected branch is not active in this business' using errcode='22023';
    end if;
  end if;

  select coalesce(is_enabled,false) into v_enabled
  from private.resolve_business_entitlement(new.business_id,'business.departments');

  if not coalesce(v_enabled,false) then
    new.department_id := null;
    return new;
  end if;

  if nullif(btrim(new.department),'') is null then
    new.department := null;
    new.department_id := null;
    return new;
  end if;

  select id,name,status into v_department_id,v_department_name,v_status
  from public.departments
  where business_id=new.business_id
    and branch_id is not distinct from new.primary_branch_id
    and lower(btrim(name))=lower(btrim(new.department))
  limit 1;

  if v_department_id is null then
    if not private.user_has_business_permission(new.business_id,auth.uid(),'departments.manage',new.primary_branch_id,null) then
      raise exception 'Department management permission is required to create a new department' using errcode='42501';
    end if;
    begin
      insert into public.departments(business_id,branch_id,name,created_by)
      values(new.business_id,new.primary_branch_id,btrim(new.department),v_actor)
      returning id,name into v_department_id,v_department_name;
    exception when unique_violation then
      select id,name,status into v_department_id,v_department_name,v_status
      from public.departments
      where business_id=new.business_id
        and branch_id is not distinct from new.primary_branch_id
        and lower(btrim(name))=lower(btrim(new.department))
      limit 1;
    end;
  elsif v_status <> 'active' then
    if not private.user_has_business_permission(new.business_id,auth.uid(),'departments.manage',new.primary_branch_id,v_department_id) then
      raise exception 'Department management permission is required to reactivate this department' using errcode='42501';
    end if;
    update public.departments
       set status='active',updated_at=now()
     where id=v_department_id and business_id=new.business_id
     returning id,name into v_department_id,v_department_name;
  end if;

  new.department_id := v_department_id;
  new.department := coalesce(v_department_name,btrim(new.department));
  return new;
end;
$function$;

revoke all on function private.sync_employee_department_reference() from public,anon,authenticated;
