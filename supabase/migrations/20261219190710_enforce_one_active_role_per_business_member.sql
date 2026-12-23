-- Each business member has one active reusable role assignment at a time.
-- Existing assignments were checked for duplicates before this index was added.

create unique index if not exists business_member_role_assignments_one_active_role_per_member_idx
on public.business_member_role_assignments(business_id,user_id);

create or replace function public.replace_business_member_role(
  p_business_id uuid,p_user_id uuid,p_role_id uuid,
  p_branch_id uuid default null,p_department_id uuid default null
)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_owner boolean; v_scope text; v_protected boolean;
  v_permission text; v_assignment_id uuid; v_before jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_user_id is null or p_user_id=v_actor then
    raise exception 'Select another existing team member' using errcode='22023';
  end if;
  v_owner:=public.is_business_owner(p_business_id);
  if not v_owner and not private.user_has_business_permission(
    p_business_id,v_actor,'roles.manage',p_branch_id,p_department_id
  ) then raise exception 'Role management permission required' using errcode='42501'; end if;
  if not exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id) then
    raise exception 'Target user is not a member of this business' using errcode='22023';
  end if;
  if exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id and role='owner') then
    raise exception 'Business ownership cannot be changed through team role management' using errcode='42501';
  end if;
  select scope,is_protected into v_scope,v_protected from public.access_roles
  where id=p_role_id and business_id=p_business_id and is_system_template=false;
  if v_scope is null then raise exception 'Role does not belong to this business' using errcode='22023'; end if;
  if not coalesce(v_protected,false) then perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1); end if;
  if v_scope='business' and (p_branch_id is not null or p_department_id is not null) then
    raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023';
  end if;
  if v_scope='branch' and (p_branch_id is null or p_department_id is not null) then
    raise exception 'A branch role requires exactly one branch scope' using errcode='22023';
  end if;
  if v_scope='department' and p_department_id is null then
    raise exception 'A department role requires a department scope' using errcode='22023';
  end if;
  if p_branch_id is not null and not exists(select 1 from public.branches
    where id=p_branch_id and business_id=p_business_id and status='active') then
    raise exception 'Invalid or inactive branch scope' using errcode='22023';
  end if;
  if p_department_id is not null and not exists(select 1 from public.departments d
    where d.id=p_department_id and d.business_id=p_business_id and d.status='active'
      and (p_branch_id is null or d.branch_id is null or d.branch_id=p_branch_id)) then
    raise exception 'Invalid department scope' using errcode='22023';
  end if;
  for v_permission in select permission_key from public.access_role_permissions where role_id=p_role_id loop
    if v_permission='employees.bulk_import.approve' then
      perform private.assert_business_entitlement(p_business_id,'team.advanced_permissions',1);
      if v_scope<>'business' then raise exception 'Bulk import approval roles must be business-wide' using errcode='22023'; end if;
    end if;
    if not v_owner and not private.user_has_business_permission(
      p_business_id,v_actor,v_permission,p_branch_id,p_department_id
    ) then raise exception 'You cannot assign a permission you do not hold: %',v_permission using errcode='42501'; end if;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object(
    'role_id',a.role_id,'branch_id',a.branch_id,'department_id',a.department_id
  )),'[]'::jsonb) into v_before
  from public.business_member_role_assignments a
  where a.business_id=p_business_id and a.user_id=p_user_id;
  delete from public.business_member_role_assignments where business_id=p_business_id and user_id=p_user_id;
  insert into public.business_member_role_assignments(
    business_id,user_id,role_id,branch_id,department_id,assigned_by
  ) values(p_business_id,p_user_id,p_role_id,p_branch_id,p_department_id,v_actor)
  returning id into v_assignment_id;
  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data
  ) values(p_business_id,v_actor,'team.member_role_replaced','business_member_role',v_assignment_id,v_before,
    jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id));
  return v_assignment_id;
end;
$function$;

revoke all on function public.replace_business_member_role(uuid,uuid,uuid,uuid,uuid) from public,anon;
grant execute on function public.replace_business_member_role(uuid,uuid,uuid,uuid,uuid) to authenticated;
