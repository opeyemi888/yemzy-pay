create or replace function public.get_business_invitations_workspace(p_business_id uuid)
returns table(
  id uuid,
  email text,
  display_name text,
  role_id uuid,
  role_name text,
  branch_id uuid,
  department_id uuid,
  status text,
  invited_by uuid,
  created_at timestamptz,
  expires_at timestamptz,
  accepted_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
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
  select
    i.id,
    i.invited_email,
    coalesce(i.display_name,'Team invitation'),
    i.role_id,
    r.name,
    i.branch_id,
    i.department_id,
    case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,
    i.invited_by,
    i.created_at,
    i.expires_at,
    i.accepted_at
  from public.business_invitations i
  join public.access_roles r on r.id=i.role_id and r.business_id=i.business_id
  where i.business_id=p_business_id
    and (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.view',i.branch_id,i.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.manage',i.branch_id,i.department_id)
    )
  order by i.created_at desc;
end;
$$;

revoke all on function public.get_business_invitations_workspace(uuid) from public, anon;
grant execute on function public.get_business_invitations_workspace(uuid) to authenticated;
