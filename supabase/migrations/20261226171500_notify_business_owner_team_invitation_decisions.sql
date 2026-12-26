create or replace function private.notify_business_owner_invitation_decision()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_owner_id uuid;
  v_business_name text;
  v_type text;
  v_title text;
  v_body text;
begin
  if tg_op<>'UPDATE'
     or old.status is not distinct from new.status
     or new.status not in ('accepted','rejected') then
    return new;
  end if;

  select b.created_by,b.name into v_owner_id,v_business_name
  from public.businesses b where b.id=new.business_id;

  if v_owner_id is null or v_owner_id=new.invited_by then
    return new;
  end if;

  if new.status='accepted' then
    v_type:='team_invitation_accepted';
    v_title:='Team invitation accepted';
    v_body:=coalesce(new.display_name,'The invited person')||
      ' accepted the invitation to join '||coalesce(v_business_name,'your business')||'.';
  else
    v_type:='team_invitation_rejected';
    v_title:='Team invitation declined';
    v_body:=coalesce(new.display_name,'The invited person')||
      ' declined the invitation to join '||coalesce(v_business_name,'your business')||'.';
  end if;

  perform private.create_user_notification(
    v_owner_id,new.business_id,v_type,v_title,v_body,
    jsonb_build_object('invitation_id',new.id,'decision',new.status,'invited_email',new.invited_email),
    'business_audit',new.id
  );
  return new;
end;
$function$;

drop trigger if exists notify_business_owner_invitation_decision on public.business_invitations;
create trigger notify_business_owner_invitation_decision
after update of status on public.business_invitations
for each row execute function private.notify_business_owner_invitation_decision();

create or replace function public.respond_to_business_invitation_v1(
  p_invitation_id uuid,
  p_decision text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_confirmed timestamptz;
  v_invite public.business_invitations%rowtype;
  v_business_name text;
  v_role_name text;
  v_role_protected boolean;
  v_seats bigint;
  v_member_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_decision not in ('accepted','rejected') then
    raise exception 'Choose accept or reject for this invitation' using errcode='22023';
  end if;
  select lower(email),email_confirmed_at into v_email,v_confirmed
  from auth.users where id=v_user;
  if v_email is null or v_confirmed is null then
    raise exception 'Verify your account email before responding to a team invitation' using errcode='42501';
  end if;

  select * into v_invite from public.business_invitations
  where id=p_invitation_id for update;
  if not found then raise exception 'Invitation not found' using errcode='P0002'; end if;
  if v_email is distinct from v_invite.invited_email then
    raise exception 'This invitation belongs to a different YEMZY PAY account' using errcode='42501';
  end if;
  if v_invite.status<>'pending' then
    return jsonb_build_object('status',v_invite.status,'invitation_id',v_invite.id);
  end if;
  if v_invite.expires_at<=now() then
    update public.business_invitations set status='expired' where id=v_invite.id;
    return jsonb_build_object('status','expired','invitation_id',v_invite.id);
  end if;
  if not exists(select 1 from public.business_members bm where bm.business_id=v_invite.business_id and bm.user_id=v_invite.invited_by)
     or (not public.is_business_owner(v_invite.business_id)
       and not private.user_has_business_permission(v_invite.business_id,v_invite.invited_by,'team.manage',v_invite.branch_id,v_invite.department_id)) then
    raise exception 'The person who sent this invitation no longer has permission to invite members' using errcode='42501';
  end if;

  select b.name,r.name,r.is_protected
  into v_business_name,v_role_name,v_role_protected
  from public.businesses b
  left join public.access_roles r on r.id=v_invite.role_id
  where b.id=v_invite.business_id;

  if p_decision='rejected' then
    update public.business_invitations set status='rejected',rejected_at=now()
    where id=v_invite.id;
    insert into private.business_platform_audit_log(
      business_id,actor_user_id,action,entity_type,entity_id,after_data
    ) values(
      v_invite.business_id,v_user,'team.invitation_rejected','business_invitation',v_invite.id,
      jsonb_build_object('invited_email',v_email,'role_id',v_invite.role_id)
    );
    perform private.create_user_notification(
      v_invite.invited_by,v_invite.business_id,'team_invitation_rejected',
      'Team invitation declined',
      coalesce(v_invite.display_name,'The invited person')||' declined the invitation to join '||coalesce(v_business_name,'your business')||'.',
      jsonb_build_object('invitation_id',v_invite.id,'decision','rejected'),
      'business_audit',v_invite.id
    );
    return jsonb_build_object('status','rejected','invitation_id',v_invite.id);
  end if;

  if v_invite.role_id is not null then
    if not exists(select 1 from public.access_roles r where r.id=v_invite.role_id and r.business_id=v_invite.business_id and not r.is_system_template) then
      raise exception 'The assigned role is no longer available. Contact the business owner.' using errcode='55000';
    end if;
    if coalesce(v_role_protected,false)=false then
      perform private.assert_business_entitlement(v_invite.business_id,'team.custom_roles',1);
    end if;
  end if;
  if exists(select 1 from public.business_members bm where bm.business_id=v_invite.business_id and bm.user_id=v_user) then
    raise exception 'You are already a member of this business' using errcode='23505';
  end if;

  perform 1 from public.businesses where id=v_invite.business_id for update;
  select
    (select count(*) from public.business_members where business_id=v_invite.business_id and role<>'owner')
    +(select count(*) from public.business_invitations where business_id=v_invite.business_id and status='pending' and expires_at>now())
  into v_seats;
  perform private.assert_business_entitlement(v_invite.business_id,'team.user_seats',v_seats);

  insert into public.business_members(business_id,user_id,role,added_by,display_name)
  values(v_invite.business_id,v_user,'manager',v_invite.invited_by,v_invite.display_name)
  returning id into v_member_id;

  if v_invite.role_id is not null then
    insert into public.business_member_role_assignments(
      business_id,user_id,role_id,branch_id,department_id,assigned_by
    ) values(
      v_invite.business_id,v_user,v_invite.role_id,v_invite.branch_id,v_invite.department_id,v_invite.invited_by
    );
  end if;

  update public.business_invitations
  set status='accepted',accepted_by=v_user,accepted_at=now()
  where id=v_invite.id;

  insert into private.business_member_contact_details(business_id,user_id,full_name,phone_number)
  select v_invite.business_id,v_user,d.full_name,d.phone_number
  from private.business_invitation_contact_details d
  where d.invitation_id=v_invite.id
  on conflict (business_id,user_id) do update
  set full_name=excluded.full_name,phone_number=excluded.phone_number;

  delete from private.business_invitation_contact_details where invitation_id=v_invite.id;

  insert into private.business_platform_audit_log(
    business_id,actor_user_id,action,entity_type,entity_id,after_data
  ) values(
    v_invite.business_id,v_user,'team.invitation_accepted','business_member',v_member_id,
    jsonb_build_object('invitation_id',v_invite.id,'role_id',v_invite.role_id,
      'branch_id',v_invite.branch_id,'department_id',v_invite.department_id)
  );

  return jsonb_build_object('status','accepted','business_id',v_invite.business_id,
    'membership_id',v_member_id,'invitation_id',v_invite.id);
end;
$function$;

revoke all on function private.notify_business_owner_invitation_decision() from public;
