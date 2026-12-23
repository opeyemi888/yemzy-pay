-- Keep parent-organisation permissions out of business roles and retire the old
-- pre-assigned invitation RPC. Branch and department permissions remain valid.

revoke all on function public.invite_business_member(uuid,text,uuid,uuid,uuid) from public,anon,authenticated;

create or replace function public.create_business_role(
  p_business_id uuid,p_name text,p_scope text,p_description text,p_permission_keys text[]
)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_id uuid; v_key text; v_owner boolean;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  v_owner:=public.is_business_owner(p_business_id);
  if not v_owner and not private.user_has_business_permission(p_business_id,v_user,'roles.manage',null,null) then
    raise exception 'Role management permission required' using errcode='42501';
  end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 80 then
    raise exception 'Role name is required' using errcode='22023';
  end if;
  if p_scope not in ('business','branch','department') then raise exception 'Invalid business role scope' using errcode='22023'; end if;
  if coalesce(cardinality(p_permission_keys),0)=0 or array_position(p_permission_keys,null) is not null then
    raise exception 'Select at least one valid permission' using errcode='22023';
  end if;
  perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1);
  foreach v_key in array p_permission_keys loop
    if not exists(select 1 from public.access_permissions where permission_key=v_key and permission_key not like 'organisation.%') then
      raise exception 'Unknown or unavailable business permission: %',v_key using errcode='22023';
    end if;
    if v_key='employees.bulk_import.approve' then
      perform private.assert_business_entitlement(p_business_id,'team.advanced_permissions',1);
      if p_scope<>'business' then raise exception 'Bulk import approval roles must be business-wide' using errcode='22023'; end if;
    end if;
    if not v_owner and not private.user_has_business_permission(p_business_id,v_user,v_key,null,null) then
      raise exception 'You cannot delegate a permission you do not hold: %',v_key using errcode='42501';
    end if;
  end loop;
  insert into public.access_roles(business_id,name,scope,description,created_by)
  values(p_business_id,btrim(p_name),p_scope,nullif(btrim(p_description),''),v_user) returning id into v_id;
  insert into public.access_role_permissions(role_id,permission_key)
  select v_id,k from (select distinct unnest(p_permission_keys) k) x;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_user,'role.created','role',v_id,
    jsonb_build_object('name',p_name,'scope',p_scope,'permissions',p_permission_keys));
  return v_id;
end;
$function$;

create or replace function public.update_business_role(
  p_business_id uuid,p_role_id uuid,p_name text,p_scope text,p_description text,p_permission_keys text[]
)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_owner boolean; v_old_scope text;
  v_before jsonb; v_key text; v_name text:=btrim(coalesce(p_name,'')); v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  v_owner:=public.is_business_owner(p_business_id);
  if not v_owner and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',null,null) then
    raise exception 'Role management permission required' using errcode='42501';
  end if;
  if char_length(v_name) not between 2 and 80 then raise exception 'Role name must contain 2 to 80 characters' using errcode='22023'; end if;
  if p_scope not in ('business','branch','department') then raise exception 'Invalid role scope' using errcode='22023'; end if;
  if coalesce(cardinality(p_permission_keys),0)=0 or array_position(p_permission_keys,null) is not null then
    raise exception 'Select at least one valid permission' using errcode='22023';
  end if;
  select scope into v_old_scope from public.access_roles
  where id=p_role_id and business_id=p_business_id and is_system_template=false and is_protected=false for update;
  if not found then raise exception 'Custom role not found or protected' using errcode='P0002'; end if;
  perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1);
  if p_scope is distinct from v_old_scope and (
    exists(select 1 from public.business_member_role_assignments where business_id=p_business_id and role_id=p_role_id)
    or exists(select 1 from public.business_invitations where business_id=p_business_id and role_id=p_role_id and status='pending')
  ) then
    raise exception 'This role is already assigned or invited. Keep its scope unchanged, or create a new role for a different scope.' using errcode='55000';
  end if;
  foreach v_key in array p_permission_keys loop
    if not exists(select 1 from public.access_permissions where permission_key=v_key and permission_key not like 'organisation.%') then
      raise exception 'Unknown or unavailable business permission: %',v_key using errcode='22023';
    end if;
    if v_key='employees.bulk_import.approve' then
      perform private.assert_business_entitlement(p_business_id,'team.advanced_permissions',1);
      if p_scope<>'business' then raise exception 'Bulk import approval roles must be business-wide' using errcode='22023'; end if;
    end if;
    if not v_owner and not private.user_has_business_permission(p_business_id,v_actor,v_key,null,null) then
      raise exception 'You cannot delegate a permission you do not hold: %',v_key using errcode='42501';
    end if;
  end loop;
  select jsonb_build_object('name',r.name,'scope',r.scope,'description',r.description,
    'permissions',coalesce((select jsonb_agg(rp.permission_key order by rp.permission_key)
      from public.access_role_permissions rp where rp.role_id=r.id),'[]'::jsonb))
  into v_before from public.access_roles r where r.id=p_role_id;
  update public.access_roles set name=v_name,scope=p_scope,
    description=nullif(btrim(coalesce(p_description,'')),''),updated_at=now()
  where id=p_role_id and business_id=p_business_id;
  delete from public.access_role_permissions where role_id=p_role_id;
  insert into public.access_role_permissions(role_id,permission_key)
  select p_role_id,k from (select distinct unnest(p_permission_keys) k) x;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
  values(p_business_id,v_actor,'role.updated','role',p_role_id,v_before,
    jsonb_build_object('name',v_name,'scope',p_scope,'description',p_description,'permissions',p_permission_keys));
  return p_role_id;
end;
$function$;
