insert into public.access_permissions(permission_key,category,description)
values ('workforce.shifts.manage','Workforce','Create shift templates and assign or cancel employee shifts.'),
 ('workforce.shifts.view','Workforce','View workforce shift schedules and assignments.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

create table if not exists private.workforce_shift_templates(
 id uuid primary key default gen_random_uuid(),business_id uuid not null references public.businesses(id) on delete restrict,
 name text not null check(char_length(btrim(name)) between 2 and 100),branch_id uuid,department_id uuid,
 days_of_week smallint[] not null default array[1,2,3,4,5]::smallint[],start_time time not null,end_time time not null,
 timezone_name text not null default 'Africa/Lagos',break_minutes integer not null default 0 check(break_minutes between 0 and 600),
 is_active boolean not null default true,created_by uuid not null references auth.users(id) on delete restrict,
 created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 constraint workforce_shift_template_business_fk unique(id,business_id),
 constraint workforce_shift_template_branch_fk foreign key(branch_id,business_id) references public.branches(id,business_id) on delete restrict,
 constraint workforce_shift_template_department_fk foreign key(department_id,business_id) references public.departments(id,business_id) on delete restrict,
 constraint workforce_shift_template_days_check check(cardinality(days_of_week) between 1 and 7 and days_of_week <@ array[1,2,3,4,5,6,7]::smallint[]),
 constraint workforce_shift_template_scope_check check(department_id is null or branch_id is not null)
);

create table if not exists private.employee_shift_assignments(
 id uuid primary key default gen_random_uuid(),business_id uuid not null references public.businesses(id) on delete restrict,
 employee_id uuid not null,shift_template_id uuid not null,shift_date date not null,starts_at timestamptz not null,ends_at timestamptz not null,
 timezone_name text not null,break_minutes integer not null default 0 check(break_minutes between 0 and 600),branch_id uuid,department_id uuid,
 status text not null default 'scheduled' check(status in ('scheduled','confirmed','cancelled','completed')),cancellation_reason text,
 created_by uuid not null references auth.users(id) on delete restrict,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 constraint employee_shift_employee_business_fk foreign key(employee_id,business_id) references public.employees(id,business_id) on delete restrict,
 constraint employee_shift_template_business_fk foreign key(shift_template_id,business_id) references private.workforce_shift_templates(id,business_id) on delete restrict,
 constraint employee_shift_branch_business_fk foreign key(branch_id,business_id) references public.branches(id,business_id) on delete restrict,
 constraint employee_shift_department_business_fk foreign key(department_id,business_id) references public.departments(id,business_id) on delete restrict,
 constraint employee_shift_time_check check(ends_at>starts_at and ends_at<=starts_at+interval '24 hours')
);
create index if not exists workforce_shift_templates_business_idx on private.workforce_shift_templates(business_id,is_active,branch_id,department_id);
create index if not exists employee_shift_assignments_schedule_idx on private.employee_shift_assignments(business_id,shift_date,status,branch_id,department_id);
create index if not exists employee_shift_assignments_employee_time_idx on private.employee_shift_assignments(business_id,employee_id,starts_at,ends_at);
alter table private.workforce_shift_templates enable row level security;
alter table private.employee_shift_assignments enable row level security;
revoke all on private.workforce_shift_templates from public,anon,authenticated;
revoke all on private.employee_shift_assignments from public,anon,authenticated;

create or replace function public.upsert_workforce_shift_template(p_business_id uuid,p_name text,p_branch_id uuid,p_department_id uuid,p_days_of_week smallint[],p_start_time time,p_end_time time,p_timezone_name text,p_break_minutes integer,p_template_id uuid default null)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid; v_before jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.advanced_management',null);
 if p_name is null or char_length(btrim(p_name)) not between 2 and 100 then raise exception 'Shift name must contain 2 to 100 characters' using errcode='22023'; end if;
 if p_start_time is null or p_end_time is null then raise exception 'Shift start and end times are required' using errcode='22023'; end if;
 if p_timezone_name is null or char_length(btrim(p_timezone_name)) not between 3 and 80 then raise exception 'A valid IANA timezone name is required' using errcode='22023'; end if;
 if p_break_minutes is null or p_break_minutes<0 or p_break_minutes>600 then raise exception 'Break minutes must be between 0 and 600' using errcode='22023'; end if;
 if p_days_of_week is null or cardinality(p_days_of_week) not between 1 and 7 or not (p_days_of_week <@ array[1,2,3,4,5,6,7]::smallint[]) then raise exception 'Choose valid weekdays from 1 to 7' using errcode='22023'; end if;
 if p_department_id is not null and p_branch_id is null then raise exception 'Department-scoped shifts must also specify a branch' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'workforce.shifts.manage',p_branch_id,p_department_id) then raise exception 'Workforce shift-management permission required' using errcode='42501'; end if;
 if p_template_id is null then
  insert into private.workforce_shift_templates(business_id,name,branch_id,department_id,days_of_week,start_time,end_time,timezone_name,break_minutes,created_by)
  values(p_business_id,btrim(p_name),p_branch_id,p_department_id,p_days_of_week,p_start_time,p_end_time,btrim(p_timezone_name),p_break_minutes,v_actor) returning id into v_id;
 else
  select jsonb_build_object('name',name,'branch_id',branch_id,'department_id',department_id,'days_of_week',days_of_week,'start_time',start_time,'end_time',end_time,'timezone_name',timezone_name,'break_minutes',break_minutes)
  into v_before from private.workforce_shift_templates where id=p_template_id and business_id=p_business_id for update;
  if v_before is null then raise exception 'Shift template not found' using errcode='P0002'; end if;
  update private.workforce_shift_templates set name=btrim(p_name),branch_id=p_branch_id,department_id=p_department_id,days_of_week=p_days_of_week,start_time=p_start_time,end_time=p_end_time,
   timezone_name=btrim(p_timezone_name),break_minutes=p_break_minutes,updated_at=now() where id=p_template_id and business_id=p_business_id returning id into v_id;
 end if;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data)
 values(p_business_id,v_actor,case when p_template_id is null then 'workforce.shift_template_created' else 'workforce.shift_template_updated' end,'workforce_shift_template',v_id,v_before,
  jsonb_build_object('name',btrim(p_name),'branch_id',p_branch_id,'department_id',p_department_id,'days_of_week',p_days_of_week,'start_time',p_start_time,'end_time',p_end_time,'timezone_name',btrim(p_timezone_name),'break_minutes',p_break_minutes));
 return v_id;
end;
$function$;

create or replace function public.assign_employee_shift(p_business_id uuid,p_employee_id uuid,p_template_id uuid,p_shift_date date)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_template private.workforce_shift_templates%rowtype; v_branch uuid; v_department uuid; v_start timestamptz; v_end timestamptz; v_id uuid; v_end_date date;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.advanced_management',null);
 if p_shift_date is null then raise exception 'Shift date is required' using errcode='22023'; end if;
 select * into v_template from private.workforce_shift_templates where id=p_template_id and business_id=p_business_id and is_active;
 if not found then raise exception 'Active shift template not found' using errcode='P0002'; end if;
 select primary_branch_id,department_id into v_branch,v_department from public.employees where id=p_employee_id and business_id=p_business_id and archived_at is null and status='active' for update;
 if not found then raise exception 'Active employee not found in this business' using errcode='P0002'; end if;
 if v_template.branch_id is not null and v_branch is distinct from v_template.branch_id then raise exception 'Employee is not assigned to the shift template branch' using errcode='42501'; end if;
 if v_template.department_id is not null and v_department is distinct from v_template.department_id then raise exception 'Employee is not assigned to the shift template department' using errcode='42501'; end if;
 if not (extract(isodow from p_shift_date)::smallint=any(v_template.days_of_week)) then raise exception 'This shift template is not scheduled for the selected weekday' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'workforce.shifts.manage',v_branch,v_department) then raise exception 'Workforce shift-management permission required' using errcode='42501'; end if;
 v_end_date:=case when v_template.end_time<=v_template.start_time then p_shift_date+1 else p_shift_date end;
 begin
  v_start:=make_timestamptz(extract(year from p_shift_date)::integer,extract(month from p_shift_date)::integer,extract(day from p_shift_date)::integer,extract(hour from v_template.start_time)::integer,extract(minute from v_template.start_time)::integer,extract(second from v_template.start_time),v_template.timezone_name);
  v_end:=make_timestamptz(extract(year from v_end_date)::integer,extract(month from v_end_date)::integer,extract(day from v_end_date)::integer,extract(hour from v_template.end_time)::integer,extract(minute from v_template.end_time)::integer,extract(second from v_template.end_time),v_template.timezone_name);
 exception when invalid_parameter_value then raise exception 'Shift template timezone is invalid' using errcode='22023'; end;
 if exists(select 1 from private.employee_shift_assignments a where a.business_id=p_business_id and a.employee_id=p_employee_id and a.status<>'cancelled' and tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(v_start,v_end,'[)')) then
  raise exception 'Employee already has an overlapping shift' using errcode='23505'; end if;
 insert into private.employee_shift_assignments(business_id,employee_id,shift_template_id,shift_date,starts_at,ends_at,timezone_name,break_minutes,branch_id,department_id,created_by)
 values(p_business_id,p_employee_id,p_template_id,p_shift_date,v_start,v_end,v_template.timezone_name,v_template.break_minutes,v_branch,v_department,v_actor) returning id into v_id;
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
 values(p_business_id,v_actor,'workforce.employee_shift_assigned','employee_shift_assignment',v_id,jsonb_build_object('employee_id',p_employee_id,'shift_template_id',p_template_id,'shift_date',p_shift_date,'starts_at',v_start,'ends_at',v_end));
 return v_id;
end;
$function$;

create or replace function public.cancel_employee_shift(p_business_id uuid,p_assignment_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_assignment private.employee_shift_assignments%rowtype; v_rows integer;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A cancellation reason of at least 8 characters is required' using errcode='22023'; end if;
 select * into v_assignment from private.employee_shift_assignments where id=p_assignment_id and business_id=p_business_id for update;
 if not found then raise exception 'Shift assignment not found' using errcode='P0002'; end if;
 if v_assignment.status in ('cancelled','completed') then raise exception 'This shift can no longer be cancelled' using errcode='55000'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'workforce.shifts.manage',v_assignment.branch_id,v_assignment.department_id) then raise exception 'Workforce shift-management permission required' using errcode='42501'; end if;
 update private.employee_shift_assignments set status='cancelled',cancellation_reason=btrim(p_reason),updated_at=now() where id=p_assignment_id and business_id=p_business_id;
 get diagnostics v_rows=row_count;
 if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason) values(p_business_id,v_actor,'workforce.employee_shift_cancelled','employee_shift_assignment',p_assignment_id,btrim(p_reason)); end if;
 return v_rows=1;
end;
$function$;

create or replace function public.list_workforce_schedule(p_business_id uuid,p_from date,p_to date,p_branch_id uuid default null,p_department_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 perform private.assert_business_entitlement(p_business_id,'workforce.advanced_management',null);
 if p_from is null or p_to is null or p_to<p_from or p_to>p_from+interval '90 days' then raise exception 'Schedule range must be valid and no longer than 90 days' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'workforce.shifts.view',p_branch_id,p_department_id) then raise exception 'Workforce shift-view permission required' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('assignment_id',a.id,'employee_id',a.employee_id,'employee_name',e.full_name,'shift_date',a.shift_date,'starts_at',a.starts_at,'ends_at',a.ends_at,
  'timezone_name',a.timezone_name,'break_minutes',a.break_minutes,'branch_id',a.branch_id,'department_id',a.department_id,'status',a.status,'template_id',a.shift_template_id) order by a.starts_at,e.full_name),'[]'::jsonb)
 into v_result from private.employee_shift_assignments a join public.employees e on e.id=a.employee_id and e.business_id=a.business_id
 where a.business_id=p_business_id and a.shift_date between p_from and p_to and a.status<>'cancelled'
  and (p_branch_id is null or a.branch_id=p_branch_id) and (p_department_id is null or a.department_id=p_department_id)
  and (public.is_business_owner(p_business_id) or private.user_has_business_permission(p_business_id,v_actor,'workforce.shifts.view',a.branch_id,a.department_id));
 return v_result;
end;
$function$;

revoke all on function public.upsert_workforce_shift_template(uuid,text,uuid,uuid,smallint[],time,time,text,integer,uuid) from public,anon;
revoke all on function public.assign_employee_shift(uuid,uuid,uuid,date) from public,anon;
revoke all on function public.cancel_employee_shift(uuid,uuid,text) from public,anon;
revoke all on function public.list_workforce_schedule(uuid,date,date,uuid,uuid) from public,anon;
grant execute on function public.upsert_workforce_shift_template(uuid,text,uuid,uuid,smallint[],time,time,text,integer,uuid) to authenticated;
grant execute on function public.assign_employee_shift(uuid,uuid,uuid,date) to authenticated;
grant execute on function public.cancel_employee_shift(uuid,uuid,text) to authenticated;
grant execute on function public.list_workforce_schedule(uuid,date,date,uuid,uuid) to authenticated;
