create table if not exists private.business_member_access_notes (
  business_id uuid not null references public.businesses(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  note text not null default '',
  updated_by uuid not null references auth.users(id),
  updated_at timestamptz not null default now(),
  primary key (business_id,user_id),
  constraint business_member_access_notes_length check (char_length(note)<=500)
);

alter table private.business_member_access_notes enable row level security;
revoke all on private.business_member_access_notes from anon, authenticated;

create or replace function public.set_business_member_access_note_v1(
  p_business_id uuid,p_user_id uuid,p_note text
) returns void
language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_note text:=btrim(coalesce(p_note,''));
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can write custom team responsibilities' using errcode='42501';
  end if;
  if p_user_id is null or p_user_id=v_actor then
    raise exception 'Choose a team member, not the owner' using errcode='22023';
  end if;
  if char_length(v_note)>500 then raise exception 'Custom responsibility note must be 500 characters or fewer' using errcode='22023'; end if;
  if not exists(select 1 from public.business_members
    where business_id=p_business_id and user_id=p_user_id and role<>'owner') then
    raise exception 'Target is not an active team member' using errcode='22023';
  end if;
  if v_note='' then
    delete from private.business_member_access_notes where business_id=p_business_id and user_id=p_user_id;
  else
    insert into private.business_member_access_notes(business_id,user_id,note,updated_by,updated_at)
    values(p_business_id,p_user_id,v_note,v_actor,now())
    on conflict(business_id,user_id) do update
      set note=excluded.note,updated_by=excluded.updated_by,updated_at=excluded.updated_at;
  end if;
  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,after_data
  ) values (
    p_business_id,v_actor,'team.member_custom_responsibility_updated',
    'business_member_access_note',p_user_id,
    jsonb_build_object('user_id',p_user_id,'note',case when v_note='' then null else v_note end)
  );
end;
$function$;

revoke all on function public.set_business_member_access_note_v1(uuid,uuid,text) from public,anon;
grant execute on function public.set_business_member_access_note_v1(uuid,uuid,text) to authenticated;

create or replace function public.get_business_team_workspace_v3(p_business_id uuid)
returns table(
  user_id uuid,display_name text,full_name text,phone_number text,email text,
  legacy_role text,permission_keys text[],scope text,branch_id uuid,department_id uuid,
  joined_at timestamptz,custom_access_note text
)
language plpgsql stable security definer set search_path=''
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
    coalesce(max(r.scope),'business'),min(a.branch_id::text)::uuid,min(a.department_id::text)::uuid,
    bm.created_at,case when public.is_business_owner(p_business_id) then max(n.note) else null::text end
  from public.business_members bm
  join auth.users u on u.id=bm.user_id
  left join public.profiles pr on pr.id=bm.user_id
  left join private.business_member_contact_details md on md.business_id=bm.business_id and md.user_id=bm.user_id
  left join public.business_member_role_assignments a on a.business_id=bm.business_id and a.user_id=bm.user_id
  left join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
  left join public.access_role_permissions rp on rp.role_id=r.id
  left join private.business_member_access_notes n on n.business_id=bm.business_id and n.user_id=bm.user_id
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

revoke all on function public.get_business_team_workspace_v3(uuid) from public,anon;
grant execute on function public.get_business_team_workspace_v3(uuid) to authenticated;
