begin;

create or replace function private.user_has_organisation_permission(
 p_organisation_id uuid,
 p_user_id uuid,
 p_permission_key text
) returns boolean
language sql stable security definer set search_path=''
as $function$
 select
  exists(select 1 from public.organisation_members om where om.organisation_id=p_organisation_id and om.user_id=p_user_id and om.role in ('owner','admin'))
  or exists(
   select 1 from public.organisation_member_role_assignments a
   join public.access_roles r on r.id=a.role_id and r.organisation_id=a.organisation_id
   join public.access_role_permissions rp on rp.role_id=r.id and rp.permission_key=p_permission_key
   where a.organisation_id=p_organisation_id and a.user_id=p_user_id and r.scope='organisation'
  );
$function$;

create table public.organisation_invitations (
 id uuid primary key default gen_random_uuid(),
 organisation_id uuid not null references public.organisations(id) on delete restrict,
 invited_email text not null check (invited_email=lower(btrim(invited_email))),
 role_id uuid,
 token_hash bytea not null unique check (octet_length(token_hash)=32),
 status text not null default 'pending' check (status in ('pending','accepted','revoked','expired')),
 invited_by uuid not null references auth.users(id) on delete restrict,
 accepted_by uuid references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '7 days'),
 accepted_at timestamptz,
 revoked_at timestamptz,
 constraint organisation_invitations_role_scope_fk foreign key (role_id,organisation_id)
  references public.access_roles(id,organisation_id) on delete restrict,
 constraint organisation_invitations_email_check check (char_length(invited_email) between 5 and 254)
);
create index organisation_invitations_org_status_idx on public.organisation_invitations(organisation_id,status,expires_at);
create unique index organisation_invitations_one_pending_email_idx on public.organisation_invitations(organisation_id,invited_email) where status='pending';
alter table public.organisation_invitations enable row level security;
revoke all on table public.organisation_invitations from public,anon,authenticated;

create or replace function public.invite_organisation_member(p_organisation_id uuid,p_email text,p_role_id uuid default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_user uuid:=auth.uid(); v_email text; v_role_owner boolean; v_permission text;
 v_token text; v_token_hash bytea; v_id uuid; v_expires timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_email:=lower(btrim(coalesce(p_email,'')));
 if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or char_length(v_email)>254 then raise exception 'Enter a valid invitation email address' using errcode='22023'; end if;
 if not private.user_has_organisation_permission(p_organisation_id,v_user,'organisation.members.manage') then raise exception 'Organisation member-management permission required' using errcode='42501'; end if;
 select exists(select 1 from public.organisation_members where organisation_id=p_organisation_id and user_id=v_user and role='owner') into v_role_owner;
 if p_role_id is not null then
  if not exists(select 1 from public.access_roles r where r.id=p_role_id and r.organisation_id=p_organisation_id and r.scope='organisation' and not r.is_system_template and not r.is_protected) then raise exception 'Select a custom role belonging to this organisation' using errcode='22023'; end if;
  if not v_role_owner then
   for v_permission in select permission_key from public.access_role_permissions where role_id=p_role_id loop
    if not private.user_has_organisation_permission(p_organisation_id,v_user,v_permission) then raise exception 'You cannot invite someone into permissions you do not hold: %',v_permission using errcode='42501'; end if;
   end loop;
  end if;
 end if;
 if exists(select 1 from public.organisation_members om join auth.users u on u.id=om.user_id where om.organisation_id=p_organisation_id and lower(u.email)=v_email) then raise exception 'This person is already an organisation member' using errcode='23505'; end if;
 update public.organisation_invitations set status='expired' where organisation_id=p_organisation_id and invited_email=v_email and status='pending' and expires_at<=now();
 if exists(select 1 from public.organisation_invitations where organisation_id=p_organisation_id and invited_email=v_email and status='pending' and expires_at>now()) then raise exception 'A pending invitation already exists for this email' using errcode='23505'; end if;
 v_token:=encode(extensions.gen_random_bytes(32),'hex');
 v_token_hash:=extensions.digest(convert_to(v_token,'UTF8'),'sha256');
 insert into public.organisation_invitations(organisation_id,invited_email,role_id,token_hash,invited_by) values(p_organisation_id,v_email,p_role_id,v_token_hash,v_user) returning id,expires_at into v_id,v_expires;
 insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_organisation_id,v_user,'organisation.member_invited','organisation_invitation',v_id,jsonb_build_object('email',v_email,'role_id',p_role_id,'expires_at',v_expires));
 return jsonb_build_object('invitation_id',v_id,'email',v_email,'expires_at',v_expires,'invitation_token',v_token);
end;
$function$;

create or replace function public.accept_organisation_invitation(p_invitation_token text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
 v_user uuid:=auth.uid(); v_email text; v_hash bytea; v_inv public.organisation_invitations%rowtype; v_member_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_invitation_token is null or p_invitation_token !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token' using errcode='22023'; end if;
 select lower(email) into v_email from auth.users where id=v_user and email_confirmed_at is not null;
 if v_email is null then raise exception 'Confirm your email address before accepting an invitation' using errcode='42501'; end if;
 v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
 select * into v_inv from public.organisation_invitations where token_hash=v_hash and status='pending' and expires_at>now() for update;
 if not found then raise exception 'Invitation is invalid, expired or already used' using errcode='22023'; end if;
 if v_inv.invited_email<>v_email then raise exception 'Invitation email does not match your verified account email' using errcode='42501'; end if;
 if not private.user_has_organisation_permission(v_inv.organisation_id,v_inv.invited_by,'organisation.members.manage') then raise exception 'The inviter no longer has permission to manage this organisation' using errcode='42501'; end if;
 if exists(select 1 from public.organisation_members where organisation_id=v_inv.organisation_id and user_id=v_user) then raise exception 'You are already an organisation member' using errcode='23505'; end if;
 if not exists(select 1 from public.organisations where id=v_inv.organisation_id and archived_at is null) then raise exception 'Organisation is no longer active' using errcode='55000'; end if;
 insert into public.organisation_members(organisation_id,user_id,role,added_by) values(v_inv.organisation_id,v_user,'member',v_inv.invited_by) returning id into v_member_id;
 if v_inv.role_id is not null then insert into public.organisation_member_role_assignments(organisation_id,user_id,role_id,assigned_by) values(v_inv.organisation_id,v_user,v_inv.role_id,v_inv.invited_by); end if;
 update public.organisation_invitations set status='accepted',accepted_by=v_user,accepted_at=now() where id=v_inv.id;
 insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(v_inv.organisation_id,v_user,'organisation.member_joined','organisation_member',v_member_id,jsonb_build_object('invitation_id',v_inv.id,'role_id',v_inv.role_id));
 return v_member_id;
end;
$function$;

create or replace function public.get_organisation_invitations(p_organisation_id uuid)
returns table(id uuid,invited_email text,role_id uuid,status text,invited_by uuid,created_at timestamptz,expires_at timestamptz)
language plpgsql stable security definer set search_path=''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_organisation_permission(p_organisation_id,auth.uid(),'organisation.members.manage') then raise exception 'Organisation member-management permission required' using errcode='42501'; end if;
 return query select i.id,i.invited_email,i.role_id,i.status,i.invited_by,i.created_at,i.expires_at from public.organisation_invitations i where i.organisation_id=p_organisation_id order by i.created_at desc;
end;
$function$;

create or replace function public.get_organisation_members(p_organisation_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_result jsonb;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not (private.user_has_organisation_permission(p_organisation_id,auth.uid(),'organisation.view') or private.user_has_organisation_permission(p_organisation_id,auth.uid(),'organisation.members.manage')) then raise exception 'Organisation member-view permission required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'user_id',m.user_id,'email',u.email,'role',m.role,'joined_at',m.created_at,
  'custom_roles',coalesce((select jsonb_agg(jsonb_build_object('role_id',r.id,'name',r.name) order by r.name)
   from public.organisation_member_role_assignments a join public.access_roles r on r.id=a.role_id and r.organisation_id=a.organisation_id
   where a.organisation_id=m.organisation_id and a.user_id=m.user_id),'[]'::jsonb)
 ) order by case m.role when 'owner' then 0 when 'admin' then 1 else 2 end,u.email),'[]'::jsonb)
 into v_result from public.organisation_members m join auth.users u on u.id=m.user_id where m.organisation_id=p_organisation_id;
 return v_result;
end;
$function$;

create or replace function public.revoke_organisation_invitation(p_organisation_id uuid,p_invitation_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_rows integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_organisation_permission(p_organisation_id,v_user,'organisation.members.manage') then raise exception 'Organisation member-management permission required' using errcode='42501'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
 update public.organisation_invitations set status='revoked',revoked_at=now() where id=p_invitation_id and organisation_id=p_organisation_id and status='pending';
 get diagnostics v_rows=row_count;
 if v_rows=1 then insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,reason) values(p_organisation_id,v_user,'organisation.invitation_revoked','organisation_invitation',p_invitation_id,btrim(p_reason)); end if;
 return v_rows=1;
end;
$function$;

create or replace function public.remove_organisation_member(p_organisation_id uuid,p_user_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_actor_role text; v_target_role text; v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_organisation_permission(p_organisation_id,v_actor,'organisation.members.manage') then raise exception 'Organisation member-management permission required' using errcode='42501'; end if;
 if p_user_id is null or p_user_id=v_actor then raise exception 'You cannot remove yourself or an unspecified member' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
 select role into v_actor_role from public.organisation_members where organisation_id=p_organisation_id and user_id=v_actor;
 select role into v_target_role from public.organisation_members where organisation_id=p_organisation_id and user_id=p_user_id;
 if v_target_role is null then return false; end if;
 if v_target_role='owner' then raise exception 'Organisation ownership cannot be removed' using errcode='42501'; end if;
 if v_actor_role<>'owner' and v_target_role='admin' then raise exception 'Only the organisation owner can remove an organisation admin' using errcode='42501'; end if;
 delete from public.organisation_member_role_assignments where organisation_id=p_organisation_id and user_id=p_user_id;
 delete from public.organisation_members where organisation_id=p_organisation_id and user_id=p_user_id;
 get diagnostics v_rows=row_count;
 if v_rows=1 then insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,reason,after_data) values(p_organisation_id,v_actor,'organisation.member_removed','organisation_member',null,btrim(p_reason),jsonb_build_object('removed_user_id',p_user_id,'removed_role',v_target_role)); end if;
 return v_rows=1;
end;
$function$;

create or replace function public.assign_organisation_role(p_organisation_id uuid,p_user_id uuid,p_role_id uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_actor_role text; v_target_role text; v_id uuid; v_permission text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_organisation_permission(p_organisation_id,v_actor,'organisation.members.manage') then raise exception 'Organisation member-management permission required' using errcode='42501'; end if;
 select role into v_actor_role from public.organisation_members where organisation_id=p_organisation_id and user_id=v_actor;
 select role into v_target_role from public.organisation_members where organisation_id=p_organisation_id and user_id=p_user_id;
 if v_target_role is null then raise exception 'Target user is not an organisation member' using errcode='22023'; end if;
 if v_target_role='owner' then raise exception 'Organisation ownership cannot be replaced by a custom role' using errcode='42501'; end if;
 if not exists(select 1 from public.access_roles where id=p_role_id and organisation_id=p_organisation_id and scope='organisation' and not is_system_template and not is_protected) then raise exception 'Organisation role does not belong to this organisation' using errcode='22023'; end if;
 if v_actor_role not in ('owner','admin') then
  for v_permission in select permission_key from public.access_role_permissions where role_id=p_role_id loop
   if not private.user_has_organisation_permission(p_organisation_id,v_actor,v_permission) then raise exception 'You cannot delegate permissions you do not hold: %',v_permission using errcode='42501'; end if;
  end loop;
 end if;
 insert into public.organisation_member_role_assignments(organisation_id,user_id,role_id,assigned_by) values(p_organisation_id,p_user_id,p_role_id,v_actor) returning id into v_id;
 insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,after_data) values(p_organisation_id,v_actor,'organisation.role_assigned','organisation_member_role',v_id,jsonb_build_object('user_id',p_user_id,'role_id',p_role_id));
 return v_id;
end;
$function$;

create or replace function public.create_organisation_role(p_organisation_id uuid,p_name text,p_description text,p_permission_keys text[])
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_user uuid:=auth.uid(); v_member_role text; v_id uuid; v_key text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_organisation_permission(p_organisation_id,v_user,'organisation.members.manage') then raise exception 'Organisation member-management permission required' using errcode='42501'; end if;
 select role into v_member_role from public.organisation_members where organisation_id=p_organisation_id and user_id=v_user;
 if p_name is null or char_length(btrim(p_name)) not between 2 and 80 then raise exception 'Role name is required' using errcode='22023'; end if;
 if coalesce(cardinality(p_permission_keys),0)=0 then raise exception 'Select at least one permission' using errcode='22023'; end if;
 foreach v_key in array p_permission_keys loop
  if not exists(select 1 from public.access_permissions where permission_key=v_key and category='organisation') then raise exception 'Unknown organisation permission: %',v_key using errcode='22023'; end if;
  if v_member_role not in ('owner','admin') and not private.user_has_organisation_permission(p_organisation_id,v_user,v_key) then raise exception 'You cannot delegate permissions you do not hold: %',v_key using errcode='42501'; end if;
 end loop;
 insert into public.access_roles(organisation_id,name,scope,description,is_system_template,created_by) values(p_organisation_id,btrim(p_name),'organisation',nullif(btrim(p_description),''),false,v_user) returning id into v_id;
 insert into public.access_role_permissions(role_id,permission_key) select v_id,k from (select distinct unnest(p_permission_keys) k) p;
 insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,after_data) values(p_organisation_id,v_user,'organisation.role_created','organisation_role',v_id,jsonb_build_object('name',p_name,'permissions',p_permission_keys));
 return v_id;
end;
$function$;

revoke all on function private.user_has_organisation_permission(uuid,uuid,text) from public,anon,authenticated;
revoke all on function public.invite_organisation_member(uuid,text,uuid) from public,anon;
revoke all on function public.accept_organisation_invitation(text) from public,anon;
revoke all on function public.get_organisation_invitations(uuid) from public,anon;
revoke all on function public.get_organisation_members(uuid) from public,anon;
revoke all on function public.revoke_organisation_invitation(uuid,uuid,text) from public,anon;
revoke all on function public.remove_organisation_member(uuid,uuid,text) from public,anon;
revoke all on function public.assign_organisation_role(uuid,uuid,uuid) from public,anon;
revoke all on function public.create_organisation_role(uuid,text,text,text[]) from public,anon;
grant execute on function public.invite_organisation_member(uuid,text,uuid) to authenticated;
grant execute on function public.accept_organisation_invitation(text) to authenticated;
grant execute on function public.get_organisation_invitations(uuid) to authenticated;
grant execute on function public.get_organisation_members(uuid) to authenticated;
grant execute on function public.revoke_organisation_invitation(uuid,uuid,text) to authenticated;
grant execute on function public.remove_organisation_member(uuid,uuid,text) to authenticated;
grant execute on function public.assign_organisation_role(uuid,uuid,uuid) to authenticated;
grant execute on function public.create_organisation_role(uuid,text,text,text[]) to authenticated;

commit;