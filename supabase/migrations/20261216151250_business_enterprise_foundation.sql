-- YEMZY PAY Business / Enterprise backend foundation
-- Development project only. Production must never receive this migration without a separate release review.

create table public.organisations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 2 and 160),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz
);

create table public.organisation_members (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null references public.organisations(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('owner','admin','member')),
  added_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (organisation_id,user_id)
);
create index organisation_members_user_idx on public.organisation_members(user_id,organisation_id);

alter table public.businesses
  add column organisation_id uuid references public.organisations(id) on delete restrict,
  add column archived_at timestamptz;
create index businesses_organisation_idx on public.businesses(organisation_id) where organisation_id is not null;

create table public.branches (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  name text not null check (char_length(btrim(name)) between 2 and 120),
  branch_code text,
  email text,
  phone text,
  address text,
  city text,
  state text,
  status text not null default 'active' check (status in ('active','inactive')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz,
  unique (id,business_id),
  unique (business_id,name),
  check (branch_code is null or char_length(btrim(branch_code)) between 1 and 32)
);
create unique index branches_business_code_unique on public.branches(business_id,lower(branch_code)) where branch_code is not null;
create index branches_business_status_idx on public.branches(business_id,status);

create table public.departments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  branch_id uuid,
  name text not null check (char_length(btrim(name)) between 2 and 120),
  description text,
  status text not null default 'active' check (status in ('active','inactive')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id,business_id),
  foreign key (branch_id,business_id) references public.branches(id,business_id) on delete restrict
);
create unique index departments_business_global_name_unique on public.departments(business_id,lower(name)) where branch_id is null;
create unique index departments_branch_name_unique on public.departments(branch_id,lower(name)) where branch_id is not null;
create index departments_business_idx on public.departments(business_id,branch_id);

alter table public.employees
  add column primary_branch_id uuid,
  add column department_id uuid,
  add constraint employees_primary_branch_business_fk
    foreign key (primary_branch_id,business_id) references public.branches(id,business_id) on delete restrict,
  add constraint employees_department_business_fk
    foreign key (department_id,business_id) references public.departments(id,business_id) on delete restrict;
create index employees_business_branch_idx on public.employees(business_id,primary_branch_id) where archived_at is null;
create index employees_business_department_idx on public.employees(business_id,department_id) where archived_at is null;

create table public.employee_branch_assignments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  employee_id uuid not null,
  branch_id uuid not null,
  valid_from date not null,
  valid_to date,
  allocation_percent numeric(5,2),
  is_primary boolean not null default false,
  notes text,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  foreign key (employee_id,business_id) references public.employees(id,business_id) on delete restrict,
  foreign key (branch_id,business_id) references public.branches(id,business_id) on delete restrict,
  check (valid_to is null or valid_to >= valid_from),
  check (allocation_percent is null or allocation_percent between 0.01 and 100.00)
);
create index employee_branch_assignments_employee_dates_idx on public.employee_branch_assignments(employee_id,valid_from,valid_to);
create index employee_branch_assignments_branch_idx on public.employee_branch_assignments(business_id,branch_id,valid_from);
create unique index employee_branch_one_open_primary_idx on public.employee_branch_assignments(employee_id) where is_primary and valid_to is null;

alter table private.payroll_items
  add column branch_id_snapshot uuid references public.branches(id) on delete set null,
  add column department_id_snapshot uuid references public.departments(id) on delete set null,
  add column branch_allocations_snapshot jsonb not null default '[]'::jsonb;

create table public.access_permissions (
  permission_key text primary key check (permission_key ~ '^[a-z][a-z0-9_]*([.][a-z][a-z0-9_]*)+$'),
  category text not null,
  description text not null,
  created_at timestamptz not null default now()
);

insert into public.access_permissions(permission_key,category,description) values
('business.view','business','View business information'),
('business.manage','business','Edit business information'),
('branches.view','organisation','View branches'),
('branches.manage','organisation','Create and manage branches'),
('departments.view','organisation','View departments'),
('departments.manage','organisation','Create and manage departments'),
('employees.view','workforce','View employee records'),
('employees.manage','workforce','Create, edit, archive and restore employees'),
('salary.view','workforce','View employee salary and bank details'),
('salary.manage','workforce','Change employee salary settings'),
('payroll.view','payroll','View payroll workspace and history'),
('payroll.prepare','payroll','Prepare and edit payroll drafts'),
('payroll.submit','payroll','Submit payroll for approval'),
('payroll.approve','payroll','Approve or reject payroll stages'),
('payroll.release','payroll','Release approved payroll for manual payment recording'),
('reports.view','reports','View business reports'),
('documents.view','documents','View permitted business and employee documents'),
('documents.manage','documents','Upload and manage permitted documents'),
('team.view','team','View business team members'),
('team.manage','team','Invite and manage team members'),
('roles.manage','team','Create custom roles and assign permissions'),
('settings.manage','settings','Manage business settings')
on conflict (permission_key) do nothing;

create table public.access_roles (
  id uuid primary key default gen_random_uuid(),
  business_id uuid references public.businesses(id) on delete restrict,
  name text not null check (char_length(btrim(name)) between 2 and 80),
  scope text not null check (scope in ('organisation','business','branch','department')),
  description text,
  is_system_template boolean not null default false,
  is_protected boolean not null default false,
  created_by uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((business_id is null and is_system_template) or (business_id is not null and not is_system_template))
);
create unique index access_roles_business_name_unique on public.access_roles(business_id,lower(name)) where business_id is not null;
create unique index access_roles_template_name_unique on public.access_roles(lower(name)) where is_system_template;
create index access_roles_business_scope_idx on public.access_roles(business_id,scope);

create table public.access_role_permissions (
  role_id uuid not null references public.access_roles(id) on delete cascade,
  permission_key text not null references public.access_permissions(permission_key) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (role_id,permission_key)
);

create table public.business_member_role_assignments (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role_id uuid not null references public.access_roles(id) on delete restrict,
  branch_id uuid,
  department_id uuid,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  foreign key (branch_id,business_id) references public.branches(id,business_id) on delete restrict,
  foreign key (department_id,business_id) references public.departments(id,business_id) on delete restrict
);
create index business_member_role_user_idx on public.business_member_role_assignments(business_id,user_id);
create index business_member_role_scope_idx on public.business_member_role_assignments(business_id,branch_id,department_id);

create table public.organisation_member_role_assignments (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null references public.organisations(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role_id uuid not null references public.access_roles(id) on delete restrict,
  assigned_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (organisation_id,user_id,role_id)
);

create table public.subscription_plans (
  id uuid primary key default gen_random_uuid(),
  plan_code text not null unique check (plan_code in ('free','starter','professional','business','enterprise')),
  display_name text not null,
  description text,
  is_active boolean not null default true,
  revision integer not null default 1 check (revision > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
insert into public.subscription_plans(plan_code,display_name,description) values
('free','Free','Entry plan; entitlement matrix to be configured before commercial enforcement'),
('starter','Starter','Starter subscription; independently configurable'),
('professional','Professional','Professional subscription; independently configurable'),
('business','Business','Business subscription; independently configurable'),
('enterprise','Enterprise','Enterprise subscription; independently configurable')
on conflict (plan_code) do nothing;

create table public.feature_catalog (
  feature_key text primary key check (feature_key ~ '^[a-z][a-z0-9_]*([.][a-z][a-z0-9_]*)+$'),
  display_name text not null,
  value_type text not null check (value_type in ('boolean','limit','configuration')),
  unit text,
  description text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
insert into public.feature_catalog(feature_key,display_name,value_type,unit,description) values
('organisation.multiple_businesses','Multiple businesses','boolean',null,'Group separate legal businesses under an optional parent organisation'),
('business.branches','Branches','limit','branches','Create operating branches under one legal business'),
('business.departments','Departments','boolean',null,'Organise employees into departments'),
('team.custom_roles','Custom roles','boolean',null,'Create custom roles and permission sets'),
('team.user_seats','Team seats','limit','users','Number of invited team members per business'),
('workforce.employee_limit','Employee limit','limit','employees','Maximum active employees per legal business'),
('workforce.multi_branch_assignment','Multi-branch employee assignment','boolean',null,'Assign one employee to multiple branches with controlled allocations'),
('payroll.bulk_workspace','Unified bulk payroll workspace','boolean',null,'Prepare a single payroll draft containing selected active employees'),
('payroll.approval_workflows','Configurable payroll approvals','boolean',null,'Configure multiple payroll approval stages'),
('reports.advanced','Advanced reports','boolean',null,'Access advanced payroll and organisation reporting'),
('documents.storage_limit','Document storage','limit','megabytes','Maximum secure document storage per business'),
('documents.employee_records','Employee document storage','boolean',null,'Store secure employee documents'),
('documents.business_records','Business document storage','boolean',null,'Store secure business documents')
on conflict (feature_key) do nothing;

create table public.subscription_plan_entitlements (
  plan_id uuid not null references public.subscription_plans(id) on delete restrict,
  feature_key text not null references public.feature_catalog(feature_key) on delete restrict,
  is_enabled boolean not null default false,
  limit_value bigint,
  config jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete restrict,
  primary key (plan_id,feature_key),
  check (limit_value is null or limit_value >= 0),
  check (jsonb_typeof(config) = 'object')
);
create index subscription_plan_entitlements_feature_idx on public.subscription_plan_entitlements(feature_key,plan_id);

create table public.subscription_plan_entitlement_history (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.subscription_plans(id) on delete restrict,
  feature_key text not null references public.feature_catalog(feature_key) on delete restrict,
  old_value jsonb,
  new_value jsonb not null,
  plan_revision integer not null,
  changed_by uuid,
  change_reason text,
  changed_at timestamptz not null default clock_timestamp()
);
create index subscription_plan_history_plan_idx on public.subscription_plan_entitlement_history(plan_id,changed_at desc);

create table public.business_subscriptions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  plan_id uuid not null references public.subscription_plans(id) on delete restrict,
  status text not null default 'active' check (status in ('trialing','active','past_due','paused','cancelled','expired')),
  billing_interval text check (billing_interval is null or billing_interval in ('monthly','yearly')),
  started_at timestamptz not null default now(),
  trial_ends_at timestamptz,
  current_period_start timestamptz,
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  cancelled_at timestamptz,
  provider text,
  provider_customer_id text,
  provider_subscription_id text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (current_period_end is null or current_period_start is null or current_period_end > current_period_start)
);
create unique index business_one_current_subscription_idx on public.business_subscriptions(business_id)
where status in ('trialing','active','past_due','paused');
create index business_subscriptions_plan_status_idx on public.business_subscriptions(plan_id,status);

create table public.business_entitlement_overrides (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  feature_key text not null references public.feature_catalog(feature_key) on delete restrict,
  is_enabled boolean,
  limit_value bigint,
  config jsonb,
  reason text not null check (char_length(btrim(reason)) between 8 and 500),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  source text not null check (source in ('platform_admin','support','developer_test')),
  created_by uuid not null,
  approved_by uuid,
  created_at timestamptz not null default now(),
  check (ends_at is null or ends_at > starts_at),
  check (limit_value is null or limit_value >= 0),
  check (config is null or jsonb_typeof(config) = 'object')
);
create index business_entitlement_overrides_active_idx on public.business_entitlement_overrides(business_id,feature_key,starts_at,ends_at);

create table public.business_payroll_workflows (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null unique references public.businesses(id) on delete restrict,
  name text not null default 'Default payroll approval',
  is_active boolean not null default true,
  allow_self_approval boolean not null default false,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.business_payroll_approval_stages (
  id uuid primary key default gen_random_uuid(),
  workflow_id uuid not null references public.business_payroll_workflows(id) on delete restrict,
  stage_order integer not null check (stage_order between 1 and 20),
  stage_name text not null check (char_length(btrim(stage_name)) between 2 and 80),
  required_approvals smallint not null default 1 check (required_approvals between 1 and 20),
  approver_role_id uuid references public.access_roles(id) on delete restrict,
  approver_user_id uuid references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (workflow_id,stage_order),
  check (num_nonnulls(approver_role_id,approver_user_id) = 1)
);

create table public.payroll_run_approval_steps (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null,
  payroll_run_id uuid not null,
  stage_id uuid references public.business_payroll_approval_stages(id) on delete restrict,
  stage_order integer not null,
  status text not null default 'pending' check (status in ('pending','approved','rejected','skipped')),
  assigned_user_id uuid references auth.users(id) on delete restrict,
  decided_by uuid references auth.users(id) on delete restrict,
  decided_at timestamptz,
  decision_note text,
  created_at timestamptz not null default now(),
  foreign key (business_id,payroll_run_id) references private.payroll_runs(business_id,id) on delete restrict,
  unique (payroll_run_id,stage_order)
);
create index payroll_approval_steps_pending_idx on public.payroll_run_approval_steps(business_id,status,assigned_user_id);

create table public.business_documents (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  employee_id uuid,
  branch_id uuid,
  document_scope text not null check (document_scope in ('business','employee')),
  document_type text not null check (char_length(btrim(document_type)) between 2 and 80),
  file_name text not null check (char_length(btrim(file_name)) between 1 and 255),
  storage_bucket text not null default 'business-documents',
  storage_path text not null unique,
  mime_type text not null,
  file_size_bytes bigint not null check (file_size_bytes > 0),
  checksum_sha256 text,
  expires_on date,
  status text not null default 'active' check (status in ('active','archived','expired')),
  uploaded_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (employee_id,business_id) references public.employees(id,business_id) on delete restrict,
  foreign key (branch_id,business_id) references public.branches(id,business_id) on delete restrict,
  check ((document_scope='business' and employee_id is null) or (document_scope='employee' and employee_id is not null))
);
create index business_documents_business_idx on public.business_documents(business_id,status,created_at desc);
create index business_documents_employee_idx on public.business_documents(business_id,employee_id,status);

create table public.user_notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  business_id uuid references public.businesses(id) on delete restrict,
  notification_type text not null,
  title text not null check (char_length(btrim(title)) between 1 and 160),
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  payload jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  check (jsonb_typeof(payload)='object')
);
create index user_notifications_inbox_idx on public.user_notifications(user_id,created_at desc) where read_at is null;

create table private.business_platform_audit_log (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid references public.organisations(id) on delete restrict,
  business_id uuid references public.businesses(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete restrict,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  before_data jsonb,
  after_data jsonb,
  reason text,
  created_at timestamptz not null default clock_timestamp()
);
create index business_platform_audit_business_idx on private.business_platform_audit_log(business_id,created_at desc);
create index business_platform_audit_org_idx on private.business_platform_audit_log(organisation_id,created_at desc);

-- New records are private by default. Access is through checked RPCs, not direct table CRUD.
alter table public.organisations enable row level security;
alter table public.organisation_members enable row level security;
alter table public.branches enable row level security;
alter table public.departments enable row level security;
alter table public.employee_branch_assignments enable row level security;
alter table public.access_permissions enable row level security;
alter table public.access_roles enable row level security;
alter table public.access_role_permissions enable row level security;
alter table public.business_member_role_assignments enable row level security;
alter table public.organisation_member_role_assignments enable row level security;
alter table public.subscription_plans enable row level security;
alter table public.feature_catalog enable row level security;
alter table public.subscription_plan_entitlements enable row level security;
alter table public.subscription_plan_entitlement_history enable row level security;
alter table public.business_subscriptions enable row level security;
alter table public.business_entitlement_overrides enable row level security;
alter table public.business_payroll_workflows enable row level security;
alter table public.business_payroll_approval_stages enable row level security;
alter table public.payroll_run_approval_steps enable row level security;
alter table public.business_documents enable row level security;
alter table public.user_notifications enable row level security;
alter table private.business_platform_audit_log enable row level security;

revoke all on public.organisations,public.organisation_members,public.branches,public.departments,
 public.employee_branch_assignments,public.access_permissions,public.access_roles,public.access_role_permissions,
 public.business_member_role_assignments,public.organisation_member_role_assignments,public.subscription_plans,
 public.feature_catalog,public.subscription_plan_entitlements,public.subscription_plan_entitlement_history,
 public.business_subscriptions,public.business_entitlement_overrides,public.business_payroll_workflows,
 public.business_payroll_approval_stages,public.payroll_run_approval_steps,public.business_documents,
 public.user_notifications from public,anon,authenticated;
revoke all on private.business_platform_audit_log from public,anon,authenticated;
grant all on public.organisations,public.organisation_members,public.branches,public.departments,
 public.employee_branch_assignments,public.access_permissions,public.access_roles,public.access_role_permissions,
 public.business_member_role_assignments,public.organisation_member_role_assignments,public.subscription_plans,
 public.feature_catalog,public.subscription_plan_entitlements,public.subscription_plan_entitlement_history,
 public.business_subscriptions,public.business_entitlement_overrides,public.business_payroll_workflows,
 public.business_payroll_approval_stages,public.payroll_run_approval_steps,public.business_documents,
 public.user_notifications to service_role;
grant all on private.business_platform_audit_log to service_role;

-- A newly created legal business starts on Free. Plan entitlements are deliberately data-driven
-- and are not yet commercially populated or enforced by existing payroll RPCs.
create or replace function private.assign_default_business_subscription()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_plan_id uuid;
begin
  select id into v_plan_id from public.subscription_plans where plan_code='free' and is_active;
  if v_plan_id is null then raise exception 'Free subscription plan is not configured'; end if;
  insert into public.business_subscriptions(business_id,plan_id,status)
  values(new.id,v_plan_id,'active');
  return new;
end;
$$;
revoke all on function private.assign_default_business_subscription() from public,anon,authenticated,service_role;
create trigger businesses_assign_default_subscription
after insert on public.businesses
for each row execute function private.assign_default_business_subscription();

insert into public.business_subscriptions(business_id,plan_id,status)
select b.id,p.id,'active'
from public.businesses b
cross join public.subscription_plans p
where p.plan_code='free'
and not exists (select 1 from public.business_subscriptions s where s.business_id=b.id and s.status in ('trialing','active','past_due','paused'));

-- Keep an immutable record of each independent plan-feature edit and bump only that plan's revision.
create or replace function private.audit_plan_entitlement_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare v_plan_id uuid; v_feature text; v_old jsonb; v_new jsonb; v_revision integer;
begin
  v_plan_id := coalesce(new.plan_id,old.plan_id);
  v_feature := coalesce(new.feature_key,old.feature_key);
  if tg_op='INSERT' then v_old := null; v_new := to_jsonb(new);
  elsif tg_op='UPDATE' then v_old := to_jsonb(old); v_new := to_jsonb(new);
  else v_old := to_jsonb(old); v_new := jsonb_build_object('deleted',true);
  end if;
  update public.subscription_plans set revision=revision+1,updated_at=now() where id=v_plan_id returning revision into v_revision;
  insert into public.subscription_plan_entitlement_history(plan_id,feature_key,old_value,new_value,plan_revision,changed_by,change_reason)
  values(v_plan_id,v_feature,v_old,coalesce(v_new,'{}'::jsonb),coalesce(v_revision,1),auth.uid(),'Plan entitlement changed');
  return coalesce(new,old);
end;
$$;
revoke all on function private.audit_plan_entitlement_change() from public,anon,authenticated,service_role;
create trigger subscription_plan_entitlements_audit
after insert or update or delete on public.subscription_plan_entitlements
for each row execute function private.audit_plan_entitlement_change();

create or replace function public.create_organisation(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 160 then
    raise exception 'Organisation name must be between 2 and 160 characters' using errcode='22023';
  end if;
  insert into public.organisations(name,created_by) values(btrim(p_name),v_user) returning id into v_id;
  insert into public.organisation_members(organisation_id,user_id,role,added_by)
  values(v_id,v_user,'owner',v_user);
  insert into private.business_platform_audit_log(organisation_id,actor_user_id,action,entity_type,entity_id)
  values(v_id,v_user,'organisation.created','organisation',v_id);
  return v_id;
end;
$$;

create or replace function public.create_business_with_owner_in_organisation(
  p_organisation_id uuid,p_name text,p_email text,p_phone text,p_address text,p_city text,p_state text,p_industry text,p_company_size text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_business uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not exists (
    select 1 from public.organisation_members om
    where om.organisation_id=p_organisation_id and om.user_id=v_user and om.role in ('owner','admin')
  ) then raise exception 'Organisation owner or admin access required' using errcode='42501'; end if;
  v_business := public.create_business_with_owner(p_name,p_email,p_phone,p_address,p_city,p_state,p_industry,p_company_size);
  update public.businesses set organisation_id=p_organisation_id,updated_at=now() where id=v_business;
  insert into private.business_platform_audit_log(organisation_id,business_id,actor_user_id,action,entity_type,entity_id)
  values(p_organisation_id,v_business,v_user,'business.added_to_organisation','business',v_business);
  return v_business;
end;
$$;

create or replace function public.create_business_branch(
  p_business_id uuid,p_name text,p_branch_code text default null,p_email text default null,p_phone text default null,
  p_address text default null,p_city text default null,p_state text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_role text; v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select role into v_role from public.business_members where business_id=p_business_id and user_id=v_user;
  if v_role not in ('owner','admin') then raise exception 'Business owner or admin access required' using errcode='42501'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then raise exception 'Branch name is required' using errcode='22023'; end if;
  insert into public.branches(business_id,name,branch_code,email,phone,address,city,state,created_by)
  values(p_business_id,btrim(p_name),nullif(btrim(p_branch_code),''),nullif(btrim(p_email),''),nullif(btrim(p_phone),''),nullif(btrim(p_address),''),nullif(btrim(p_city),''),nullif(btrim(p_state),''),v_user)
  returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_user,'branch.created','branch',v_id,jsonb_build_object('name',btrim(p_name)));
  return v_id;
end;
$$;

create or replace function public.create_business_department(
  p_business_id uuid,p_name text,p_branch_id uuid default null,p_description text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_role text; v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select role into v_role from public.business_members where business_id=p_business_id and user_id=v_user;
  if v_role not in ('owner','admin') then raise exception 'Business owner or admin access required' using errcode='42501'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then raise exception 'Department name is required' using errcode='22023'; end if;
  if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then
    raise exception 'Branch does not belong to this business or is inactive' using errcode='22023';
  end if;
  insert into public.departments(business_id,branch_id,name,description,created_by)
  values(p_business_id,p_branch_id,btrim(p_name),nullif(btrim(p_description),''),v_user)
  returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id)
  values(p_business_id,v_user,'department.created','department',v_id);
  return v_id;
end;
$$;

create or replace function public.assign_employee_to_branch(
  p_business_id uuid,p_employee_id uuid,p_branch_id uuid,p_valid_from date,p_valid_to date,
  p_allocation_percent numeric default null,p_is_primary boolean default false,p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_role text; v_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select role into v_role from public.business_members where business_id=p_business_id and user_id=v_user;
  if v_role not in ('owner','admin') then raise exception 'Business owner or admin access required' using errcode='42501'; end if;
  if p_valid_from is null or (p_valid_to is not null and p_valid_to<p_valid_from) then raise exception 'Invalid assignment dates' using errcode='22023'; end if;
  if not exists(select 1 from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null) then
    raise exception 'Active employee not found in this business' using errcode='22023';
  end if;
  if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active') then
    raise exception 'Active branch not found in this business' using errcode='22023';
  end if;
  if p_is_primary then
    update public.employee_branch_assignments
      set valid_to=p_valid_from-1
    where employee_id=p_employee_id and is_primary and valid_to is null and valid_from<p_valid_from;
    if exists(select 1 from public.employee_branch_assignments where employee_id=p_employee_id and is_primary and valid_to is null) then
      raise exception 'Employee already has an open primary branch assignment' using errcode='23505';
    end if;
  end if;
  insert into public.employee_branch_assignments(business_id,employee_id,branch_id,valid_from,valid_to,allocation_percent,is_primary,notes,assigned_by)
  values(p_business_id,p_employee_id,p_branch_id,p_valid_from,p_valid_to,p_allocation_percent,p_is_primary,nullif(btrim(p_notes),''),v_user)
  returning id into v_id;
  if p_is_primary then
    update public.employees set primary_branch_id=p_branch_id,updated_at=now()
    where id=p_employee_id and business_id=p_business_id;
  end if;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_user,'employee.branch_assigned','employee_branch_assignment',v_id,
    jsonb_build_object('employee_id',p_employee_id,'branch_id',p_branch_id,'valid_from',p_valid_from,'valid_to',p_valid_to,'allocation_percent',p_allocation_percent,'is_primary',p_is_primary));
  return v_id;
end;
$$;

create or replace function public.create_business_role(
  p_business_id uuid,p_name text,p_scope text,p_description text,p_permission_keys text[]
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_role text; v_id uuid; v_key text;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select role into v_role from public.business_members where business_id=p_business_id and user_id=v_user;
  if v_role not in ('owner','admin') then raise exception 'Business owner or admin access required' using errcode='42501'; end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 80 then raise exception 'Role name is required' using errcode='22023'; end if;
  if p_scope not in ('business','branch','department') then raise exception 'Invalid business role scope' using errcode='22023'; end if;
  if coalesce(cardinality(p_permission_keys),0)=0 then raise exception 'Select at least one permission' using errcode='22023'; end if;
  foreach v_key in array p_permission_keys loop
    if not exists(select 1 from public.access_permissions where permission_key=v_key) then
      raise exception 'Unknown permission: %',v_key using errcode='22023';
    end if;
  end loop;
  insert into public.access_roles(business_id,name,scope,description,created_by)
  values(p_business_id,btrim(p_name),p_scope,nullif(btrim(p_description),''),v_user)
  returning id into v_id;
  insert into public.access_role_permissions(role_id,permission_key)
  select v_id,distinct_key from (select distinct unnest(p_permission_keys) as distinct_key) p;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_user,'role.created','role',v_id,jsonb_build_object('name',p_name,'scope',p_scope,'permissions',p_permission_keys));
  return v_id;
end;
$$;

create or replace function public.assign_business_role(
  p_business_id uuid,p_user_id uuid,p_role_id uuid,p_branch_id uuid default null,p_department_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare v_actor uuid := auth.uid(); v_role text; v_id uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select role into v_role from public.business_members where business_id=p_business_id and user_id=v_actor;
  if v_role not in ('owner','admin') then raise exception 'Business owner or admin access required' using errcode='42501'; end if;
  if not exists(select 1 from public.business_members where business_id=p_business_id and user_id=p_user_id) then
    raise exception 'Target user is not a member of this business' using errcode='22023';
  end if;
  if not exists(select 1 from public.access_roles where id=p_role_id and business_id=p_business_id and is_system_template=false) then
    raise exception 'Role does not belong to this business' using errcode='22023';
  end if;
  if p_branch_id is not null and not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id) then raise exception 'Invalid branch scope' using errcode='22023'; end if;
  if p_department_id is not null and not exists(select 1 from public.departments where id=p_department_id and business_id=p_business_id) then raise exception 'Invalid department scope' using errcode='22023'; end if;
  insert into public.business_member_role_assignments(business_id,user_id,role_id,branch_id,department_id,assigned_by)
  values(p_business_id,p_user_id,p_role_id,p_branch_id,p_department_id,v_actor)
  returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'role.assigned','business_member_role',v_id,jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'branch_id',p_branch_id,'department_id',p_department_id));
  return v_id;
end;
$$;

create or replace function public.get_business_structure(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_result jsonb;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
  select jsonb_build_object(
    'business', (select to_jsonb(b) - 'created_by' from public.businesses b where b.id=p_business_id),
    'organisation', (select jsonb_build_object('id',o.id,'name',o.name) from public.organisations o join public.businesses b on b.organisation_id=o.id where b.id=p_business_id),
    'branches', coalesce((select jsonb_agg(to_jsonb(br) order by br.name) from public.branches br where br.business_id=p_business_id and br.archived_at is null),'[]'::jsonb),
    'departments', coalesce((select jsonb_agg(to_jsonb(d) order by d.name) from public.departments d where d.business_id=p_business_id),'[]'::jsonb),
    'member_role', (select bm.role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user)
  ) into v_result;
  return v_result;
end;
$$;

create or replace function public.get_business_entitlements(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare v_user uuid := auth.uid(); v_result jsonb;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
  select jsonb_build_object(
    'business_id',p_business_id,
    'plan_code',p.plan_code,
    'plan_name',p.display_name,
    'plan_revision',p.revision,
    'subscription_status',s.status,
    'features',coalesce((
      select jsonb_object_agg(fc.feature_key,jsonb_build_object(
        'enabled',coalesce(ov.is_enabled,pe.is_enabled,false),
        'limit',coalesce(ov.limit_value,pe.limit_value),
        'config',coalesce(ov.config,pe.config,'{}'::jsonb),
        'source',case when ov.id is not null then 'override' else 'plan' end
      ))
      from public.feature_catalog fc
      left join public.subscription_plan_entitlements pe on pe.plan_id=p.id and pe.feature_key=fc.feature_key
      left join lateral (
        select o.* from public.business_entitlement_overrides o
        where o.business_id=p_business_id and o.feature_key=fc.feature_key
          and o.starts_at<=now() and (o.ends_at is null or o.ends_at>now())
        order by o.starts_at desc,o.created_at desc limit 1
      ) ov on true
      where fc.is_active
    ),'{}'::jsonb)
  ) into v_result
  from public.business_subscriptions s
  join public.subscription_plans p on p.id=s.plan_id
  where s.business_id=p_business_id and s.status in ('trialing','active','past_due','paused')
  order by s.created_at desc limit 1;
  if v_result is null then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
  return v_result;
end;
$$;

-- Public RPCs are callable only by authenticated users; every function performs its own tenant/role checks.
revoke all on function public.create_organisation(text) from public,anon;
revoke all on function public.create_business_with_owner_in_organisation(uuid,text,text,text,text,text,text,text,text) from public,anon;
revoke all on function public.create_business_branch(uuid,text,text,text,text,text,text,text) from public,anon;
revoke all on function public.create_business_department(uuid,text,uuid,text) from public,anon;
revoke all on function public.assign_employee_to_branch(uuid,uuid,uuid,date,date,numeric,boolean,text) from public,anon;
revoke all on function public.create_business_role(uuid,text,text,text,text[]) from public,anon;
revoke all on function public.assign_business_role(uuid,uuid,uuid,uuid,uuid) from public,anon;
revoke all on function public.get_business_structure(uuid) from public,anon;
revoke all on function public.get_business_entitlements(uuid) from public,anon;
grant execute on function public.create_organisation(text) to authenticated;
grant execute on function public.create_business_with_owner_in_organisation(uuid,text,text,text,text,text,text,text,text) to authenticated;
grant execute on function public.create_business_branch(uuid,text,text,text,text,text,text,text) to authenticated;
grant execute on function public.create_business_department(uuid,text,uuid,text) to authenticated;
grant execute on function public.assign_employee_to_branch(uuid,uuid,uuid,date,date,numeric,boolean,text) to authenticated;
grant execute on function public.create_business_role(uuid,text,text,text,text[]) to authenticated;
grant execute on function public.assign_business_role(uuid,uuid,uuid,uuid,uuid) to authenticated;
grant execute on function public.get_business_structure(uuid) to authenticated;
grant execute on function public.get_business_entitlements(uuid) to authenticated;

-- Default function privileges remain closed for all newly created routines.
