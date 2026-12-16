-- Business team invitation, acceptance, seat-limit and membership lifecycle foundation.
-- Invitations use one-time random bearer tokens stored only as SHA-256 hashes.
-- Invitation delivery remains an external/manual step until an email provider is connected.

create table public.business_invitations (
 id uuid primary key default gen_random_uuid(),
 business_id uuid not null references public.businesses(id) on delete cascade,
 invited_email text not null check (invited_email=lower(btrim(invited_email))),
 role_id uuid not null references public.access_roles(id) on delete restrict,
 branch_id uuid references public.branches(id) on delete restrict,
 department_id uuid references public.departments(id) on delete restrict,
 token_hash bytea not null unique,
 status text not null default 'pending' check (status in ('pending','accepted','revoked','expired')),
 invited_by uuid not null references auth.users(id) on delete restrict,
 accepted_by uuid references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '7 days'),
 accepted_at timestamptz,
 revoked_at timestamptz,
 constraint business_invitation_expiry_check check (expires_at>created_at),
 constraint business_invitation_acceptance_check check ((status='accepted' and accepted_by is not null and accepted_at is not null) or status<>'accepted')
);
create index business_invitations_business_status_idx on public.business_invitations(business_id,status,expires_at);
create unique index business_invitations_pending_email_unique on public.business_invitations(business_id,invited_email) where status='pending';
alter table public.business_invitations enable row level security;
revoke all on public.business_invitations from anon,authenticated;

create or replace function public.invite_business_member(p_business_id uuid,p_email text,p_role_id uuid,p_branch_id uuid default null,p_department_id uuid default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_email text; v_role_scope text; v_permission text; v_token text; v_token_hash bytea; v_invitation_id uuid; v_expires timestamptz; v_seats bigint; v_is_owner boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_email:=lower(btrim(coalesce(p_email,'')));
 if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or char_length(v_email)>254 then raise exception 'Enter a valid invitation email address' using errcode='22023'; end if;
 v_is_owner:=public.is_business_owner(p_business_id);
 if not v_is_owner and not private.user_has_business_permission(p_business_id,v_user,'team.manage',p_branch_id,p_department_id) then raise exception 'Team management permission required' using errcode='42501'; end if;
 select scope into v_role_scope from public.access_roles where id=p_role_id and business_id=p_business_id and is_system_template=false;
 if v_role_scope is null then raise exception 'Select a role belonging to this business' using errcode='22023'; end if;
 if v_role_scope='business' and (p_branch_id is not null or p_department_id is not null) then raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023'; end if;
 if v_role_scope='branch' and (p_branch_id is null or p_department_id is not null) then raise exception 'A branch role requires exactly one branch' using errcode='22023'; end if;
 if v_role_scope='department' and p_department_id is null then raise exception 'A department role requires a department' using errcode='22023'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then raise exception 'Branch does not belong to this business or is inactive' using errcode='22023'; end if;
 if p_department_id is not null and not exists(select 1 from public.departments where id=p_department_id and business_id=p_business_id and status='active') then raise exception 'Department does not belong to this business or is inactive' using errcode='22023'; end if;
 if not v_is_owner then
  for v_permission in select permission_key from public.access_role_permissions where role_id=p_role_id loop
   if not private.user_has_business_permission(p_business_id,v_user,v_permission,p_branch_id,p_department_id) then raise exception 'You cannot invite someone into permissions you do not hold: %',v_permission using errcode='42501'; end if;
  end loop;
 end if;
 if exists(select 1 from public.business_members bm join auth.users u on u.id=bm.user_id where bm.business_id=p_business_id and lower(u.email)=v_email) then raise exception 'This person is already a member of the business' using errcode='23505'; end if;
 update public.business_invitations set status='expired' where business_id=p_business_id and invited_email=v_email and status='pending' and expires_at<=now();
 if exists(select 1 from public.business_invitations where business_id=p_business_id and invited_email=v_email and status='pending' and expires_at>now()) then raise exception 'A pending invitation already exists for this email' using errcode='23505'; end if;
 select (select count(*) from public.business_members where business_id=p_business_id and role<>'owner')+(select count(*) from public.business_invitations where business_id=p_business_id and status='pending' and expires_at>now()) into v_seats;
 perform private.assert_business_entitlement(p_business_id,'team.user_seats',v_seats+1);
 v_token:=encode(extensions.gen_random_bytes(32),'hex');
 v_token_hash:=extensions.digest(convert_to(v_token,'UTF8'),'sha256');
 insert into public.business_invitations(business_id,invited_email,role_id,branch_id,department_id,token_hash,invited_by)
 values(p_business_id,v_email,p_role_id,p_branch_id,p_department_id,v_token_hash,v_user) returning id,expires_at into v_invitation_id,v_expires;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'team.member_invited','business_invitation',v_invitation_id,jsonb_build_object('email',v_email,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id,'expires_at',v_expires));
 return jsonb_build_object('invitation_id',v_invitation_id,'email',v_email,'expires_at',v_expires,'invitation_token',v_token);
end; $$;

create or replace function public.accept_business_invitation(p_invitation_token text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_email text; v_hash bytea; v_invite public.business_invitations%rowtype; v_seats bigint; v_member_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_invitation_token is null or char_length(p_invitation_token)<>64 or p_invitation_token !~ '^[0-9a-f]{64}$' then raise exception 'Invitation token is invalid' using errcode='22023'; end if;
 select lower(email) into v_email from auth.users where id=v_user;
 if v_email is null then raise exception 'Your account must have a confirmed email address' using errcode='42501'; end if;
 v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
 select * into v_invite from public.business_invitations where token_hash=v_hash for update;
 if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
 if v_invite.status<>'pending' then raise exception 'Invitation is no longer pending' using errcode='55000'; end if;
 if v_invite.expires_at<=now() then update public.business_invitations set status='expired' where id=v_invite.id; return jsonb_build_object('status','expired','invitation_id',v_invite.id); end if;
 if v_email<>v_invite.invited_email then raise exception 'Sign in with the email address this invitation was sent to' using errcode='42501'; end if;
 if exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_user) then raise exception 'You are already a member of this business' using errcode='23505'; end if;
 select (select count(*) from public.business_members where business_id=v_invite.business_id and role<>'owner')+(select count(*) from public.business_invitations where business_id=v_invite.business_id and status='pending' and expires_at>now()) into v_seats;
 perform private.assert_business_entitlement(v_invite.business_id,'team.user_seats',v_seats);
 insert into public.business_members(business_id,user_id,role,added_by) values(v_invite.business_id,v_user,'manager',v_invite.invited_by) returning id into v_member_id;
 insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
 values(v_invite.business_id,v_user,v_invite.role_id,v_invite.branch_id,v_invite.department_id,v_invite.invited_by);
 update public.business_invitations set status='accepted',accepted_by=v_user,accepted_at=now() where id=v_invite.id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(v_invite.business_id,v_user,'team.invitation_accepted','business_member',v_member_id,jsonb_build_object('invitation_id',v_invite.id,'role_id',v_invite.role_id,'branch_id',v_invite.branch_id,'department_id',v_invite.department_id));
 return jsonb_build_object('status','accepted','business_id',v_invite.business_id,'membership_id',v_member_id);
end; $$;

create or replace function public.get_business_team(p_business_id uuid)
returns table(user_id uuid,email text,legacy_role text,role_id uuid,role_name text,scope text,branch_id uuid,department_id uuid,assigned_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_user,'team.view') and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage') then raise exception 'Team viewing permission required' using errcode='42501'; end if;
 return query select bm.user_id,u.email,bm.role,a.role_id,r.name,r.scope,a.branch_id,a.department_id,a.created_at
 from public.business_members bm join auth.users u on u.id=bm.user_id
 left join public.business_member_role_assignments a on a.business_id=bm.business_id and a.user_id=bm.user_id
 left join public.access_roles r on r.id=a.role_id where bm.business_id=p_business_id order by bm.created_at,bm.user_id,a.created_at;
end; $$;

create or replace function public.get_business_invitations(p_business_id uuid)
returns table(id uuid,email text,role_id uuid,role_name text,branch_id uuid,department_id uuid,status text,invited_by uuid,created_at timestamptz,expires_at timestamptz,accepted_at timestamptz)
language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_user,'team.view') and not private.user_has_any_business_permission(p_business_id,v_user,'team.manage') then raise exception 'Team viewing permission required' using errcode='42501'; end if;
 return query select i.id,i.invited_email,i.role_id,r.name,i.branch_id,i.department_id,case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,
  i.invited_by,i.created_at,i.expires_at,i.accepted_at from public.business_invitations i join public.access_roles r on r.id=i.role_id
 where i.business_id=p_business_id order by i.created_at desc;
end; $$;

create or replace function public.revoke_business_invitation(p_business_id uuid,p_invitation_id uuid,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_status text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_user,'team.manage',null,null) then raise exception 'Team management permission required' using errcode='42501'; end if;
 select status into v_status from public.business_invitations where id=p_invitation_id and business_id=p_business_id for update;
 if not found then raise exception 'Invitation not found' using errcode='P0002'; end if;
 if v_status<>'pending' then raise exception 'Only pending invitations can be revoked' using errcode='55000'; end if;
 update public.business_invitations set status='revoked',revoked_at=now() where id=p_invitation_id and business_id=p_business_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason)
 values(p_business_id,v_user,'team.invitation_revoked','business_invitation',p_invitation_id,nullif(btrim(p_reason),''));
end; $$;

create or replace function public.remove_business_member(p_business_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_target_role text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'team.manage',null,null) then raise exception 'Team management permission required' using errcode='42501'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 then raise exception 'Provide a reason of at least 8 characters' using errcode='22023'; end if;
 select role into v_target_role from public.business_members where business_id=p_business_id and user_id=p_user_id for update;
 if not found then raise exception 'Business member not found' using errcode='P0002'; end if;
 if v_target_role='owner' then raise exception 'Business ownership cannot be removed through team management' using errcode='42501'; end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,reason)
 values(p_business_id,v_actor,'team.member_removed','business_member',p_user_id,jsonb_build_object('legacy_role',v_target_role),btrim(p_reason));
 delete from public.business_member_role_assignments where business_id=p_business_id and user_id=p_user_id;
 delete from public.business_members where business_id=p_business_id and user_id=p_user_id;
end; $$;

revoke all on function public.invite_business_member(uuid,text,uuid,uuid,uuid) from public,anon;
revoke all on function public.accept_business_invitation(text) from public,anon;
revoke all on function public.get_business_team(uuid) from public,anon;
revoke all on function public.get_business_invitations(uuid) from public,anon;
revoke all on function public.revoke_business_invitation(uuid,uuid,text) from public,anon;
revoke all on function public.remove_business_member(uuid,uuid,text) from public,anon;
grant execute on function public.invite_business_member(uuid,text,uuid,uuid,uuid) to authenticated;
grant execute on function public.accept_business_invitation(text) to authenticated;
grant execute on function public.get_business_team(uuid) to authenticated;
grant execute on function public.get_business_invitations(uuid) to authenticated;
grant execute on function public.revoke_business_invitation(uuid,uuid,text) to authenticated;
grant execute on function public.remove_business_member(uuid,uuid,text) to authenticated;
