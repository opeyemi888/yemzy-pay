-- Prevent parent-organisation permissions from being granted through business roles.
-- Branch and department permissions remain valid business-level permissions.

create or replace function private.prevent_parent_organisation_permissions_in_business_roles()
returns trigger language plpgsql security definer set search_path=''
as $function$
begin
  if exists(select 1 from public.access_roles r where r.id=new.role_id and r.business_id is not null)
    and new.permission_key like 'organisation.%' then
    raise exception 'Parent-organisation permissions cannot be assigned to a business role'
      using errcode='42501';
  end if;
  return new;
end;
$function$;

drop trigger if exists prevent_parent_organisation_permissions_in_business_roles
  on public.access_role_permissions;

create trigger prevent_parent_organisation_permissions_in_business_roles
before insert or update of role_id,permission_key
on public.access_role_permissions
for each row execute function private.prevent_parent_organisation_permissions_in_business_roles();

create or replace function public.get_business_team_options(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_is_owner boolean; v_can_view boolean;
  v_can_manage_roles boolean; v_result jsonb;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  v_is_owner:=public.is_business_owner(p_business_id);
  v_can_view:=v_is_owner
    or private.user_has_any_business_permission(p_business_id,v_user,'team.view')
    or private.user_has_any_business_permission(p_business_id,v_user,'team.manage');
  if not v_can_view then raise exception 'Team viewing permission required' using errcode='42501'; end if;
  v_can_manage_roles:=v_is_owner
    or private.user_has_any_business_permission(p_business_id,v_user,'roles.manage');
  select jsonb_build_object(
    'roles',coalesce((select jsonb_agg(jsonb_build_object(
      'id',r.id,'name',r.name,'scope',r.scope,'description',r.description,
      'is_protected',r.is_protected,
      'permission_keys',coalesce((select jsonb_agg(rp.permission_key order by rp.permission_key)
        from public.access_role_permissions rp where rp.role_id=r.id),'[]'::jsonb)
    ) order by r.name) from public.access_roles r
      where r.business_id=p_business_id and r.is_system_template=false),'[]'::jsonb),
    'permissions',case when v_can_manage_roles then coalesce((
      select jsonb_agg(jsonb_build_object('permission_key',p.permission_key,
        'category',p.category,'description',p.description) order by p.category,p.permission_key)
      from public.access_permissions p
      where p.permission_key not like 'organisation.%'
        and (p.permission_key<>'employees.bulk_import.approve'
          or coalesce((select is_enabled from private.resolve_business_entitlement(
            p_business_id,'team.advanced_permissions')) ,false))
    ),'[]'::jsonb) else '[]'::jsonb end,
    'branches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name) order by b.name)
      from public.branches b where b.business_id=p_business_id and b.status='active'),'[]'::jsonb),
    'departments',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'name',d.name,'branch_id',d.branch_id) order by d.name)
      from public.departments d where d.business_id=p_business_id and d.status='active'),'[]'::jsonb),
    'can_manage_roles',v_can_manage_roles
  ) into v_result;
  return v_result;
end;
$function$;
