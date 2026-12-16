create or replace function public.get_business_invitation_preview(p_invitation_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_hash bytea;
  v_invite public.business_invitations%rowtype;
  v_result jsonb;
begin
  if p_invitation_token is null
     or char_length(p_invitation_token)<>64
     or p_invitation_token !~ '^[0-9a-f]{64}$' then
    raise exception 'Invitation token is invalid' using errcode='22023';
  end if;
  v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
  select * into v_invite
  from public.business_invitations
  where token_hash=v_hash;
  if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
  if v_invite.status<>'pending' then
    return jsonb_build_object('status',v_invite.status,'expires_at',v_invite.expires_at);
  end if;
  if v_invite.expires_at<=now() then
    return jsonb_build_object('status','expired','expires_at',v_invite.expires_at);
  end if;
  select jsonb_build_object(
    'status','pending',
    'business_name',b.name,
    'invited_email',v_invite.invited_email,
    'role_name',r.name,
    'scope',r.scope,
    'inviter_name',coalesce(nullif(btrim(pr.full_name),''),u.email),
    'expires_at',v_invite.expires_at
  ) into v_result
  from public.businesses b
  join public.access_roles r on r.id=v_invite.role_id and r.business_id=v_invite.business_id
  join auth.users u on u.id=v_invite.invited_by
  left join public.profiles pr on pr.id=u.id
  where b.id=v_invite.business_id;
  if v_result is null then raise exception 'Invitation details are unavailable' using errcode='55000'; end if;
  return v_result;
end;
$function$;

create or replace function public.replace_business_member_role(
  p_business_id uuid,
  p_user_id uuid,
  p_role_id uuid,
  p_branch_id uuid default null,
  p_department_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_is_owner boolean;
  v_role_scope text;
  v_permission text;
  v_id uuid;
  v_before jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_user_id is null or p_user_id=v_actor then
    raise exception 'Select another existing team member' using errcode='22023';
  end if;
  v_is_owner:=public.is_business_owner(p_business_id);
  if not v_is_owner and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',p_branch_id,p_department_id) then
    raise exception 'Role management permission required' using errcode='42501';
  end if;
  if not exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id) then
    raise exception 'Target user is not a member of this business' using errcode='22023';
  end if;
  if exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id and role='owner') then
    raise exception 'Business ownership cannot be changed through team role management' using errcode='42501';
  end if;
  select scope into v_role_scope
  from public.access_roles
  where id=p_role_id and business_id=p_business_id and is_system_template=false;
  if v_role_scope is null then raise exception 'Role does not belong to this business' using errcode='22023'; end if;
  if v_role_scope='business' and (p_branch_id is not null or p_department_id is not null) then
    raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023';
  end if;
  if v_role_scope='branch' and (p_branch_id is null or p_department_id is not null) then
    raise exception 'A branch role requires exactly one branch scope' using errcode='22023';
  end if;
  if v_role_scope='department' and p_department_id is null then
    raise exception 'A department role requires a department scope' using errcode='22023';
  end if;
  if p_branch_id is not null and not exists(
    select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active'
  ) then raise exception 'Invalid or inactive branch scope' using errcode='22023'; end if;
  if p_department_id is not null and not exists(
    select 1 from public.departments d
    where d.id=p_department_id and d.business_id=p_business_id and d.status='active'
      and (p_branch_id is null or d.branch_id is null or d.branch_id=p_branch_id)
  ) then raise exception 'Invalid department scope' using errcode='22023'; end if;

  if not v_is_owner then
    for v_permission in
      select permission_key from public.access_role_permissions where role_id=p_role_id
    loop
      if not private.user_has_business_permission(p_business_id,v_actor,v_permission,p_branch_id,p_department_id) then
        raise exception 'You cannot assign a permission you do not hold: %',v_permission using errcode='42501';
      end if;
    end loop;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'role_id',a.role_id,'branch_id',a.branch_id,'department_id',a.department_id
  )),'[]'::jsonb)
  into v_before
  from public.business_member_role_assignments a
  where a.business_id=p_business_id and a.user_id=p_user_id;

  if v_role_scope='business' then
    delete from public.business_member_role_assignments
    where business_id=p_business_id and user_id=p_user_id;
  elsif v_role_scope='branch' then
    delete from public.business_member_role_assignments a
    using public.access_roles old_role
    where a.role_id=old_role.id
      and a.business_id=p_business_id and a.user_id=p_user_id
      and (old_role.scope='business' or (old_role.scope='branch' and a.branch_id=p_branch_id));
  else
    delete from public.business_member_role_assignments a
    using public.access_roles old_role
    where a.role_id=old_role.id
      and a.business_id=p_business_id and a.user_id=p_user_id
      and (old_role.scope='business' or (old_role.scope='department' and a.department_id=p_department_id));
  end if;

  insert into public.business_member_role_assignments(
    business_id,user_id,role_id,branch_id,department_id,assigned_by
  ) values(p_business_id,p_user_id,p_role_id,p_branch_id,p_department_id,v_actor)
  returning id into v_id;

  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data
  ) values(
    p_business_id,v_actor,'team.member_role_replaced','business_member_role',v_id,v_before,
    jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id)
  );
  return v_id;
end;
$function$;

revoke all on function public.get_business_invitation_preview(text) from public;
grant execute on function public.get_business_invitation_preview(text) to anon,authenticated;
revoke all on function public.replace_business_member_role(uuid,uuid,uuid,uuid,uuid) from public,anon;
grant execute on function public.replace_business_member_role(uuid,uuid,uuid,uuid,uuid) to authenticated;
