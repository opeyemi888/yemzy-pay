create or replace function public.get_business_team(p_business_id uuid)
returns table(
  user_id uuid,
  email text,
  legacy_role text,
  role_id uuid,
  role_name text,
  scope text,
  branch_id uuid,
  department_id uuid,
  assigned_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if not public.is_business_owner(p_business_id)
    and not private.user_has_any_business_permission(p_business_id,v_user,'team.view')
    and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage') then
    raise exception 'Team viewing permission required' using errcode='42501';
  end if;
  return query
  select bm.user_id,u.email::text,bm.role::text,a.role_id,r.name::text,r.scope::text,a.branch_id,a.department_id,a.created_at
  from public.business_members bm
  join auth.users u on u.id=bm.user_id
  left join public.business_member_role_assignments a on a.business_id=bm.business_id and a.user_id=bm.user_id
  left join public.access_roles r on r.id=a.role_id
  where bm.business_id=p_business_id
    and (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.view',a.branch_id,a.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.manage',a.branch_id,a.department_id)
    )
  order by bm.created_at,bm.user_id,a.created_at;
end;
$function$;
