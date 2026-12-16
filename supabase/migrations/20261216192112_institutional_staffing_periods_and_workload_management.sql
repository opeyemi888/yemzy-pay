insert into public.access_permissions(permission_key,category,description)
values ('institutional.manage','Workforce','Manage institutional periods, staff profiles and workload assignments.'),
       ('institutional.view','Workforce','View institutional workforce structure and workload summaries.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

create table if not exists private.institutional_periods (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete restrict,
 period_name text not null check(char_length(btrim(period_name)) between 2 and 100),
 period_type text not null check(period_type in ('academic_year','term','semester','quarter','session','other')),
 starts_on date not null, ends_on date not null, status text not null default 'active' check(status in ('active','closed','archived')),
 created_by uuid not null references auth.users(id) on delete restrict, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint institutional_period_dates_check check(ends_on>=starts_on),
 constraint institutional_period_name_unique unique(business_id,period_name),
 constraint institutional_period_id_business_unique unique(id,business_id)
);

create table if not exists private.institutional_staff_profiles (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete restrict, employee_id uuid not null,
 staff_category text not null check(staff_category in ('teaching','academic','non_teaching','administrative','support','clinical','research','other')),
 staff_number text, grade_level text, professional_registration text,
 contract_type text not null default 'permanent' check(contract_type in ('permanent','fixed_term','part_time','casual','temporary','contractor')),
 contract_start date, contract_end date, is_department_head boolean not null default false, notes text,
 created_by uuid not null references auth.users(id) on delete restrict, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint institutional_staff_employee_business_fk foreign key(employee_id,business_id) references public.employees(id,business_id) on delete restrict,
 constraint institutional_staff_contract_dates_check check(contract_end is null or contract_start is null or contract_end>=contract_start),
 constraint institutional_staff_number_unique unique(business_id,staff_number),
 constraint institutional_staff_employee_unique unique(business_id,employee_id)
);

create table if not exists private.institutional_workload_assignments (
 id uuid primary key default gen_random_uuid(), business_id uuid not null references public.businesses(id) on delete restrict,
 employee_id uuid not null, period_id uuid not null,
 workload_type text not null check(workload_type in ('teaching_hours','contact_hours','administrative_hours','clinical_hours','research_hours','service_units','other')),
 workload_units numeric(10,2) not null check(workload_units>0 and workload_units<=10000),
 unit_label text not null check(char_length(btrim(unit_label)) between 1 and 30),
 effective_from date not null, effective_to date, notes text,
 created_by uuid not null references auth.users(id) on delete restrict, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint institutional_workload_employee_business_fk foreign key(employee_id,business_id) references public.employees(id,business_id) on delete restrict,
 constraint institutional_workload_period_business_fk foreign key(period_id,business_id) references private.institutional_periods(id,business_id) on delete restrict,
 constraint institutional_workload_dates_check check(effective_to is null or effective_to>=effective_from)
);

create index if not exists institutional_periods_business_dates_idx on private.institutional_periods(business_id,starts_on,ends_on,status);
create index if not exists institutional_staff_profiles_business_category_idx on private.institutional_staff_profiles(business_id,staff_category,contract_end);
create index if not exists institutional_workload_business_period_idx on private.institutional_workload_assignments(business_id,period_id,employee_id,workload_type);
alter table private.institutional_periods enable row level security;
alter table private.institutional_staff_profiles enable row level security;
alter table private.institutional_workload_assignments enable row level security;
revoke all on private.institutional_periods from public,anon,authenticated;
revoke all on private.institutional_staff_profiles from public,anon,authenticated;
revoke all on private.institutional_workload_assignments from public,anon,authenticated;

create or replace function public.upsert_institutional_period(p_business_id uuid,p_period_name text,p_period_type text,p_starts_on date,p_ends_on date,p_period_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_before jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.institutional_management',null);
 if p_period_name is null or char_length(btrim(p_period_name)) not between 2 and 100 then raise exception 'Period name must contain 2 to 100 characters' using errcode='22023'; end if;
 if p_period_type not in ('academic_year','term','semester','quarter','session','other') then raise exception 'Unsupported institutional period type' using errcode='22023'; end if;
 if p_starts_on is null or p_ends_on is null or p_ends_on<p_starts_on then raise exception 'Invalid institutional period dates' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_actor,'institutional.manage') then raise exception 'Institutional workforce management permission required' using errcode='42501'; end if;
 if p_period_id is null then
  insert into private.institutional_periods(business_id,period_name,period_type,starts_on,ends_on,created_by)
  values(p_business_id,btrim(p_period_name),p_period_type,p_starts_on,p_ends_on,v_actor) returning id into v_id;
 else
  select jsonb_build_object('period_name',period_name,'period_type',period_type,'starts_on',starts_on,'ends_on',ends_on,'status',status)
  into v_before from private.institutional_periods where id=p_period_id and business_id=p_business_id and status<>'archived' for update;
  if v_before is null then raise exception 'Institutional period not found' using errcode='P0002'; end if;
  if exists(select 1 from private.institutional_workload_assignments w where w.period_id=p_period_id and (w.effective_from<p_starts_on or coalesce(w.effective_to,p_ends_on)>p_ends_on)) then raise exception 'Period dates cannot exclude existing workload assignments' using errcode='23514'; end if;
  update private.institutional_periods set period_name=btrim(p_period_name),period_type=p_period_type,starts_on=p_starts_on,ends_on=p_ends_on,updated_at=now()
  where id=p_period_id and business_id=p_business_id returning id into v_id;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
 values(p_business_id,v_actor,case when p_period_id is null then 'institutional.period_created' else 'institutional.period_updated' end,'institutional_period',v_id,v_before,
  jsonb_build_object('period_name',btrim(p_period_name),'period_type',p_period_type,'starts_on',p_starts_on,'ends_on',p_ends_on));
 return v_id;
end;
$function$;

create or replace function public.set_institutional_period_status(p_business_id uuid,p_period_id uuid,p_status text,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_before text; v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_status not in ('active','closed','archived') then raise exception 'Unsupported institutional period status' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_actor,'institutional.manage') then raise exception 'Institutional workforce management permission required' using errcode='42501'; end if;
 select status into v_before from private.institutional_periods where id=p_period_id and business_id=p_business_id for update;
 if not found then raise exception 'Institutional period not found' using errcode='P0002'; end if;
 if p_status='archived' and exists(select 1 from private.institutional_workload_assignments where period_id=p_period_id and business_id=p_business_id) then raise exception 'A period with workload records cannot be archived; close it instead' using errcode='55000'; end if;
 update private.institutional_periods set status=p_status,updated_at=now() where id=p_period_id and business_id=p_business_id;
 get diagnostics v_rows=row_count;
 if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason,after_data)
  values(p_business_id,v_actor,'institutional.period_status_changed','institutional_period',p_period_id,btrim(p_reason),jsonb_build_object('previous_status',v_before,'status',p_status)); end if;
 return v_rows=1;
end;
$function$;

create or replace function public.upsert_institutional_staff_profile(p_business_id uuid,p_employee_id uuid,p_staff_category text,p_staff_number text,p_grade_level text,
 p_professional_registration text,p_contract_type text,p_contract_start date,p_contract_end date,p_is_department_head boolean,p_notes text)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_id uuid; v_before jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.institutional_management',null);
 if p_staff_category not in ('teaching','academic','non_teaching','administrative','support','clinical','research','other') then raise exception 'Unsupported staff category' using errcode='22023'; end if;
 if p_contract_type not in ('permanent','fixed_term','part_time','casual','temporary','contractor') then raise exception 'Unsupported contract type' using errcode='22023'; end if;
 if p_contract_start is not null and p_contract_end is not null and p_contract_end<p_contract_start then raise exception 'Invalid contract dates' using errcode='22023'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null;
 if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'institutional.manage',v_branch,v_department) then raise exception 'Institutional workforce management permission required' using errcode='42501'; end if;
 select id into v_id from private.institutional_staff_profiles where business_id=p_business_id and employee_id=p_employee_id for update;
 if v_id is null then
  insert into private.institutional_staff_profiles(business_id,employee_id,staff_category,staff_number,grade_level,professional_registration,contract_type,contract_start,contract_end,is_department_head,notes,created_by)
  values(p_business_id,p_employee_id,p_staff_category,nullif(btrim(coalesce(p_staff_number,'')),''),nullif(btrim(coalesce(p_grade_level,'')),''),nullif(btrim(coalesce(p_professional_registration,'')),''),
   p_contract_type,p_contract_start,p_contract_end,coalesce(p_is_department_head,false),nullif(btrim(coalesce(p_notes,'')),''),v_actor) returning id into v_id;
 else
  select jsonb_build_object('staff_category',staff_category,'staff_number',staff_number,'grade_level',grade_level,'contract_type',contract_type,'contract_start',contract_start,'contract_end',contract_end)
  into v_before from private.institutional_staff_profiles where id=v_id;
  update private.institutional_staff_profiles set staff_category=p_staff_category,staff_number=nullif(btrim(coalesce(p_staff_number,'')),''),
   grade_level=nullif(btrim(coalesce(p_grade_level,'')),''),professional_registration=nullif(btrim(coalesce(p_professional_registration,'')),''),
   contract_type=p_contract_type,contract_start=p_contract_start,contract_end=p_contract_end,is_department_head=coalesce(p_is_department_head,false),
   notes=nullif(btrim(coalesce(p_notes,'')),''),updated_at=now() where id=v_id;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
 values(p_business_id,v_actor,'institutional.staff_profile_saved','institutional_staff_profile',v_id,v_before,
  jsonb_build_object('employee_id',p_employee_id,'staff_category',p_staff_category,'staff_number',nullif(btrim(coalesce(p_staff_number,'')),''),
   'grade_level',nullif(btrim(coalesce(p_grade_level,'')),''),'contract_type',p_contract_type,'contract_start',p_contract_start,'contract_end',p_contract_end));
 return v_id;
end;
$function$;

create or replace function public.upsert_institutional_workload_assignment(p_business_id uuid,p_employee_id uuid,p_period_id uuid,p_workload_type text,p_workload_units numeric,
 p_unit_label text,p_effective_from date,p_effective_to date,p_notes text,p_assignment_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_branch uuid; v_department uuid; v_period private.institutional_periods%rowtype; v_id uuid;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.institutional_management',null);
 if p_workload_type not in ('teaching_hours','contact_hours','administrative_hours','clinical_hours','research_hours','service_units','other') then raise exception 'Unsupported workload type' using errcode='22023'; end if;
 if p_workload_units is null or p_workload_units<=0 or p_workload_units>10000 then raise exception 'Workload must be greater than zero and no more than 10000 units' using errcode='22023'; end if;
 if p_unit_label is null or char_length(btrim(p_unit_label)) not between 1 and 30 then raise exception 'Workload unit label is required' using errcode='22023'; end if;
 if p_effective_from is null or (p_effective_to is not null and p_effective_to<p_effective_from) then raise exception 'Invalid workload dates' using errcode='22023'; end if;
 select * into v_period from private.institutional_periods where id=p_period_id and business_id=p_business_id and status='active';
 if not found then raise exception 'Active institutional period not found' using errcode='P0002'; end if;
 if p_effective_from<v_period.starts_on or p_effective_from>v_period.ends_on or coalesce(p_effective_to,v_period.ends_on)>v_period.ends_on then raise exception 'Workload dates must fall within the selected institutional period' using errcode='22023'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null;
 if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'institutional.manage',v_branch,v_department) then raise exception 'Institutional workforce management permission required' using errcode='42501'; end if;
 if p_assignment_id is null then
  insert into private.institutional_workload_assignments(business_id,employee_id,period_id,workload_type,workload_units,unit_label,effective_from,effective_to,notes,created_by)
  values(p_business_id,p_employee_id,p_period_id,p_workload_type,p_workload_units,btrim(p_unit_label),p_effective_from,p_effective_to,nullif(btrim(coalesce(p_notes,'')),''),v_actor) returning id into v_id;
 else
  update private.institutional_workload_assignments set period_id=p_period_id,workload_type=p_workload_type,workload_units=p_workload_units,unit_label=btrim(p_unit_label),
   effective_from=p_effective_from,effective_to=p_effective_to,notes=nullif(btrim(coalesce(p_notes,'')),''),updated_at=now()
  where id=p_assignment_id and business_id=p_business_id and employee_id=p_employee_id returning id into v_id;
  if v_id is null then raise exception 'Workload assignment not found' using errcode='P0002'; end if;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'institutional.workload_saved','institutional_workload_assignment',v_id,jsonb_build_object('employee_id',p_employee_id,'period_id',p_period_id,'workload_type',p_workload_type,'workload_units',p_workload_units,'unit_label',btrim(p_unit_label)));
 return v_id;
end;
$function$;

create or replace function public.get_institutional_workforce_overview(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.institutional_management',null);
 if not public.is_business_owner(p_business_id) and not private.user_has_any_business_permission(p_business_id,v_actor,'institutional.view') then raise exception 'Institutional workforce view permission required' using errcode='42501'; end if;
 select jsonb_build_object(
  'active_staff_profiles',(select count(*) from private.institutional_staff_profiles p join public.employees e on e.id=p.employee_id and e.business_id=p.business_id where p.business_id=p_business_id and e.archived_at is null and e.status='active'),
  'staff_by_category',coalesce((select jsonb_object_agg(staff_category,total) from (select p.staff_category,count(*) total from private.institutional_staff_profiles p join public.employees e on e.id=p.employee_id and e.business_id=p.business_id where p.business_id=p_business_id and e.archived_at is null and e.status='active' group by p.staff_category) x),'{}'::jsonb),
  'contracts_ending_next_30_days',(select count(*) from private.institutional_staff_profiles p join public.employees e on e.id=p.employee_id and e.business_id=p.business_id where p.business_id=p_business_id and e.archived_at is null and e.status='active' and p.contract_end between timezone('Africa/Lagos',now())::date and timezone('Africa/Lagos',now())::date+30),
  'active_periods',(select count(*) from private.institutional_periods where business_id=p_business_id and status='active'),
  'workload_by_type',coalesce((select jsonb_object_agg(workload_type,total_units) from (select w.workload_type,sum(w.workload_units) total_units from private.institutional_workload_assignments w
   join private.institutional_periods p on p.id=w.period_id and p.business_id=w.business_id join public.employees e on e.id=w.employee_id and e.business_id=w.business_id
   where w.business_id=p_business_id and p.status='active' and e.archived_at is null and e.status='active' group by w.workload_type) x),'{}'::jsonb)
 ) into v_result;
 return v_result;
end;
$function$;

revoke all on function public.upsert_institutional_period(uuid,text,text,date,date,uuid) from public,anon;
revoke all on function public.set_institutional_period_status(uuid,uuid,text,text) from public,anon;
revoke all on function public.upsert_institutional_staff_profile(uuid,uuid,text,text,text,text,text,date,date,boolean,text) from public,anon;
revoke all on function public.upsert_institutional_workload_assignment(uuid,uuid,uuid,text,numeric,text,date,date,text,uuid) from public,anon;
revoke all on function public.get_institutional_workforce_overview(uuid) from public,anon;
grant execute on function public.upsert_institutional_period(uuid,text,text,date,date,uuid) to authenticated;
grant execute on function public.set_institutional_period_status(uuid,uuid,text,text) to authenticated;
grant execute on function public.upsert_institutional_staff_profile(uuid,uuid,text,text,text,text,text,date,date,boolean,text) to authenticated;
grant execute on function public.upsert_institutional_workload_assignment(uuid,uuid,uuid,text,numeric,text,date,date,text,uuid) to authenticated;
grant execute on function public.get_institutional_workforce_overview(uuid) to authenticated;
