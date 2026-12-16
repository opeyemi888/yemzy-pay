-- Enforce branch/department scope on team visibility, revocation and member removal.
-- Require verified invitee email and a still-authorised inviter at acceptance time.

create or replace function public.accept_business_invitation(p_invitation_token text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_email text; v_email_confirmed timestamptz; v_hash bytea; v_invite public.business_invitations%rowtype; v_seats bigint; v_member_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_invitation_token is null or char_length(p_invitation_token)<>64 or p_invitation_token !~ '^[0-9a-f]{64}$' then raise exception 'Invitation token is invalid' using errcode='22023'; end if;
 select lower(email),email_confirmed_at into v_email,v_email_confirmed from auth.users where id=v_user;
 if v_email is null or v_email_confirmed is null then raise exception 'Verify your account email before accepting a team invitation' using errcode='42501'; end if;
 v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
 select * into v_invite from public.business_invitations where token_hash=v_hash for update;
 if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
 if v_invite.status<>'pending' then raise exception 'Invitation is no longer pending' using errcode='55000'; end if;
 if v_invite.expires_at<=now() then update public.business_invitations set status='expired' where id=v_invite.id; return jsonb_build_object('status','expired','invitation_id',v_invite.id); end if;
 if v_email<>v_invite.invited_email then raise exception 'Sign in with the verified email address this invitation was sent to' using errcode='42501'; end if;
 if not exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_invite.invited_by)
  or not private.user_has_business_permission(v_invite.business_id,v_invite.invited_by,'team.manage',v_invite.branch_id,v_invite.department_id) then
  raise exception 'The person who sent this invitation no longer has permission to invite members' using errcode='42501';
 end if;
 if exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_user) then raise exception 'You are already a member of this business' using errcode='23505'; end if;
 select (select count(*) from public.business_members where business_id=v_invite.business_id and role<>'owner')
  +(select count(*) from public.business_invitations where business_id=v_invite.business_id and status='pending' and expires_at>now()) into v_seats;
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
 left join public.access_roles r on r.id=a.role_id
 where bm.business_id=p_business_id and (public.is_business_owner(p_business_id)
  or private.user_has_business_permission(p_business_id,v_user,'team.view',a.branch_id,a.department_id)
  or private.user_has_business_permission(p_business_id,v_user,'team.manage',a.branch_id,a.department_id))
 order by bm.created_at,bm.user_id,a.created_at;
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
 where i.business_id=p_business_id and (public.is_business_owner(p_business_id)
  or private.user_has_business_permission(p_business_id,v_user,'team.view',i.branch_id,i.department_id)
  or private.user_has_business_permission(p_business_id,v_user,'team.manage',i.branch_id,i.department_id))
 order by i.created_at desc;
end; $$;

create or replace function public.revoke_business_invitation(p_business_id uuid,p_invitation_id uuid,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_status text; v_branch uuid; v_department uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select status,branch_id,department_id into v_status,v_branch,v_department from public.business_invitations where id=p_invitation_id and business_id=p_business_id for update;
 if not found then raise exception 'Invitation not found' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_user,'team.manage',v_branch,v_department) then raise exception 'Team management permission required for this invitation scope' using errcode='42501'; end if;
 if v_status<>'pending' then raise exception 'Only pending invitations can be revoked' using errcode='55000'; end if;
 update public.business_invitations set status='revoked',revoked_at=now() where id=p_invitation_id and business_id=p_business_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason) values(p_business_id,v_user,'team.invitation_revoked','business_invitation',p_invitation_id,nullif(btrim(p_reason),''));
end; $$;

create or replace function public.remove_business_member(p_business_id uuid,p_user_id uuid,p_reason text)
returns void language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_target_role text; v_has_assignments boolean;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 then raise exception 'Provide a reason of at least 8 characters' using errcode='22023'; end if;
 select role into v_target_role from public.business_members where business_id=p_business_id and user_id=p_user_id for update;
 if not found then raise exception 'Business member not found' using errcode='P0002'; end if;
 if v_target_role='owner' then raise exception 'Business ownership cannot be removed through team management' using errcode='42501'; end if;
 if not public.is_business_owner(p_business_id) then
  select exists(select 1 from public.business_member_role_assignments where business_id=p_business_id and user_id=p_user_id) into v_has_assignments;
  if not v_has_assignments or exists(select 1 from public.business_member_role_assignments a where a.business_id=p_business_id and a.user_id=p_user_id
   and not private.user_has_business_permission(p_business_id,v_actor,'team.manage',a.branch_id,a.department_id)) then
   raise exception 'You cannot remove a member outside your team-management scope' using errcode='42501';
  end if;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,reason)
 values(p_business_id,v_actor,'team.member_removed','business_member',p_user_id,jsonb_build_object('legacy_role',v_target_role),btrim(p_reason));
 update public.business_invitations set status='revoked',revoked_at=now() where business_id=p_business_id and invited_by=p_user_id and status='pending';
 delete from public.business_member_role_assignments where business_id=p_business_id and user_id=p_user_id;
 delete from public.business_members where business_id=p_business_id and user_id=p_user_id;
end; $$;
