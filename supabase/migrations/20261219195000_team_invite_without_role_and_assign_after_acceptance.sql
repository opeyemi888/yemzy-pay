-- Allow invitations to be accepted before a role is assigned.
-- Members without an assignment receive no business permissions.

alter table public.business_invitations alter column role_id drop not null;

create or replace function public.invite_business_member(
  p_business_id uuid,p_email text,p_role_id uuid,p_branch_id uuid,
  p_department_id uuid,p_display_name text
)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid();
  v_email text:=lower(btrim(coalesce(p_email,'')));
  v_name text:=nullif(btrim(coalesce(p_display_name,'')),'');
  v_scope text; v_permission text; v_token text; v_hash bytea;
  v_invitation_id uuid; v_expires timestamptz; v_seats bigint;
  v_owner boolean;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or char_length(v_email)>254 then
    raise exception 'Enter a valid invitation email address' using errcode='22023';
  end if;
  if v_name is null or char_length(v_name) not between 2 and 80 then
    raise exception 'Enter a team display name between 2 and 80 characters' using errcode='22023';
  end if;
  v_owner:=public.is_business_owner(p_business_id);
  perform 1 from public.businesses where id=p_business_id for update;
  if not found then raise exception 'Business not found' using errcode='P0002'; end if;
  if not v_owner and not private.user_has_business_permission(p_business_id,v_user,'team.manage',p_branch_id,p_department_id) then
    raise exception 'Team management permission required' using errcode='42501';
  end if;

  if p_role_id is null then
    if p_branch_id is not null or p_department_id is not null then
      raise exception 'A scope requires a role assignment' using errcode='22023';
    end if;
  else
    select scope into v_scope from public.access_roles
    where id=p_role_id and business_id=p_business_id and is_system_template=false;
    if v_scope is null then raise exception 'Select a role belonging to this business' using errcode='22023'; end if;
    perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1);
    if v_scope='business' and (p_branch_id is not null or p_department_id is not null) then
      raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023';
    end if;
    if v_scope='branch' and (p_branch_id is null or p_department_id is not null) then
      raise exception 'A branch role requires exactly one branch' using errcode='22023';
    end if;
    if v_scope='department' and p_department_id is null then
      raise exception 'A department role requires a department' using errcode='22023';
    end if;
    if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then
      raise exception 'Branch does not belong to this business or is inactive' using errcode='22023';
    end if;
    if p_department_id is not null and not exists(select 1 from public.departments where id=p_department_id and business_id=p_business_id and status='active') then
      raise exception 'Department does not belong to this business or is inactive' using errcode='22023';
    end if;
    if not v_owner then
      for v_permission in select permission_key from public.access_role_permissions where role_id=p_role_id loop
        if not private.user_has_business_permission(p_business_id,v_user,v_permission,p_branch_id,p_department_id) then
          raise exception 'You cannot invite someone into permissions you do not hold: %',v_permission using errcode='42501';
        end if;
      end loop;
    end if;
  end if;

  if exists(select 1 from public.business_members bm join auth.users u on u.id=bm.user_id
    where bm.business_id=p_business_id and lower(u.email)=v_email) then
    raise exception 'This person is already a member of the business' using errcode='23505';
  end if;
  update public.business_invitations set status='expired'
  where business_id=p_business_id and invited_email=v_email and status='pending' and expires_at<=now();
  if exists(select 1 from public.business_invitations
    where business_id=p_business_id and invited_email=v_email and status='pending' and expires_at>now()) then
    raise exception 'A pending invitation already exists for this email' using errcode='23505';
  end if;
  select (select count(*) from public.business_members where business_id=p_business_id and role<>'owner')
    +(select count(*) from public.business_invitations where business_id=p_business_id and status='pending' and expires_at>now())
  into v_seats;
  perform private.assert_business_entitlement(p_business_id,'team.user_seats',v_seats+1);

  v_token:=encode(extensions.gen_random_bytes(32),'hex');
  v_hash:=extensions.digest(convert_to(v_token,'UTF8'),'sha256');
  insert into public.business_invitations(
    business_id,invited_email,role_id,branch_id,department_id,token_hash,invited_by,display_name
  ) values(p_business_id,v_email,p_role_id,p_branch_id,p_department_id,v_hash,v_user,v_name)
  returning id,expires_at into v_invitation_id,v_expires;
  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,after_data
  ) values(p_business_id,v_user,'team.member_invited','business_invitation',v_invitation_id,
    jsonb_build_object('email',v_email,'display_name',v_name,'role_id',p_role_id,
      'branch_id',p_branch_id,'department_id',p_department_id,'expires_at',v_expires));
  return jsonb_build_object('invitation_id',v_invitation_id,'email',v_email,
    'display_name',v_name,'expires_at',v_expires,'invitation_token',v_token);
end;
$function$;

revoke all on function public.invite_business_member(uuid,text,uuid,uuid,uuid,text) from public,anon;
grant execute on function public.invite_business_member(uuid,text,uuid,uuid,uuid,text) to authenticated;

create or replace function public.accept_business_invitation(p_invitation_token text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_user uuid:=auth.uid(); v_email text; v_confirmed timestamptz; v_hash bytea;
  v_invite public.business_invitations%rowtype; v_seats bigint; v_member_id uuid; v_business_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_invitation_token is null or char_length(p_invitation_token)<>64 or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;
  select lower(email),email_confirmed_at into v_email,v_confirmed from auth.users where id=v_user;
  if v_email is null or v_confirmed is null then
    raise exception 'Verify your account email before accepting a team invitation' using errcode='42501';
  end if;
  v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select business_id into v_business_id from public.business_invitations where token_hash=v_hash;
  if not found then raise exception 'Invitation token is unknown' using errcode='22023'; end if;
  perform 1 from public.businesses where id=v_business_id for update;
  if not found then raise exception 'Business not found' using errcode='P0002'; end if;
  select * into v_invite from public.business_invitations
  where token_hash=v_hash and business_id=v_business_id for update;
  if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
  if v_invite.role_id is not null and exists(select 1 from public.access_roles
    where id=v_invite.role_id and business_id=v_invite.business_id and not is_protected) then
    perform private.assert_business_entitlement(v_invite.business_id,'team.custom_roles',1);
  end if;
  if v_invite.status<>'pending' then raise exception 'Invitation is no longer pending' using errcode='55000'; end if;
  if v_invite.expires_at<=now() then
    update public.business_invitations set status='expired' where id=v_invite.id;
    return jsonb_build_object('status','expired','invitation_id',v_invite.id);
  end if;
  if v_email<>v_invite.invited_email then
    raise exception 'Sign in with the verified email address this invitation was sent to' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_invite.invited_by)
    or not private.user_has_business_permission(v_invite.business_id,v_invite.invited_by,'team.manage',v_invite.branch_id,v_invite.department_id) then
    raise exception 'The person who sent this invitation no longer has permission to invite members' using errcode='42501';
  end if;
  if exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_user) then
    raise exception 'You are already a member of this business' using errcode='23505';
  end if;
  select (select count(*) from public.business_members where business_id=v_invite.business_id and role<>'owner')
    +(select count(*) from public.business_invitations where business_id=v_invite.business_id and status='pending' and expires_at>now())
  into v_seats;
  perform private.assert_business_entitlement(v_invite.business_id,'team.user_seats',v_seats);
  insert into public.business_members(business_id,user_id,role,added_by,display_name)
  values(v_invite.business_id,v_user,'manager',v_invite.invited_by,v_invite.display_name)
  returning id into v_member_id;
  if v_invite.role_id is not null then
    insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
    values(v_invite.business_id,v_user,v_invite.role_id,v_invite.branch_id,v_invite.department_id,v_invite.invited_by);
  end if;
  update public.business_invitations set status='accepted',accepted_by=v_user,accepted_at=now() where id=v_invite.id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(v_invite.business_id,v_user,'team.invitation_accepted','business_member',v_member_id,
    jsonb_build_object('invitation_id',v_invite.id,'role_id',v_invite.role_id,
      'branch_id',v_invite.branch_id,'department_id',v_invite.department_id,
      'awaiting_role_assignment',v_invite.role_id is null));
  return jsonb_build_object('status','accepted','business_id',v_invite.business_id,
    'membership_id',v_member_id,'awaiting_role_assignment',v_invite.role_id is null);
end;
$function$;

create or replace function public.get_business_invitations_workspace(p_business_id uuid)
returns table(id uuid,email text,display_name text,role_id uuid,role_name text,
  branch_id uuid,department_id uuid,status text,invited_by uuid,
  created_at timestamptz,expires_at timestamptz,accepted_at timestamptz)
language plpgsql stable security definer set search_path=''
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
  select i.id,i.invited_email,coalesce(i.display_name,'Team invitation'),
    i.role_id,r.name,i.branch_id,i.department_id,
    case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end,
    i.invited_by,i.created_at,i.expires_at,i.accepted_at
  from public.business_invitations i
  left join public.access_roles r on r.id=i.role_id and r.business_id=i.business_id
  where i.business_id=p_business_id
    and (public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.view',i.branch_id,i.department_id)
      or private.user_has_business_permission(p_business_id,v_user,'team.manage',i.branch_id,i.department_id))
  order by i.created_at desc;
end;
$function$;
