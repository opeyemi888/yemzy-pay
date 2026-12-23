create or replace function public.delete_business_role(p_business_id uuid,p_role_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_before jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',null,null) then
    raise exception 'Role management permission required' using errcode='42501';
  end if;

  select jsonb_build_object('name',r.name,'scope',r.scope)
  into v_before
  from public.access_roles r
  where r.id=p_role_id and r.business_id=p_business_id
    and r.is_system_template=false and r.is_protected=false
  for update;

  if not found then raise exception 'Custom role not found or protected' using errcode='P0002'; end if;
  if exists(select 1 from public.business_member_role_assignments where business_id=p_business_id and role_id=p_role_id)
     or exists(select 1 from public.business_invitations where business_id=p_business_id and role_id=p_role_id) then
    raise exception 'This role is referenced by a team member or invitation history. Reassign members and revoke or retain invitations before deleting it.' using errcode='55000';
  end if;

  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,before_data
  ) values (p_business_id,v_actor,'role.deleted','role',p_role_id,v_before);

  delete from public.access_role_permissions where role_id=p_role_id;
  delete from public.access_roles where id=p_role_id and business_id=p_business_id;
  return true;
end;
$$;

revoke all on function public.delete_business_role(uuid,uuid) from public,anon;
grant execute on function public.delete_business_role(uuid,uuid) to authenticated;
