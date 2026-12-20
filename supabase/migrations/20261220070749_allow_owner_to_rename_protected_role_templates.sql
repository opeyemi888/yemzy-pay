CREATE OR REPLACE FUNCTION public.update_business_role(p_business_id uuid, p_role_id uuid, p_name text, p_scope text, p_description text, p_permission_keys text[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor uuid:=auth.uid(); v_owner boolean; v_old_scope text;
  v_before jsonb; v_key text; v_name text:=btrim(coalesce(p_name,'')); v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  v_owner:=public.is_business_owner(p_business_id);
  if not v_owner and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',null,null) then
    raise exception 'Role management permission required' using errcode='42501';
  end if;
  if char_length(v_name) not between 2 and 80 then
    raise exception 'Role name must contain 2 to 80 characters' using errcode='22023';
  end if;
  if p_scope not in ('business','branch','department') then
    raise exception 'Invalid role scope' using errcode='22023';
  end if;
  if p_scope='branch' then perform private.assert_business_entitlement(p_business_id,'business.branches',1); end if;
  if p_scope='department' then perform private.assert_business_entitlement(p_business_id,'business.departments',1); end if;
  if coalesce(cardinality(p_permission_keys),0)=0 or array_position(p_permission_keys,null) is not null then
    raise exception 'Select at least one valid permission' using errcode='22023';
  end if;
  select scope into v_old_scope from public.access_roles
  where id=p_role_id and business_id=p_business_id
    and is_system_template=false for update;
  if not found then raise exception 'Custom role not found or protected' using errcode='P0002'; end if;
  perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1);
  if p_scope is distinct from v_old_scope and (
    exists(select 1 from public.business_member_role_assignments where business_id=p_business_id and role_id=p_role_id)
    or exists(select 1 from public.business_invitations where business_id=p_business_id and role_id=p_role_id and status='pending')
  ) then
    raise exception 'This role is already assigned or invited. Keep its scope unchanged, or create a new role for a different scope.' using errcode='55000';
  end if;
  foreach v_key in array p_permission_keys loop
    if not exists(select 1 from public.access_permissions
      where permission_key=v_key and permission_key not like 'organisation.%') then
      raise exception 'Unknown or unavailable business permission: %',v_key using errcode='22023';
    end if;
    if v_key='employees.bulk_import.approve' then
      perform private.assert_business_entitlement(p_business_id,'team.advanced_permissions',1);
      if p_scope<>'business' then
        raise exception 'Bulk import approval roles must be business-wide' using errcode='22023';
      end if;
    end if;
    if not v_owner and not private.user_has_business_permission(p_business_id,v_actor,v_key,null,null) then
      raise exception 'You cannot delegate a permission you do not hold: %',v_key using errcode='42501';
    end if;
  end loop;
  select jsonb_build_object(
    'name',r.name,'scope',r.scope,'description',r.description,
    'permissions',coalesce((select jsonb_agg(rp.permission_key order by rp.permission_key)
      from public.access_role_permissions rp where rp.role_id=r.id),'[]'::jsonb)
  ) into v_before from public.access_roles r where r.id=p_role_id;
  update public.access_roles
  set name=v_name,scope=p_scope,description=nullif(btrim(coalesce(p_description,'')),''),
      updated_at=now()
  where id=p_role_id and business_id=p_business_id;
  delete from public.access_role_permissions where role_id=p_role_id;
  insert into public.access_role_permissions(role_id,permission_key)
  select p_role_id,k from (select distinct unnest(p_permission_keys) k) x;
  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data
  ) values(p_business_id,v_actor,'role.updated','role',p_role_id,v_before,
    jsonb_build_object('name',v_name,'scope',p_scope,'description',p_description,'permissions',p_permission_keys));
  return p_role_id;
end;
$function$;