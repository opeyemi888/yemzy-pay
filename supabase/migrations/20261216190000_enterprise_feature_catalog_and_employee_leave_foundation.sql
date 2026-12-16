alter table public.feature_catalog
  add column if not exists category text not null default 'general',
  add column if not exists sort_order integer not null default 100;

insert into public.feature_catalog(feature_key,display_name,value_type,unit,description,is_active,category,sort_order)
values
 ('payroll.salary_structures','Advanced salary structures','boolean',null,'Configurable salary components, allowances, deductions and structured compensation rules.',true,'payroll',110),
 ('employees.lifecycle_management','Employee lifecycle management','boolean',null,'Track onboarding, offboarding, transfers, promotions and employment changes.',true,'workforce',120),
 ('employees.leave_management','Employee leave management','boolean',null,'Record, review and track employee leave requests and decisions.',true,'workforce',130),
 ('workforce.advanced_management','Advanced workforce management','boolean',null,'Advanced workforce administration across business units and employee groups.',true,'workforce',140),
 ('workforce.institutional_management','School and institutional workforce','boolean',null,'Institutional workforce structures and workflows for schools and similar organisations.',true,'workforce',150),
 ('reports.executive_intelligence','Executive business intelligence','boolean',null,'Executive-level organisation-wide business and financial intelligence.',true,'analytics',160),
 ('integrations.accounting','Accounting integrations','boolean',null,'Secure integration capability for supported accounting providers.',true,'integrations',170),
 ('integrations.banking','Banking integrations','boolean',null,'Secure integration capability for supported banking providers.',true,'integrations',180),
 ('integrations.hr','HR integrations','boolean',null,'Secure integration capability for supported human-resource systems.',true,'integrations',190),
 ('integrations.attendance','Attendance integrations','boolean',null,'Secure integration capability for supported attendance systems.',true,'integrations',200),
 ('platform.secure_api','Secure API access','boolean',null,'Authenticated and permission-scoped API access for approved integrations.',true,'platform',210),
 ('platform.webhooks','Secure webhooks','boolean',null,'Signed, replay-resistant webhook delivery with controlled event subscriptions.',true,'platform',220),
 ('enterprise.account_management','Dedicated enterprise services','boolean',null,'Dedicated account management, onboarding, training and migration assistance.',true,'enterprise',230),
 ('payroll.guardian','Payroll Guardian anomaly detection','boolean',null,'Explainable payroll anomaly detection and review flags.',true,'payroll',240),
 ('organisation.command_center','Organisation Command Center','boolean',null,'Central organisation-wide operational overview and controls.',true,'organisation',250),
 ('payroll.intelligence_assistant','Payroll Intelligence Assistant','boolean',null,'Context-aware payroll assistance grounded in authorised business data.',true,'payroll',260),
 ('security.audit_trails','Enterprise audit trails','boolean',null,'Expanded security and administrative audit history.',true,'security',270),
 ('security.backups_disaster_recovery','Backup and disaster recovery','boolean',null,'Documented backup, restoration and business-continuity capabilities.',true,'security',280)
on conflict(feature_key) do update
set display_name=excluded.display_name,
    value_type=excluded.value_type,
    unit=excluded.unit,
    description=excluded.description,
    category=excluded.category,
    sort_order=excluded.sort_order,
    is_active=true;

insert into public.access_permissions(permission_key,category,description)
values
 ('employees.lifecycle.manage','Employees','Manage and record employee lifecycle events including transfers and promotions.'),
 ('employees.leave.manage','Employees','Create, review and manage employee leave requests.')
on conflict(permission_key) do update
set category=excluded.category,description=excluded.description;

create table if not exists private.employee_lifecycle_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  employee_id uuid not null,
  event_type text not null check (event_type in ('onboarding','offboarding','transfer','promotion','role_change','rehire','other')),
  effective_date date not null,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details)='object'),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint employee_lifecycle_events_employee_business_fk
    foreign key(employee_id,business_id) references public.employees(id,business_id) on delete restrict
);

create index if not exists employee_lifecycle_events_business_employee_date_idx
  on private.employee_lifecycle_events(business_id,employee_id,effective_date desc,created_at desc);

create table if not exists private.employee_leave_requests (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  employee_id uuid not null,
  leave_type text not null check (leave_type in ('annual','sick','casual','maternity','paternity','compassionate','unpaid','study','other')),
  starts_on date not null,
  ends_on date not null,
  reason text not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  decision_reason text,
  decided_by uuid references auth.users(id) on delete restrict,
  decided_at timestamptz,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint employee_leave_requests_dates_check check (ends_on>=starts_on),
  constraint employee_leave_requests_reason_check check (char_length(btrim(reason)) between 1 and 2000),
  constraint employee_leave_requests_employee_business_fk
    foreign key(employee_id,business_id) references public.employees(id,business_id) on delete restrict
);

create index if not exists employee_leave_requests_business_status_dates_idx
  on private.employee_leave_requests(business_id,status,starts_on,ends_on);
create index if not exists employee_leave_requests_employee_dates_idx
  on private.employee_leave_requests(employee_id,starts_on,ends_on);

alter table private.employee_lifecycle_events enable row level security;
alter table private.employee_leave_requests enable row level security;
revoke all on private.employee_lifecycle_events from public,anon,authenticated;
revoke all on private.employee_leave_requests from public,anon,authenticated;

create or replace function public.record_employee_lifecycle_event(
  p_business_id uuid,
  p_employee_id uuid,
  p_event_type text,
  p_effective_date date,
  p_details jsonb default '{}'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_branch uuid;
  v_department uuid;
  v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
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
$function$;

create or replace function public.create_employee_leave_request(
  p_business_id uuid,
  p_employee_id uuid,
  p_leave_type text,
  p_starts_on date,
  p_ends_on date,
  p_reason text
)
returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_branch uuid;
  v_department uuid;
  v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_leave_type not in ('annual','sick','casual','maternity','paternity','compassionate','unpaid','study','other') then
    raise exception 'Unsupported leave type' using errcode='22023';
  end if;
  if p_starts_on is null or p_ends_on is null or p_ends_on<p_starts_on then
    raise exception 'A valid leave date range is required' using errcode='22023';
  end if;
  if p_reason is null or char_length(btrim(p_reason)) not between 1 and 2000 then
    raise exception 'A leave reason between 1 and 2000 characters is required' using errcode='22023';
  end if;
  select e.primary_branch_id,e.department_id into v_branch,v_department
  from public.employees e
  where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null and e.status='active';
  if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.leave.manage',v_branch,v_department) then
    raise exception 'Employee leave-management permission required' using errcode='42501';
  end if;
  if exists(
    select 1 from private.employee_leave_requests r
    where r.business_id=p_business_id and r.employee_id=p_employee_id
      and r.status in ('pending','approved')
      and daterange(r.starts_on,r.ends_on,'[]') && daterange(p_starts_on,p_ends_on,'[]')
  ) then
    raise exception 'This leave period overlaps an existing pending or approved request' using errcode='23505';
  end if;
  insert into private.employee_leave_requests(business_id,employee_id,leave_type,starts_on,ends_on,reason,created_by)
  values(p_business_id,p_employee_id,p_leave_type,p_starts_on,p_ends_on,btrim(p_reason),v_actor)
  returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.leave_requested','employee_leave_request',v_id,
    jsonb_build_object('employee_id',p_employee_id,'leave_type',p_leave_type,'starts_on',p_starts_on,'ends_on',p_ends_on));
  return v_id;
end;
$function$;

create or replace function public.review_employee_leave_request(
  p_business_id uuid,
  p_request_id uuid,
  p_decision text,
  p_decision_reason text default null
)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_request private.employee_leave_requests%rowtype;
  v_branch uuid;
  v_department uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_decision not in ('approved','rejected') then raise exception 'Decision must be approved or rejected' using errcode='22023'; end if;
  if p_decision='rejected' and (p_decision_reason is null or char_length(btrim(p_decision_reason))<3) then
    raise exception 'A reason is required when rejecting leave' using errcode='22023';
  end if;
  select * into v_request from private.employee_leave_requests
  where id=p_request_id and business_id=p_business_id for update;
  if not found then raise exception 'Leave request not found' using errcode='P0002'; end if;
  if v_request.status<>'pending' then raise exception 'Only pending leave requests can be reviewed' using errcode='55000'; end if;
  if v_request.created_by=v_actor then raise exception 'You cannot approve or reject a leave request you submitted' using errcode='42501'; end if;
  select e.primary_branch_id,e.department_id into v_branch,v_department
  from public.employees e where e.id=v_request.employee_id and e.business_id=p_business_id;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',v_branch,v_department)
     and not private.user_has_business_permission(p_business_id,v_actor,'employees.leave.manage',v_branch,v_department) then
    raise exception 'Employee leave-review permission required' using errcode='42501';
  end if;
  update private.employee_leave_requests
  set status=p_decision,decision_reason=nullif(btrim(coalesce(p_decision_reason,'')),''),
      decided_by=v_actor,decided_at=now(),updated_at=now()
  where id=p_request_id and business_id=p_business_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
  values(p_business_id,v_actor,'employee.leave_'||p_decision,'employee_leave_request',p_request_id,
    jsonb_build_object('status','pending'),
    jsonb_build_object('status',p_decision,'decision_reason',nullif(btrim(coalesce(p_decision_reason,'')),'')));
  return jsonb_build_object('request_id',p_request_id,'status',p_decision);
end;
$function$;

create or replace function public.list_employee_leave_requests(
  p_business_id uuid,
  p_employee_id uuid default null,
  p_status text default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_status is not null and p_status not in ('pending','approved','rejected','cancelled') then
    raise exception 'Unsupported leave status filter' using errcode='22023';
  end if;
  if not public.is_business_owner(p_business_id)
     and not exists(select 1 from public.get_my_business_permissions(p_business_id) p
       where p.permission_key in ('employees.manage','employees.leave.manage')) then
    raise exception 'Employee leave-view permission required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'business_id',r.business_id,'employee_id',r.employee_id,
    'employee_name',e.full_name,'leave_type',r.leave_type,
    'starts_on',r.starts_on,'ends_on',r.ends_on,'reason',r.reason,
    'status',r.status,'decision_reason',r.decision_reason,
    'decided_by',r.decided_by,'decided_at',r.decided_at,
    'created_by',r.created_by,'created_at',r.created_at
  ) order by r.created_at desc),'[]'::jsonb)
  into v_result
  from private.employee_leave_requests r
  join public.employees e on e.id=r.employee_id and e.business_id=r.business_id
  where r.business_id=p_business_id
    and (p_employee_id is null or r.employee_id=p_employee_id)
    and (p_status is null or r.status=p_status)
    and (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_actor,'employees.manage',e.primary_branch_id,e.department_id)
      or private.user_has_business_permission(p_business_id,v_actor,'employees.leave.manage',e.primary_branch_id,e.department_id)
    );
  return v_result;
end;
$function$;

revoke all on function public.record_employee_lifecycle_event(uuid,uuid,text,date,jsonb) from public,anon;
revoke all on function public.create_employee_leave_request(uuid,uuid,text,date,date,text) from public,anon;
revoke all on function public.review_employee_leave_request(uuid,uuid,text,text) from public,anon;
revoke all on function public.list_employee_leave_requests(uuid,uuid,text) from public,anon;
grant execute on function public.record_employee_lifecycle_event(uuid,uuid,text,date,jsonb) to authenticated;
grant execute on function public.create_employee_leave_request(uuid,uuid,text,date,date,text) to authenticated;
grant execute on function public.review_employee_leave_request(uuid,uuid,text,text) to authenticated;
grant execute on function public.list_employee_leave_requests(uuid,uuid,text) to authenticated;
