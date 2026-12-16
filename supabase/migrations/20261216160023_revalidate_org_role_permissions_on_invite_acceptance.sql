create or replace function public.accept_organisation_invitation(p_invitation_token text)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_user uuid:=auth.uid(); v_email text; v_hash bytea; v_inv public.organisation_invitations%rowtype;
 v_member_id uuid; v_inviter_role text; v_permission text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_invitation_token is null or p_invitation_token !~ '^[0-9a-f]{64}$' then raise exception 'Invalid invitation token' using errcode='22023'; end if;
 select lower(email) into v_email from auth.users where id=v_user and email_confirmed_at is not null;
 if v_email is null then raise exception 'Confirm your email address before accepting an invitation' using errcode='42501'; end if;
 v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
 select * into v_inv from public.organisation_invitations where token_hash=v_hash and status='pending' and expires_at>now() for update;
 if not found then raise exception 'Invitation is invalid, expired or already used' using errcode='22023'; end if;
 if v_inv.invited_email<>v_email then raise exception 'Invitation email does not match your verified account email' using errcode='42501'; end if;
 select role into v_inviter_role from public.organisation_members where organisation_id=v_inv.organisation_id and user_id=v_inv.invited_by;
 if not private.user_has_organisation_permission(v_inv.organisation_id,v_inv.invited_by,'organisation.members.manage') then raise exception 'The inviter no longer has permission to manage this organisation' using errcode='42501'; end if;
 if v_inv.role_id is not null and coalesce(v_inviter_role,'') not in ('owner','admin') then
  for v_permission in select permission_key from public.access_role_permissions where role_id=v_inv.role_id loop
   if not private.user_has_organisation_permission(v_inv.organisation_id,v_inv.invited_by,v_permission) then raise exception 'The inviter no longer holds a permission assigned by this invitation: %',v_permission using errcode='42501'; end if;
  end loop;
 end if;
 if exists(select 1 from public.organisation_members where organisation_id=v_inv.organisation_id and user_id=v_user) then raise exception 'You are already an organisation member' using errcode='23505'; end if;
 if not exists(select 1 from public.organisations where id=v_inv.organisation_id and archived_at is null) then raise exception 'Organisation is no longer active' using errcode='55000'; end if;
 insert into public.organisation_members(organisation_id,user_id,role,added_by) values(v_inv.organisation_id,v_user,'member',v_inv.invited_by) returning id into v_member_id;
 if v_inv.role_id is not null then insert into public.organisation_member_role_assignments(organisation_id,user_id,role_id,assigned_by) values(v_inv.organisation_id,v_user,v_inv.role_id,v_inv.invited_by); end if;
 update public.organisation_invitations set status='accepted',accepted_by=v_user,accepted_at=now() where id=v_inv.id;
 insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id,after_data) values(v_inv.organisation_id,v_user,'organisation.member_joined','organisation_member',v_member_id,jsonb_build_object('invitation_id',v_inv.id,'role_id',v_inv.role_id));
 return v_member_id;
end;
$function$;