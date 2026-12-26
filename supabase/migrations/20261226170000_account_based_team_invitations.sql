alter table public.business_invitations
  add column if not exists rejected_at timestamptz;

alter table public.business_invitations
  drop constraint if exists business_invitations_status_check;
alter table public.business_invitations
  add constraint business_invitations_status_check
  check (status = any (array['pending','accepted','rejected','revoked','expired']));

create index if not exists business_invitations_invited_email_status_idx
  on public.business_invitations (invited_email, status, expires_at);

create or replace function public.invite_business_member_v2(
  p_business_id uuid,
  p_email text,
  p_role_id uuid,
  p_branch_id uuid,
  p_department_id uuid,
  p_display_name text,
  p_full_name text,
  p_phone_number text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_email text := lower(btrim(coalesce(p_email,'')));
  v_display text := regexp_replace(btrim(coalesce(p_display_name,'')),'\s+',' ','g');
  v_full_name text := btrim(coalesce(p_full_name,''));
  v_phone text := regexp_replace(btrim(coalesce(p_phone_number,'')),'[[:space:]()-]','','g');
  v_invited_user uuid;
  v_confirmed_at timestamptz;
  v_result jsonb;
  v_invitation_id uuid;
  v_expires timestamptz;
  v_business_name text;
  v_role_name text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or char_length(v_email)>254 then
    raise exception 'Enter a valid registered YEMZY PAY email address' using errcode='22023';
  end if;
  if p_role_id is null then
    raise exception 'Choose the role this person is being invited to perform' using errcode='22023';
  end if;
  if char_length(v_display) not between 2 and 80 then
    raise exception 'Team position must contain 2 to 80 characters' using errcode='22023';
  end if;
  if char_length(v_full_name) not between 2 and 120 then
    raise exception 'Full name must contain 2 to 120 characters' using errcode='22023';
  end if;
  if v_phone ~ '^0[0-9]{10}$' then
    v_phone := '+234'||substr(v_phone,2);
  elsif v_phone ~ '^234[0-9]{10}$' then
    v_phone := '+'||v_phone;
  end if;
  if v_phone !~ '^\+[1-9][0-9]{7,14}$' then
    raise exception 'Enter a valid phone number with country code' using errcode='22023';
  end if;

  select id,email_confirmed_at into v_invited_user,v_confirmed_at
  from auth.users where lower(email)=v_email;
  if v_invited_user is null then
    raise exception 'This email is not registered with YEMZY PAY yet. Ask the person to create an account first.' using errcode='P0002';
  end if;
  if v_confirmed_at is null then
    raise exception 'The personnel must verify their YEMZY PAY email before you can invite them.' using errcode='42501';
  end if;

  v_result := public.invite_business_member(
    p_business_id,v_email,p_role_id,p_branch_id,p_department_id,v_display
  );
  v_invitation_id := (v_result->>'invitation_id')::uuid;
  v_expires := (v_result->>'expires_at')::timestamptz;

  insert into private.business_invitation_contact_details(invitation_id,full_name,phone_number)
  values(v_invitation_id,v_full_name,v_phone);

  select b.name,r.name into v_business_name,v_role_name
  from public.business_invitations i
  join public.businesses b on b.id=i.business_id
  left join public.access_roles r on r.id=i.role_id
  where i.id=v_invitation_id;

  insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload)
  values(
    v_invited_user,p_business_id,'team_invitation_received',
    'You have a YEMZY PAY team invitation',
    'You have been invited to join '||coalesce(v_business_name,'a business')||
      ' as '||coalesce(v_role_name,v_display)||'. Review the invitation in YEMZY PAY.',
    jsonb_build_object('invitation_id',v_invitation_id,'business_id',p_business_id)
  );

  return (v_result - 'invitation_token') ||
    jsonb_build_object('invitation_id',v_invitation_id,'email',v_email,'expires_at',v_expires);
end;
$function$;

create or replace function public.get_my_pending_business_invitations()
returns table(
  invitation_id uuid,
  business_id uuid,
  business_name text,
  inviter_name text,
  display_name text,
  full_name text,
  invited_email text,
  role_id uuid,
  role_name text,
  role_scope text,
  branch_id uuid,
  branch_name text,
  department_id uuid,
  department_name text,
  created_at timestamptz,
  expires_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_confirmed timestamptz;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select lower(u.email),u.email_confirmed_at into v_email,v_confirmed
  from auth.users u where u.id=v_user;
  if v_email is null or v_confirmed is null then
    raise exception 'Verify your YEMZY PAY email to view team invitations' using errcode='42501';
  end if;
  return query
  select i.id,i.business_id,b.name,
    coalesce(nullif(btrim(p.full_name),''),'Business owner'),
    coalesce(i.display_name,'Team member'),d.full_name,i.invited_email,
    i.role_id,r.name,r.scope,i.branch_id,br.name,i.department_id,dep.name,
    i.created_at,i.expires_at
  from public.business_invitations i
  join public.businesses b on b.id=i.business_id
  left join public.profiles p on p.id=i.invited_by
  left join private.business_invitation_contact_details d on d.invitation_id=i.id
  left join public.access_roles r on r.id=i.role_id
  left join public.branches br on br.id=i.branch_id
  left join public.departments dep on dep.id=i.department_id
  where i.invited_email=v_email and i.status='pending' and i.expires_at>now()
  order by i.created_at desc;
end;
$function$;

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
  v_inviter_name text;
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

  select b.name,coalesce(nullif(btrim(pr.full_name),''),'Business owner'),r.name,r.is_protected
  into v_business_name,v_inviter_name,v_role_name,v_role_protected
  from public.businesses b
  left join public.profiles pr on pr.id=v_invite.invited_by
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
    insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload)
    values(
      v_invite.invited_by,v_invite.business_id,'team_invitation_rejected',
      'Team invitation declined',
      coalesce(v_invite.display_name,'The invited person')||' declined the invitation to join '||coalesce(v_business_name,'your business')||'.',
      jsonb_build_object('invitation_id',v_invite.id,'decision','rejected')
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

  insert into public.user_notifications(user_id,business_id,notification_type,title,body,payload)
  values(
    v_invite.invited_by,v_invite.business_id,'team_invitation_accepted',
    'Team invitation accepted',
    coalesce(v_invite.display_name,'The invited person')||' accepted the invitation to join '||coalesce(v_business_name,'your business')||'.',
    jsonb_build_object('invitation_id',v_invite.id,'member_user_id',v_user,'decision','accepted')
  );

  return jsonb_build_object('status','accepted','business_id',v_invite.business_id,
    'membership_id',v_member_id,'invitation_id',v_invite.id);
end;
$function$;

revoke all on function public.get_my_pending_business_invitations() from public;
revoke all on function public.respond_to_business_invitation_v1(uuid,text) from public;
grant execute on function public.get_my_pending_business_invitations() to authenticated;
grant execute on function public.respond_to_business_invitation_v1(uuid,text) to authenticated;
grant execute on function public.invite_business_member_v2(uuid,text,uuid,uuid,uuid,text,text,text) to authenticated;
