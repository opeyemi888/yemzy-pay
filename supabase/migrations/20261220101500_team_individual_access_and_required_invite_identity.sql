create table private.business_invitation_contact_details (
  invitation_id uuid primary key references public.business_invitations(id) on delete cascade,
  full_name text not null check (char_length(btrim(full_name)) between 2 and 120),
  phone_number text not null check (phone_number ~ '^\+[1-9][0-9]{7,14}$'),
  created_at timestamptz not null default now()
);
create table private.business_member_contact_details (
  business_id uuid not null,
  user_id uuid not null,
  full_name text not null check (char_length(btrim(full_name)) between 2 and 120),
  phone_number text check (phone_number is null or phone_number ~ '^\+[1-9][0-9]{7,14}$'),
  created_at timestamptz not null default now(),
  primary key (business_id,user_id),
  foreign key (business_id,user_id)
    references public.business_members(business_id,user_id) on delete cascade
);
alter table private.business_invitation_contact_details enable row level security;
alter table private.business_member_contact_details enable row level security;
revoke all on private.business_invitation_contact_details from public, anon, authenticated;
revoke all on private.business_member_contact_details from public, anon, authenticated;

create unique index business_members_unique_team_display_name
on public.business_members (
  business_id,
  lower(regexp_replace(btrim(display_name), '\s+', ' ', 'g'))
)
where role <> 'owner' and display_name is not null;

insert into private.business_member_contact_details(business_id,user_id,full_name)
select bm.business_id,bm.user_id,btrim(pr.full_name)
from public.business_members bm
join public.profiles pr on pr.id=bm.user_id
where nullif(btrim(pr.full_name),'') is not null
on conflict (business_id,user_id) do nothing;

do $$
declare v_assignment record; v_new_role_id uuid;
begin
  for v_assignment in
    select a.business_id,a.user_id,a.role_id,a.branch_id,a.department_id,a.assigned_by,r.scope,r.description
    from public.business_member_role_assignments a
    join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
    where coalesce(r.description,'') <> 'YEMZY_INTERNAL_MEMBER_ACCESS_V1'
  loop
    insert into public.access_roles(business_id,name,scope,description,is_system_template,is_protected,created_by)
    values(v_assignment.business_id,'Member access '||v_assignment.user_id::text,
      v_assignment.scope,'YEMZY_INTERNAL_MEMBER_ACCESS_V1',false,true,v_assignment.assigned_by)
    returning id into v_new_role_id;
    insert into public.access_role_permissions(role_id,permission_key)
    select v_new_role_id,arp.permission_key from public.access_role_permissions arp
    where arp.role_id=v_assignment.role_id;
    update public.business_member_role_assignments set role_id=v_new_role_id
    where business_id=v_assignment.business_id and user_id=v_assignment.user_id and role_id=v_assignment.role_id;
  end loop;
end;
$$;

create or replace function public.invite_business_member_v2(
  p_business_id uuid,p_email text,p_role_id uuid,p_branch_id uuid,p_department_id uuid,
  p_display_name text,p_full_name text,p_phone_number text
) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare
  v_user uuid:=auth.uid();
  v_display text:=regexp_replace(btrim(coalesce(p_display_name,'')),'\s+',' ','g');
  v_full_name text:=btrim(coalesce(p_full_name,''));
  v_phone text:=regexp_replace(btrim(coalesce(p_phone_number,'')),'[[:space:]()-]','','g');
  v_email text:=lower(btrim(coalesce(p_email,'')));
  v_result jsonb; v_invitation_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if char_length(v_display) not between 2 and 80 then raise exception 'Team name must contain 2 to 80 characters' using errcode='22023'; end if;
  if char_length(v_full_name) not between 2 and 120 then raise exception 'Full name must contain 2 to 120 characters' using errcode='22023'; end if;
  if v_phone ~ '^0[0-9]{10}$' then v_phone:='+234'||substr(v_phone,2);
  elsif v_phone ~ '^234[0-9]{10}$' then v_phone:='+'||v_phone; end if;
  if v_phone !~ '^\+[1-9][0-9]{7,14}$' then raise exception 'Enter a valid phone number with country code' using errcode='22023'; end if;
  if p_role_id is not null or p_branch_id is not null or p_department_id is not null then
    raise exception 'Permissions are assigned individually after the person joins' using errcode='22023';
  end if;
  perform 1 from public.businesses where id=p_business_id for update;
  if not found then raise exception 'Business not found' using errcode='P0002'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_user,'team.manage',null,null) then
    raise exception 'Team management permission required' using errcode='42501';
  end if;
  if exists (
    select 1 from public.business_members bm where bm.business_id=p_business_id and bm.role<>'owner'
      and lower(regexp_replace(btrim(bm.display_name),'\s+',' ','g'))=lower(v_display)
  ) or exists (
    select 1 from public.business_invitations i where i.business_id=p_business_id
      and i.status='pending' and i.expires_at>now()
      and lower(regexp_replace(btrim(i.display_name),'\s+',' ','g'))=lower(v_display)
  ) then
    raise exception 'That team name is already in use. Choose another name, such as Manager 2.' using errcode='23505';
  end if;
  v_result:=public.invite_business_member(p_business_id,v_email,null::uuid,null::uuid,null::uuid,v_display);
  v_invitation_id:=(v_result->>'invitation_id')::uuid;
  insert into private.business_invitation_contact_details(invitation_id,full_name,phone_number)
  values(v_invitation_id,v_full_name,v_phone);
  return v_result||jsonb_build_object('full_name',v_full_name);
end;
$function$;

create or replace function public.accept_business_invitation_v2(p_invitation_token text)
returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_hash bytea; v_invitation_id uuid; v_result jsonb;
begin
  if p_invitation_token is null or char_length(p_invitation_token)<>64 or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;
  v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select id into v_invitation_id from public.business_invitations where token_hash=v_hash;
  if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
  v_result:=public.accept_business_invitation(p_invitation_token);
  if v_result->>'status'='accepted' then
    insert into private.business_member_contact_details(business_id,user_id,full_name,phone_number)
    select (v_result->>'business_id')::uuid,(v_result->>'membership_id')::uuid,d.full_name,d.phone_number
    from private.business_invitation_contact_details d where d.invitation_id=v_invitation_id
    on conflict (business_id,user_id) do update set full_name=excluded.full_name,phone_number=excluded.phone_number;
    delete from private.business_invitation_contact_details where invitation_id=v_invitation_id;
  end if;
  return v_result;
end;
$function$;

create or replace function public.get_business_invitation_preview(p_invitation_token text)
returns jsonb language plpgsql stable security definer set search_path to ''
as $function$
declare v_hash bytea; v_invite public.business_invitations%rowtype; v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_invitation_token is null or char_length(p_invitation_token)<>64 or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;
  v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select * into v_invite from public.business_invitations where token_hash=v_hash;
  if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
  if v_invite.status<>'pending' then return jsonb_build_object('status',v_invite.status,'expires_at',v_invite.expires_at); end if;
  if v_invite.expires_at<=now() then return jsonb_build_object('status','expired','expires_at',v_invite.expires_at); end if;
  select jsonb_build_object('status','pending','business_name',b.name,
    'display_name',coalesce(v_invite.display_name,'Team member'),'full_name',d.full_name,
    'phone_number',d.phone_number,'invited_email',v_invite.invited_email,
    'inviter_name',coalesce(nullif(btrim(pr.full_name),''),'Business owner'),
    'expires_at',v_invite.expires_at)
  into v_result
  from public.businesses b
  left join private.business_invitation_contact_details d on d.invitation_id=v_invite.id
  left join public.profiles pr on pr.id=v_invite.invited_by
  where b.id=v_invite.business_id;
  if v_result is null then raise exception 'Invitation details are unavailable' using errcode='55000'; end if;
  return v_result;
end;
$function$;

create or replace function public.get_business_team_workspace_v2(p_business_id uuid)
returns table(user_id uuid,display_name text,full_name text,phone_number text,email text,legacy_role text,
  permission_keys text[],scope text,branch_id uuid,department_id uuid,joined_at timestamptz)
language plpgsql stable security definer set search_path to ''
as $function$
declare v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.view')
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage') then
    raise exception 'Team viewing permission required' using errcode='42501';
  end if;
  return query
  select bm.user_id,coalesce(nullif(btrim(bm.display_name),''),case when bm.role='owner' then 'Business owner' else 'Team member' end),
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
  )
  group by bm.user_id,bm.display_name,bm.role,md.full_name,md.phone_number,pr.full_name,u.email,bm.created_at
  order by case when bm.role='owner' then 0 else 1 end,bm.created_at,bm.user_id;
end;
$function$;

create or replace function public.get_business_invitations_workspace_v2(p_business_id uuid)
returns table(id uuid,email text,display_name text,full_name text,phone_number text,status text,created_at timestamptz,expires_at timestamptz)
language plpgsql stable security definer set search_path to ''
as $function$
declare v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.view')
     and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage') then
    raise exception 'Team viewing permission required' using errcode='42501';
  end if;
  return query
  select i.id,i.invited_email,coalesce(i.display_name,'Team invitation'),d.full_name,
    case when public.is_business_owner(p_business_id) then d.phone_number else null::text end,
    case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,i.created_at,i.expires_at
  from public.business_invitations i
  left join private.business_invitation_contact_details d on d.invitation_id=i.id
  where i.business_id=p_business_id and i.status<>'accepted'
    and (public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.view',i.branch_id,i.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.manage',i.branch_id,i.department_id))
  order by i.created_at desc;
end;
$function$;

create or replace function public.set_business_member_access_v2(
  p_business_id uuid,p_user_id uuid,p_permission_keys text[],p_scope text default 'business',
  p_branch_id uuid default null,p_department_id uuid default null
) returns uuid language plpgsql security definer set search_path to ''
as $function$
declare
  v_actor uuid:=auth.uid();v_is_owner boolean;v_permission text;v_role_id uuid;
  v_assignment_id uuid;v_before jsonb;v_name text:='Member access '||p_user_id::text;
  v_keys text[]:=coalesce(p_permission_keys,array[]::text[]);
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_user_id is null or p_user_id=v_actor then raise exception 'Select another team member' using errcode='22023'; end if;
  v_is_owner:=public.is_business_owner(p_business_id);
  if not v_is_owner and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',p_branch_id,p_department_id) then
    raise exception 'Permission management authority required' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id and role<>'owner') then
    raise exception 'Target is not an active team member' using errcode='22023';
  end if;
  if p_scope not in ('business','branch','department') then raise exception 'Invalid access scope' using errcode='22023'; end if;
  if exists(select 1 from unnest(v_keys) k group by k having count(*)>1) or array_position(v_keys,null) is not null then
    raise exception 'Permission selection contains duplicates or invalid values' using errcode='22023';
  end if;
  if p_scope='business' and (p_branch_id is not null or p_department_id is not null) then
    raise exception 'Business-wide access cannot have a narrower scope' using errcode='22023';
  elsif p_scope='branch' then
    if p_branch_id is null or p_department_id is not null then raise exception 'Choose exactly one branch' using errcode='22023'; end if;
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then
      raise exception 'Selected branch is not active in this business' using errcode='22023';
    end if;
  elsif p_scope='department' then
    if p_department_id is null then raise exception 'Choose a department' using errcode='22023'; end if;
    perform private.assert_business_entitlement(p_business_id,'business.departments',1);
    if not exists(select 1 from public.departments d where d.id=p_department_id and d.business_id=p_business_id and d.status='active'
      and (p_branch_id is null or d.branch_id is null or d.branch_id=p_branch_id)) then
      raise exception 'Selected department is not active in this business or branch' using errcode='22023';
    end if;
  end if;
  foreach v_permission in array v_keys loop
    if not exists(select 1 from public.access_permissions where permission_key=v_permission and permission_key not like 'organisation.%') then
      raise exception 'Unknown or unavailable business permission: %',v_permission using errcode='22023';
    end if;
    if v_permission='employees.bulk_import.approve' then
      perform private.assert_business_entitlement(p_business_id,'team.advanced_permissions',1);
      if p_scope<>'business' then raise exception 'Bulk import approval must be business-wide' using errcode='22023'; end if;
    end if;
    if not v_is_owner and not private.user_has_business_permission(p_business_id,v_actor,v_permission,p_branch_id,p_department_id) then
      raise exception 'You cannot delegate a permission you do not hold: %',v_permission using errcode='42501';
    end if;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('role_id',a.role_id,'branch_id',a.branch_id,'department_id',a.department_id)),'[]'::jsonb)
  into v_before from public.business_member_role_assignments a where a.business_id=p_business_id and a.user_id=p_user_id;
  select r.id into v_role_id from public.business_member_role_assignments a
  join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
  where a.business_id=p_business_id and a.user_id=p_user_id
    and r.description='YEMZY_INTERNAL_MEMBER_ACCESS_V1' and r.name=v_name for update;
  if v_role_id is null then
    insert into public.access_roles(business_id,name,scope,description,is_system_template,is_protected,created_by)
    values(p_business_id,v_name,p_scope,'YEMZY_INTERNAL_MEMBER_ACCESS_V1',false,true,v_actor) returning id into v_role_id;
  else
    update public.access_roles set scope=p_scope,updated_at=now() where id=v_role_id and business_id=p_business_id;
  end if;
  delete from public.access_role_permissions where role_id=v_role_id;
  insert into public.access_role_permissions(role_id,permission_key) select v_role_id,k from unnest(v_keys) k;
  delete from public.business_member_role_assignments where business_id=p_business_id and user_id=p_user_id;
  insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
  values(p_business_id,p_user_id,v_role_id,p_branch_id,p_department_id,v_actor) returning id into v_assignment_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
  values(p_business_id,v_actor,'team.member_permissions_updated','business_member_access',v_assignment_id,v_before,
    jsonb_build_object('user_id',p_user_id,'scope',p_scope,'branch_id',p_branch_id,'department_id',p_department_id,'permission_keys',v_keys));
  return v_assignment_id;
end;
$function$;

revoke all on function public.invite_business_member(uuid,text,uuid,uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.accept_business_invitation(text) from public,anon,authenticated;
revoke all on function public.invite_business_member_v2(uuid,text,uuid,uuid,uuid,text,text,text) from public,anon;
grant execute on function public.invite_business_member_v2(uuid,text,uuid,uuid,uuid,text,text,text) to authenticated;
revoke all on function public.accept_business_invitation_v2(text) from public,anon;
grant execute on function public.accept_business_invitation_v2(text) to authenticated;
revoke all on function public.get_business_team_workspace_v2(uuid) from public,anon;
grant execute on function public.get_business_team_workspace_v2(uuid) to authenticated;
revoke all on function public.get_business_invitations_workspace_v2(uuid) from public,anon;
grant execute on function public.get_business_invitations_workspace_v2(uuid) to authenticated;
revoke all on function public.set_business_member_access_v2(uuid,uuid,text[],text,uuid,uuid) from public,anon;
grant execute on function public.set_business_member_access_v2(uuid,uuid,text[],text,uuid,uuid) to authenticated;
