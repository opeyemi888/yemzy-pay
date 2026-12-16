-- Development plan enforcement hardening: team concurrency, feature gates and readiness.
-- Function definitions are the exact deployed Development versions.

CREATE OR REPLACE FUNCTION private.assert_user_can_create_additional_business(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_owned_count bigint; v_allowed boolean;
begin
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_user_id::text,0));
 select count(*) into v_owned_count from public.business_members where user_id=p_user_id and role='owner';
 if v_owned_count=0 then return; end if;

 select exists(
  select 1
  from public.business_members bm
  join public.business_subscriptions s on s.business_id=bm.business_id
  join public.subscription_plans p on p.id=s.plan_id
  left join public.subscription_plan_entitlements e on e.plan_id=p.id and e.feature_key='organisation.multiple_businesses'
  left join lateral (
   select o.* from public.business_entitlement_overrides o
   where o.business_id=bm.business_id and o.feature_key='organisation.multiple_businesses'
    and o.starts_at<=now() and (o.ends_at is null or o.ends_at>now())
   order by o.starts_at desc,o.created_at desc limit 1
  ) ov on true
  where bm.user_id=p_user_id and bm.role='owner'
   and s.status in ('trialing','active','past_due','paused')
   and (
    not p.entitlements_enforced
    or (coalesce(ov.is_enabled,e.is_enabled,false)=true
        and (coalesce(ov.limit_value,e.limit_value) is null
             or v_owned_count+1<=coalesce(ov.limit_value,e.limit_value)))
   )
 ) into v_allowed;

 if not coalesce(v_allowed,false) then
  raise exception 'Your current subscription does not allow creating another legal business. Add a separate branch under the existing business if it is the same legal entity.' using errcode='42501';
 end if;
end;
$function$


CREATE OR REPLACE FUNCTION public.invite_business_member(p_business_id uuid, p_email text, p_role_id uuid, p_branch_id uuid DEFAULT NULL::uuid, p_department_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_email text; v_role_scope text; v_permission text;
 v_token text; v_token_hash bytea; v_invitation_id uuid; v_expires timestamptz; v_seats bigint;
 v_is_owner boolean; v_role_is_protected boolean;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_email:=lower(btrim(coalesce(p_email,'')));
 if v_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or char_length(v_email)>254 then
  raise exception 'Enter a valid invitation email address' using errcode='22023';
 end if;
 v_is_owner:=public.is_business_owner(p_business_id);
perform 1 from public.businesses where id=p_business_id for update;
if not found then raise exception 'Business not found' using errcode='P0002'; end if;
 if not v_is_owner and not private.user_has_business_permission(p_business_id,v_user,'team.manage',p_branch_id,p_department_id) then
  raise exception 'Team management permission required' using errcode='42501';
 end if;
 select scope,is_protected into v_role_scope,v_role_is_protected from public.access_roles
 where id=p_role_id and business_id=p_business_id and is_system_template=false;
 if v_role_scope is null then raise exception 'Select a role belonging to this business' using errcode='22023'; end if;
if not coalesce(v_role_is_protected,false) then perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1); end if;
 if v_role_scope='business' and (p_branch_id is not null or p_department_id is not null) then raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023'; end if;
 if v_role_scope='branch' and (p_branch_id is null or p_department_id is not null) then raise exception 'A branch role requires exactly one branch' using errcode='22023'; end if;
 if v_role_scope='department' and p_department_id is null then raise exception 'A department role requires a department' using errcode='22023'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then raise exception 'Branch does not belong to this business or is inactive' using errcode='22023'; end if;
 if p_department_id is not null and not exists(select 1 from public.departments where id=p_department_id and business_id=p_business_id and status='active') then raise exception 'Department does not belong to this business or is inactive' using errcode='22023'; end if;
 if not v_is_owner then
  for v_permission in select permission_key from public.access_role_permissions where role_id=p_role_id loop
   if not private.user_has_business_permission(p_business_id,v_user,v_permission,p_branch_id,p_department_id) then
    raise exception 'You cannot invite someone into permissions you do not hold: %',v_permission using errcode='42501';
   end if;
  end loop;
 end if;
 if exists(select 1 from public.business_members bm join auth.users u on u.id=bm.user_id
  where bm.business_id=p_business_id and lower(u.email)=v_email) then
  raise exception 'This person is already a member of the business' using errcode='23505';
 end if;
 update public.business_invitations set status='expired'
 where business_id=p_business_id and invited_email=v_email and status='pending' and expires_at<=now();
 if exists(select 1 from public.business_invitations where business_id=p_business_id and invited_email=v_email and status='pending' and expires_at>now()) then
  raise exception 'A pending invitation already exists for this email' using errcode='23505';
 end if;
 select
  (select count(*) from public.business_members where business_id=p_business_id and role<>'owner')
  +(select count(*) from public.business_invitations where business_id=p_business_id and status='pending' and expires_at>now())
 into v_seats;
 perform private.assert_business_entitlement(p_business_id,'team.user_seats',v_seats+1);
 v_token:=encode(extensions.gen_random_bytes(32),'hex');
 v_token_hash:=extensions.digest(convert_to(v_token,'UTF8'),'sha256');
 insert into public.business_invitations(business_id,invited_email,role_id,branch_id,department_id,token_hash,invited_by)
 values(p_business_id,v_email,p_role_id,p_branch_id,p_department_id,v_token_hash,v_user)
 returning id,expires_at into v_invitation_id,v_expires;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'team.member_invited','business_invitation',v_invitation_id,
  jsonb_build_object('email',v_email,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id,'expires_at',v_expires));
 return jsonb_build_object('invitation_id',v_invitation_id,'email',v_email,'expires_at',v_expires,'invitation_token',v_token);
end; $function$


CREATE OR REPLACE FUNCTION public.accept_business_invitation(p_invitation_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid(); v_email text; v_email_confirmed timestamptz; v_hash bytea;
 v_invite public.business_invitations%rowtype; v_seats bigint; v_member_id uuid; v_business_id uuid;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_invitation_token is null or char_length(p_invitation_token)<>64 or p_invitation_token !~ '^[0-9a-f]{64}$' then raise exception 'Invitation token is invalid' using errcode='22023'; end if;
 select lower(email),email_confirmed_at into v_email,v_email_confirmed from auth.users where id=v_user;
 if v_email is null or v_email_confirmed is null then raise exception 'Verify your account email before accepting a team invitation' using errcode='42501'; end if;
 v_hash:=extensions.digest(convert_to(p_invitation_token,'UTF8'),'sha256');
 select business_id into v_business_id from public.business_invitations where token_hash=v_hash;
if not found then raise exception 'Invitation token is unknown' using errcode='22023'; end if;
perform 1 from public.businesses where id=v_business_id for update;
if not found then raise exception 'Business not found' using errcode='P0002'; end if;
select * into v_invite from public.business_invitations where token_hash=v_hash and business_id=v_business_id for update;
 if not found then raise exception 'Invitation is invalid or has already been used' using errcode='22023'; end if;
if exists(select 1 from public.access_roles where id=v_invite.role_id and business_id=v_invite.business_id and not is_protected) then
 perform private.assert_business_entitlement(v_invite.business_id,'team.custom_roles',1);
end if;
 if v_invite.status<>'pending' then raise exception 'Invitation is no longer pending' using errcode='55000'; end if;
 if v_invite.expires_at<=now() then update public.business_invitations set status='expired' where id=v_invite.id; return jsonb_build_object('status','expired','invitation_id',v_invite.id); end if;
 if v_email<>v_invite.invited_email then raise exception 'Sign in with the verified email address this invitation was sent to' using errcode='42501'; end if;
 if not exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_invite.invited_by)
  or not private.user_has_business_permission(v_invite.business_id,v_invite.invited_by,'team.manage',v_invite.branch_id,v_invite.department_id) then
  raise exception 'The person who sent this invitation no longer has permission to invite members' using errcode='42501';
 end if;
 if exists(select 1 from public.business_members where business_id=v_invite.business_id and user_id=v_user) then raise exception 'You are already a member of this business' using errcode='23505'; end if;
 select (select count(*) from public.business_members where business_id=v_invite.business_id and role<>'owner')
  +(select count(*) from public.business_invitations where business_id=v_invite.business_id and status='pending' and expires_at>now())
 into v_seats;
 perform private.assert_business_entitlement(v_invite.business_id,'team.user_seats',v_seats);
 insert into public.business_members(business_id,user_id,role,added_by) values(v_invite.business_id,v_user,'manager',v_invite.invited_by) returning id into v_member_id;
 insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
 values(v_invite.business_id,v_user,v_invite.role_id,v_invite.branch_id,v_invite.department_id,v_invite.invited_by);
 update public.business_invitations set status='accepted',accepted_by=v_user,accepted_at=now() where id=v_invite.id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(v_invite.business_id,v_user,'team.invitation_accepted','business_member',v_member_id,jsonb_build_object('invitation_id',v_invite.id,'role_id',v_invite.role_id,'branch_id',v_invite.branch_id,'department_id',v_invite.department_id));
 return jsonb_build_object('status','accepted','business_id',v_invite.business_id,'membership_id',v_member_id);
end; $function$


CREATE OR REPLACE FUNCTION public.assign_business_role(p_business_id uuid, p_user_id uuid, p_role_id uuid, p_branch_id uuid DEFAULT NULL::uuid, p_department_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid:=auth.uid(); v_role_scope text; v_role_is_protected boolean; v_id uuid; v_is_owner boolean; v_key text;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 v_is_owner:=public.is_business_owner(p_business_id);
 if not v_is_owner and not private.user_has_business_permission(p_business_id,v_actor,'roles.manage',null,null) then
  raise exception 'Role management permission required' using errcode='42501';
 end if;
 if not exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id) then
  raise exception 'Target user is not a member of this business' using errcode='22023';
 end if;
 if exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id and role='owner') then
  raise exception 'Business ownership cannot be replaced by a custom role' using errcode='42501';
 end if;
 select scope,is_protected into v_role_scope,v_role_is_protected from public.access_roles
 where id=p_role_id and business_id=p_business_id and is_system_template=false;
 if v_role_scope is null then raise exception 'Role does not belong to this business' using errcode='22023'; end if;
if not coalesce(v_role_is_protected,false) then perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1); end if;
 if v_role_scope='business' and (p_branch_id is not null or p_department_id is not null) then raise exception 'Business-wide roles cannot have narrower scope' using errcode='22023'; end if;
 if v_role_scope='branch' and (p_branch_id is null or p_department_id is not null) then raise exception 'A branch role requires exactly one branch scope' using errcode='22023'; end if;
 if v_role_scope='department' and p_department_id is null then raise exception 'A department role requires a department scope' using errcode='22023'; end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id) then raise exception 'Invalid branch scope' using errcode='22023'; end if;
 if p_department_id is not null and not exists(select 1 from public.departments where id=p_department_id and business_id=p_business_id) then raise exception 'Invalid department scope' using errcode='22023'; end if;
 if not v_is_owner then
  for v_key in select permission_key from public.access_role_permissions where role_id=p_role_id loop
   if not private.user_has_business_permission(p_business_id,v_actor,v_key,p_branch_id,p_department_id) then
    raise exception 'You cannot assign a role containing a permission you do not hold: %',v_key using errcode='42501';
   end if;
  end loop;
 end if;
 insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
 values(p_business_id,p_user_id,p_role_id,p_branch_id,p_department_id,v_actor)
 returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'role.assigned','business_member_role',v_id,jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id));
 return v_id;
end; $function$


CREATE OR REPLACE FUNCTION public.replace_business_member_role(p_business_id uuid, p_user_id uuid, p_role_id uuid, p_branch_id uuid DEFAULT NULL::uuid, p_department_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor uuid:=auth.uid();
  v_is_owner boolean;
  v_role_scope text;
  v_role_is_protected boolean;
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
  select scope,is_protected into v_role_scope,v_role_is_protected
  from public.access_roles
  where id=p_role_id and business_id=p_business_id and is_system_template=false;
  if v_role_scope is null then raise exception 'Role does not belong to this business' using errcode='22023'; end if;
if not coalesce(v_role_is_protected,false) then perform private.assert_business_entitlement(p_business_id,'team.custom_roles',1); end if;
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
$function$


CREATE OR REPLACE FUNCTION public.record_employee_lifecycle_event(p_business_id uuid, p_employee_id uuid, p_event_type text, p_effective_date date, p_details jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_actor uuid:=auth.uid();
  v_branch uuid;
  v_department uuid;
  v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
perform private.assert_business_entitlement(p_business_id,'employees.lifecycle_management',1);
  if p_event_type not in ('onboarding','offboarding','transfer','promotion','role_change','rehire','other') then
    raise exception 'Unsupported employee lifecycle event' using errcode='22023';
  end if;
  if p_effective_date is null then raise exception 'An effective date is required' using errcode='22023'; end if;
  if p_details is null or jsonb_typeof(p_details)<>'object' or octet_length(p_details::text)>10000 then
    raise exception 'Event details must be a JSON object no larger than 10 KB' using errcode='22023';
  end if;
  select e.primary_branch_id,e.department_id into v_branch,v_department
  from public.employees e
  where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null;
  if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.lifecycle.manage',v_branch,v_department) then
    raise exception 'Employee lifecycle management permission required' using errcode='42501';
  end if;
  insert into private.employee_lifecycle_events(business_id,employee_id,event_type,effective_date,details,created_by)
  values(p_business_id,p_employee_id,p_event_type,p_effective_date,p_details,v_actor)
  returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.lifecycle_event_recorded','employee_lifecycle_event',v_id,
    jsonb_build_object('employee_id',p_employee_id,'event_type',p_event_type,'effective_date',p_effective_date));
  return v_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.create_employee_leave_request(p_business_id uuid, p_employee_id uuid, p_leave_type text, p_starts_on date, p_ends_on date, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
perform private.assert_business_entitlement(p_business_id,'employees.leave_management',1);
  if p_leave_type not in ('annual','sick','casual','maternity','paternity','compassionate','unpaid','study','other') then raise exception 'Unsupported leave type' using errcode='22023'; end if;
  if p_starts_on is null or p_ends_on is null or p_ends_on<p_starts_on then raise exception 'A valid leave date range is required' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 1 and 2000 then raise exception 'A leave reason between 1 and 2000 characters is required' using errcode='22023'; end if;
  select e.primary_branch_id,e.department_id into v_branch,v_department
  from public.employees e
  where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null and e.status='active'
  for update;
  if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.leave.manage',v_branch,v_department) then
    raise exception 'Employee leave-management permission required' using errcode='42501';
  end if;
  if exists(select 1 from private.employee_leave_requests r
    where r.business_id=p_business_id and r.employee_id=p_employee_id
      and r.status in ('pending','approved')
      and daterange(r.starts_on,r.ends_on,'[]') && daterange(p_starts_on,p_ends_on,'[]')) then
    raise exception 'This leave period overlaps an existing pending or approved request' using errcode='23505';
  end if;
  insert into private.employee_leave_requests(business_id,employee_id,leave_type,starts_on,ends_on,reason,created_by)
  values(p_business_id,p_employee_id,p_leave_type,p_starts_on,p_ends_on,btrim(p_reason)) returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.leave_requested','employee_leave_request',v_id,
    jsonb_build_object('employee_id',p_employee_id,'leave_type',p_leave_type,'starts_on',p_starts_on,'ends_on',p_ends_on));
  return v_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.submit_payroll_for_approval(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_user uuid:=auth.uid();
 v_role text;
 v_run private.payroll_runs%rowtype;
 v_workflow public.business_payroll_workflows%rowtype;
 v_stage record;
 v_owner uuid;
 v_step_count integer:=0;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.submit',null,null) then raise exception 'Not authorised to submit payroll' using errcode='42501'; end if;
perform private.assert_business_entitlement(p_business_id,'payroll.approval_workflows',1);
 select * into v_run from private.payroll_runs where id=p_payroll_run_id and business_id=p_business_id for update;
 if not found or v_run.status<>'draft' then raise exception 'Only a draft payroll can be submitted' using errcode='55000'; end if;
 if v_run.is_sandbox then raise exception 'Development preview drafts cannot be submitted for real payroll approval' using errcode='42501'; end if;
 if not exists(select 1 from public.businesses where id=p_business_id and verification_status='verified') then
  raise exception 'Business verification is required' using errcode='42501';
 end if;

 select * into v_workflow from public.business_payroll_workflows
 where business_id=p_business_id and is_active
 order by version desc limit 1;

 if v_workflow.id is not null then
  for v_stage in
   select s.* from public.business_payroll_approval_stages s
   where s.workflow_id=v_workflow.id order by s.stage_order
  loop
   if v_stage.approver_role_id is not null then
    if (select count(distinct a.user_id) from public.business_member_role_assignments a
        where a.business_id=p_business_id and a.role_id=v_stage.approver_role_id)<v_stage.required_approvals then
      raise exception 'An approval stage no longer has enough assigned approvers' using errcode='55000';
    end if;
   elsif not exists(select 1 from public.business_members where business_id=p_business_id and user_id=v_stage.approver_user_id) then
    raise exception 'An approval stage approver is no longer a business member' using errcode='55000';
   end if;
   insert into public.payroll_run_approval_steps(
    business_id,payroll_run_id,stage_id,stage_order,status,assigned_user_id,required_approvals
   ) values(p_business_id,p_payroll_run_id,v_stage.id,v_stage.stage_order,'pending',v_stage.approver_user_id,v_stage.required_approvals);
   v_step_count:=v_step_count+1;
  end loop;
  if v_step_count=0 then raise exception 'The active payroll approval workflow has no stages' using errcode='55000'; end if;
  update private.payroll_runs
  set approval_workflow_id_snapshot=v_workflow.id,
      approval_allow_self_approval_snapshot=v_workflow.allow_self_approval,
      status='pending_approval',submitted_at=now(),updated_by=v_user,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id;
 else
  select user_id into v_owner from public.business_members where business_id=p_business_id and role='owner' limit 1;
  insert into public.payroll_run_approval_steps(
   business_id,payroll_run_id,stage_id,stage_order,status,assigned_user_id,required_approvals
  ) values(p_business_id,p_payroll_run_id,null,1,'pending',v_owner,1);
  update private.payroll_runs
  set approval_workflow_id_snapshot=null,approval_allow_self_approval_snapshot=true,
      status='pending_approval',submitted_at=now(),updated_by=v_user,updated_at=now()
  where id=p_payroll_run_id and business_id=p_business_id;
 end if;

 insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
 values(p_business_id,p_payroll_run_id,v_user,'submitted',
  jsonb_build_object('approval_workflow_id',v_workflow.id,'approval_stage_count',v_step_count));
 return jsonb_build_object('payroll_run_id',p_payroll_run_id,'status','pending_approval','approval_stage_count',v_step_count);
end;
$function$


CREATE OR REPLACE FUNCTION public.register_business_document(p_business_id uuid, p_document_scope text, p_employee_id uuid, p_branch_id uuid, p_document_type text, p_file_name text, p_storage_path text, p_mime_type text, p_file_size_bytes bigint, p_checksum_sha256 text DEFAULT NULL::text, p_expires_on date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_id uuid; v_used_mb bigint; v_requested_mb bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.can_manage_business_documents(p_business_id) then raise exception 'Document management permission required' using errcode='42501'; end if;
 if p_document_scope not in ('business','employee') then raise exception 'Invalid document scope' using errcode='22023'; end if;
 if p_document_scope='employee' then
  if p_employee_id is null or not exists(select 1 from public.employees where id=p_employee_id and business_id=p_business_id) then
   raise exception 'Employee document must reference an employee in this business' using errcode='22023';
  end if;
  perform private.assert_business_entitlement(p_business_id,'documents.employee_records',1);
 elsif p_employee_id is not null then
  raise exception 'Business documents cannot reference an employee' using errcode='22023';
 else
  perform private.assert_business_entitlement(p_business_id,'documents.business_records',1);
 end if;
 if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id) then
  raise exception 'Branch does not belong to this business' using errcode='22023';
 end if;
 if p_storage_path is null or p_storage_path not like p_business_id::text||'/%' then raise exception 'Storage path must be inside this business folder' using errcode='22023'; end if;
 if p_file_size_bytes is null or p_file_size_bytes<=0 or p_file_name is null or char_length(btrim(p_file_name)) not between 1 and 255 then
  raise exception 'Invalid file metadata' using errcode='22023';
 end if;
 if p_mime_type is null or char_length(btrim(p_mime_type))>120 then raise exception 'Invalid MIME type' using errcode='22023'; end if;
 if not exists(select 1 from storage.objects where bucket_id='yemzy-business-documents' and name=p_storage_path) then
  raise exception 'Uploaded document object was not found' using errcode='22023';
 end if;
 select coalesce(ceil(sum(file_size_bytes)::numeric/1048576),0)::bigint into v_used_mb
 from public.business_documents where business_id=p_business_id and status='active';
 v_requested_mb:=v_used_mb+ceil(p_file_size_bytes::numeric/1048576)::bigint;
 -- No storage quota is configured; business/employee document entitlements above remain enforced.
 insert into public.business_documents(business_id,employee_id,branch_id,document_scope,document_type,file_name,storage_path,mime_type,file_size_bytes,checksum_sha256,expires_on,uploaded_by)
 values(p_business_id,p_employee_id,p_branch_id,p_document_scope,btrim(p_document_type),btrim(p_file_name),p_storage_path,btrim(p_mime_type),p_file_size_bytes,p_checksum_sha256,p_expires_on,v_user)
 returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_user,'document.uploaded','business_document',v_id,jsonb_build_object('scope',p_document_scope,'document_type',p_document_type,'file_name',p_file_name,'employee_id',p_employee_id,'branch_id',p_branch_id,'size_bytes',p_file_size_bytes));
 return v_id;
end; $function$


CREATE OR REPLACE FUNCTION public.get_business_audit_trail(p_business_id uuid, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_result jsonb;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Business owner access required' using errcode='42501'; end if;
  perform private.assert_business_entitlement(p_business_id,'security.audit_trails',1);
  if p_limit is null or p_limit<1 or p_limit>100 or p_offset is null or p_offset<0 then
    raise exception 'Invalid audit history pagination' using errcode='22023';
  end if;

  with events as (
    select a.id as event_id,'business'::text as event_source,a.action,a.entity_type,a.entity_id,a.actor_user_id,a.reason,a.created_at
    from private.business_platform_audit_log a where a.business_id=p_business_id
    union all
    select a.id,'financial'::text,a.operation,'business_transaction'::text,a.transaction_id,a.actor_user_id,a.reason,a.created_at
    from private.business_financial_audit_log a where a.business_id=p_business_id
    union all
    select a.id,'payroll'::text,a.action,'payroll_run'::text,a.payroll_run_id,a.actor_user_id,a.reason,a.created_at
    from private.payroll_audit_log a where a.business_id=p_business_id
    union all
    select a.id,'bank_details'::text,a.operation,'employee_bank_details'::text,a.employee_id,a.actor_user_id,null::text,a.created_at
    from private.bank_details_audit_log a where a.business_id=p_business_id
  )
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc,x.event_id desc),'[]'::jsonb)
  into v_result
  from (select * from events order by created_at desc,event_id desc limit p_limit offset p_offset) x;

  return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.platform_admin_set_plan_enforcement(p_plan_code text, p_enforced boolean, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid:=auth.uid();
  v_plan_id uuid;
  v_old boolean;
  v_revision integer;
  v_missing integer;
  v_bulk_enabled boolean;
  v_bulk_config jsonb;
  v_employee_enabled boolean;
  v_seats_enabled boolean;
  v_audit_enabled boolean;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if coalesce(auth.jwt()->'app_metadata'->>'platform_admin','false')<>'true' then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_enforced is null then raise exception 'Enforcement setting is required' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then
    raise exception 'A change reason of at least 8 characters is required' using errcode='22023';
  end if;

  select id,entitlements_enforced into v_plan_id,v_old
  from public.subscription_plans where plan_code=p_plan_code and is_active for update;
  if v_plan_id is null then raise exception 'Active subscription plan not found' using errcode='22023'; end if;

  if p_enforced and not coalesce(v_old,false) then
    select count(*) into v_missing from public.feature_catalog fc
    where fc.is_active and not exists (
      select 1 from public.subscription_plan_entitlements e where e.plan_id=v_plan_id and e.feature_key=fc.feature_key
    );
    if v_missing>0 then
      raise exception 'Cannot enable plan enforcement: configure all % active feature entitlements first',v_missing using errcode='55000';
    end if;

    select e.is_enabled,e.config into v_bulk_enabled,v_bulk_config
    from public.subscription_plan_entitlements e where e.plan_id=v_plan_id and e.feature_key='payroll.bulk_workspace';
    if not found or not coalesce(v_bulk_enabled,false)
       or v_bulk_config->>'draft_mode' not in ('per_employee','combined')
       or coalesce(v_bulk_config->>'payroll_history_months','') !~ '^[1-9][0-9]*$'
       or (v_bulk_config->>'payroll_run_employee_limit' is not null
           and v_bulk_config->>'payroll_run_employee_limit' !~ '^[1-9][0-9]*$') then
      raise exception 'Cannot enable enforcement: payroll draft, run-limit or history configuration is incomplete'
        using errcode='55000';
    end if;
    if (v_bulk_config->>'payroll_history_months')::integer>120 then
      raise exception 'Cannot enable enforcement: payroll history configuration is invalid' using errcode='55000';
    end if;

    select e.is_enabled into v_employee_enabled from public.subscription_plan_entitlements e
    where e.plan_id=v_plan_id and e.feature_key='workforce.employee_limit';
    select e.is_enabled into v_seats_enabled from public.subscription_plan_entitlements e
    where e.plan_id=v_plan_id and e.feature_key='team.user_seats';
    if not coalesce(v_employee_enabled,false) or not coalesce(v_seats_enabled,false) then
      raise exception 'Cannot enable enforcement: employee and team-seat limits must be enabled' using errcode='55000';
    end if;

    select e.is_enabled into v_audit_enabled from public.subscription_plan_entitlements e
    where e.plan_id=v_plan_id and e.feature_key='security.audit_trails';
    if coalesce(v_audit_enabled,false)
       and pg_catalog.to_regprocedure('public.get_business_audit_trail(uuid,integer,integer)') is null then
      raise exception 'Cannot enable enforcement: audit-trail service is not installed' using errcode='55000';
    end if;
  end if;

  update public.subscription_plans set entitlements_enforced=p_enforced,revision=revision+1,updated_at=now()
  where id=v_plan_id returning revision into v_revision;

  insert into private.business_platform_audit_log(actor_user_id,action,entity_type,entity_id,before_data,after_data,reason)
  values(v_user,'subscription.plan_enforcement_changed','subscription_plan',v_plan_id,
    jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',v_old),
    jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',p_enforced,'revision',v_revision),btrim(p_reason));

  return jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',p_enforced,'revision',v_revision);
end;
$function$



revoke all on function public.get_business_audit_trail(uuid,integer,integer) from public,anon;
grant execute on function public.get_business_audit_trail(uuid,integer,integer) to authenticated;
revoke all on function public.platform_admin_set_plan_enforcement(text,boolean,text) from public,anon;
grant execute on function public.platform_admin_set_plan_enforcement(text,boolean,text) to authenticated;
