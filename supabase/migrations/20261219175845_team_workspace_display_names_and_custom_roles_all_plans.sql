alter table public.business_members
  add column if not exists display_name text;
alter table public.business_invitations
  add column if not exists display_name text;

alter table public.business_members
  drop constraint if exists business_members_display_name_length;
alter table public.business_members
  add constraint business_members_display_name_length
  check (display_name is null or char_length(btrim(display_name)) between 2 and 80);

alter table public.business_invitations
  drop constraint if exists business_invitations_display_name_length;
alter table public.business_invitations
  add constraint business_invitations_display_name_length
  check (display_name is null or char_length(btrim(display_name)) between 2 and 80);

create or replace function private.sync_invited_member_display_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted'
     and new.accepted_by is not null and new.display_name is not null then
    update public.business_members
       set display_name = new.display_name
     where business_id = new.business_id
       and user_id = new.accepted_by;
  end if;
  return new;
end;
$$;

drop trigger if exists sync_invited_member_display_name on public.business_invitations;
create trigger sync_invited_member_display_name
after update of status on public.business_invitations
for each row execute function private.sync_invited_member_display_name();

create or replace function public.invite_business_member(
  p_business_id uuid,
  p_email text,
  p_role_id uuid,
  p_branch_id uuid,
  p_department_id uuid,
  p_display_name text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
  v_name text := btrim(coalesce(p_display_name,''));
  v_invitation_id uuid;
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if char_length(v_name) not between 2 and 80 then
    raise exception 'Enter a team display name between 2 and 80 characters' using errcode='22023';
  end if;

  v_result := public.invite_business_member(
    p_business_id,p_email,p_role_id,p_branch_id,p_department_id
  );
  v_invitation_id := (v_result->>'invitation_id')::uuid;

  update public.business_invitations
     set display_name = v_name
   where id = v_invitation_id
     and business_id = p_business_id
     and invited_by = v_actor
     and status = 'pending';

  if not found then
    raise exception 'Invitation could not be labelled securely' using errcode='55000';
  end if;

  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,after_data
  ) values (
    p_business_id,v_actor,'team.member_display_name_set',
    'business_invitation',v_invitation_id,
    jsonb_build_object('display_name',v_name)
  );

  return v_result || jsonb_build_object('display_name',v_name);
end;
$$;

revoke all on function public.invite_business_member(uuid,text,uuid,uuid,uuid,text) from public, anon;
grant execute on function public.invite_business_member(uuid,text,uuid,uuid,uuid,text) to authenticated;

create or replace function public.get_business_invitation_preview(p_invitation_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_hash bytea;
  v_invite public.business_invitations%rowtype;
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if p_invitation_token is null
     or char_length(p_invitation_token) <> 64
     or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;

  v_hash := extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select * into v_invite
  from public.business_invitations
  where token_hash = v_hash;

  if not found then
    raise exception 'Invitation is invalid or has already been used' using errcode='22023';
  end if;
  if v_invite.status <> 'pending' then
    return jsonb_build_object('status',v_invite.status,'expires_at',v_invite.expires_at);
  end if;
  if v_invite.expires_at <= now() then
    return jsonb_build_object('status','expired','expires_at',v_invite.expires_at);
  end if;

  select jsonb_build_object(
    'status','pending',
    'business_name',b.name,
    'display_name',coalesce(v_invite.display_name,'Team member'),
    'invited_email',v_invite.invited_email,
    'role_name',r.name,
    'scope',r.scope,
    'inviter_name',coalesce(nullif(btrim(pr.full_name),''),'Business owner'),
    'expires_at',v_invite.expires_at
  ) into v_result
  from public.businesses b
  join public.access_roles r
    on r.id = v_invite.role_id and r.business_id = v_invite.business_id
  left join public.profiles pr on pr.id = v_invite.invited_by
  where b.id = v_invite.business_id;

  if v_result is null then
    raise exception 'Invitation details are unavailable' using errcode='55000';
  end if;
  return v_result;
end;
$$;

revoke all on function public.get_business_invitation_preview(text) from public, anon;
grant execute on function public.get_business_invitation_preview(text) to authenticated;

create or replace function public.get_business_team_workspace(p_business_id uuid)
returns table(
  user_id uuid,
  display_name text,
  profile_name text,
  email text,
  legacy_role text,
  role_names text[],
  branch_ids uuid[],
  department_ids uuid[],
  joined_at timestamptz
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
    bm.user_id,
    coalesce(nullif(btrim(bm.display_name),''),case when bm.role='owner' then 'Business owner' else 'Team member' end),
    coalesce(nullif(btrim(pr.full_name),''),''),
    u.email::text,
    bm.role::text,
    coalesce(array_agg(distinct r.name) filter (where r.name is not null),array[]::text[]),
    coalesce(array_agg(distinct a.branch_id) filter (where a.branch_id is not null),array[]::uuid[]),
    coalesce(array_agg(distinct a.department_id) filter (where a.department_id is not null),array[]::uuid[]),
    bm.created_at
  from public.business_members bm
  join auth.users u on u.id=bm.user_id
  left join public.profiles pr on pr.id=bm.user_id
  left join public.business_member_role_assignments a
    on a.business_id=bm.business_id and a.user_id=bm.user_id
  left join public.access_roles r on r.id=a.role_id and r.business_id=a.business_id
  where bm.business_id=p_business_id
    and (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.view',a.branch_id,a.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.manage',a.branch_id,a.department_id)
    )
  group by bm.user_id,bm.display_name,bm.role,pr.full_name,u.email,bm.created_at
  order by case when bm.role='owner' then 0 else 1 end,bm.created_at,bm.user_id;
end;
$$;

revoke all on function public.get_business_team_workspace(uuid) from public, anon;
grant execute on function public.get_business_team_workspace(uuid) to authenticated;

create or replace function public.update_business_member_display_name(
  p_business_id uuid,
  p_user_id uuid,
  p_display_name text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_name text := btrim(coalesce(p_display_name,''));
  v_before text;
begin
  if v_actor is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can change team display names' using errcode='42501';
  end if;
  if p_user_id is null or p_user_id = v_actor then
    raise exception 'The owner profile name is managed through account settings' using errcode='22023';
  end if;
  if char_length(v_name) not between 2 and 80 then
    raise exception 'Enter a team display name between 2 and 80 characters' using errcode='22023';
  end if;

  select display_name into v_before
  from public.business_members
  where business_id=p_business_id and user_id=p_user_id and role<>'owner'
  for update;
  if not found then
    raise exception 'Team member not found' using errcode='P0002';
  end if;

  update public.business_members
     set display_name=v_name
   where business_id=p_business_id and user_id=p_user_id;

  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data
  ) values (
    p_business_id,v_actor,'team.member_display_name_changed',
    'business_member',p_user_id,
    jsonb_build_object('display_name',v_before),
    jsonb_build_object('display_name',v_name)
  );
  return true;
end;
$$;

revoke all on function public.update_business_member_display_name(uuid,uuid,text) from public, anon;
grant execute on function public.update_business_member_display_name(uuid,uuid,text) to authenticated;

update public.subscription_plan_entitlements e
set is_enabled = true, updated_at = now()
from public.subscription_plans p
where p.id=e.plan_id
  and p.plan_code in ('free','starter','professional','business')
  and e.feature_key='team.custom_roles';

insert into public.subscription_plan_entitlements(plan_id,feature_key,is_enabled,limit_value,config,updated_at)
select p.id,'team.custom_roles',true,null,'{}'::jsonb,now()
from public.subscription_plans p
where p.plan_code in ('free','starter','professional','business')
on conflict (plan_id,feature_key)
do update set is_enabled=true,updated_at=now();
