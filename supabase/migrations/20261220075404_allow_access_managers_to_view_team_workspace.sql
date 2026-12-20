create or replace function public.get_business_team_workspace_v2(p_business_id uuid)
returns table(
  user_id uuid,display_name text,full_name text,phone_number text,email text,
  legacy_role text,permission_keys text[],scope text,branch_id uuid,department_id uuid,
  joined_at timestamptz
)
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.view')
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage')
     and not private.user_has_any_business_permission(p_business_id,v_user,'roles.manage') then
    raise exception 'Team viewing permission required' using errcode='42501';
  end if;
  return query
  select bm.user_id,
    coalesce(nullif(btrim(bm.display_name),''),case when bm.role='owner' then 'Business owner' else 'Team member' end),
    coalesce(nullif(btrim(md.full_name),''),nullif(btrim(pr.full_name),''),''),
    case when public.is_business_owner(p_business_id) then md.phone_number else null::text end,
    u.email::text,bm.role::text,
    coalesce(array_agg(distinct rp.permission_key) filter(where rp.permission_key is not null),array[]::text[]),
    coalesce(max(r.scope),'business'),min(a.branch_id::text)::uuid,min(a.department_id::text)::uuid,bm.created_at
  from public.business_members bm
  join auth.users u on u.id=bm.user_id
  left join public.profiles pr on pr.id=bm.user_id
  left join private.business_member_contact_details md on md.business_id=bm.business_id and md.user_id=bm.user_id
  left join public.business_member_role_assignments a on a.business_id=bm.business_id and a.user_id=bm.user_id
  left join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
  left join public.access_role_permissions rp on rp.role_id=r.id
  where bm.business_id=p_business_id and (
    public.is_business_owner(p_business_id)
    or private.user_has_business_permission(p_business_id,v_user,'team.view',a.branch_id,a.department_id)
    or private.user_has_business_permission(p_business_id,v_user,'team.manage',a.branch_id,a.department_id)
    or private.user_has_business_permission(p_business_id,v_user,'roles.manage',a.branch_id,a.department_id)
  )
  group by bm.user_id,bm.display_name,bm.role,md.full_name,md.phone_number,pr.full_name,u.email,bm.created_at
  order by case when bm.role='owner' then 0 else 1 end,bm.created_at,bm.user_id;
end;
$function$;

create or replace function public.get_business_invitations_workspace_v2(p_business_id uuid)
returns table(
  id uuid,email text,display_name text,full_name text,phone_number text,
  status text,created_at timestamptz,expires_at timestamptz
)
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.view')
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage')
     and not private.user_has_any_business_permission(p_business_id,v_user,'roles.manage') then
    raise exception 'Team viewing permission required' using errcode='42501';
  end if;
  return query
  select i.id,i.invited_email,coalesce(i.display_name,'Team invitation'),d.full_name,
    case when public.is_business_owner(p_business_id) then d.phone_number else null::text end,
    case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,
    i.created_at,i.expires_at
  from public.business_invitations i
  left join private.business_invitation_contact_details d on d.invitation_id=i.id
  where i.business_id=p_business_id and i.status<>'accepted'
    and (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.view',i.branch_id,i.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.manage',i.branch_id,i.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'roles.manage',i.branch_id,i.department_id)
    )
  order by i.created_at desc;
end;
$function$;
