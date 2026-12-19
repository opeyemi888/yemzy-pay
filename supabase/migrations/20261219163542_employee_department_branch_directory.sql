
begin;

create or replace function private.sync_employee_department_reference()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_enabled boolean;
  v_department_id uuid;
  v_department_name text;
  v_status text;
  v_actor uuid := coalesce(auth.uid(), new.created_by);
begin
  if new.primary_branch_id is not null then
    perform private.assert_business_entitlement(new.business_id,'business.branches',1);
    if not exists (
      select 1 from public.branches
      where id=new.primary_branch_id and business_id=new.business_id
        and status='active' and archived_at is null
    ) then
      raise exception 'The selected branch is not active in this business' using errcode='22023';
    end if;
  end if;

  select coalesce(is_enabled,false) into v_enabled
  from private.resolve_business_entitlement(new.business_id,'business.departments');

  if not coalesce(v_enabled,false) then
    new.department_id := null;
    return new;
  end if;

  if nullif(btrim(new.department),'') is null then
    new.department := null;
    new.department_id := null;
    return new;
  end if;

  select id,name,status into v_department_id,v_department_name,v_status
  from public.departments
  where business_id=new.business_id
    and branch_id is not distinct from new.primary_branch_id
    and lower(btrim(name))=lower(btrim(new.department))
  limit 1;

  if v_department_id is null then
    begin
      insert into public.departments(business_id,branch_id,name,created_by)
      values(new.business_id,new.primary_branch_id,btrim(new.department),v_actor)
      returning id,name into v_department_id,v_department_name;
    exception when unique_violation then
      select id,name,status into v_department_id,v_department_name,v_status
      from public.departments
      where business_id=new.business_id
        and branch_id is not distinct from new.primary_branch_id
        and lower(btrim(name))=lower(btrim(new.department))
      limit 1;
    end;
  elsif v_status <> 'active' then
    update public.departments
       set status='active',updated_at=now()
     where id=v_department_id and business_id=new.business_id
     returning id,name into v_department_id,v_department_name;
  end if;

  new.department_id := v_department_id;
  new.department := coalesce(v_department_name,btrim(new.department));
  return new;
end;
$function$;

revoke all on function private.sync_employee_department_reference() from public,anon,authenticated;

drop trigger if exists employees_sync_department_reference on public.employees;
create trigger employees_sync_department_reference
before insert or update of business_id,department,primary_branch_id
on public.employees
for each row execute function private.sync_employee_department_reference();

-- Backfill existing paid-plan employee records into the department structure.
insert into public.departments(business_id,branch_id,name,created_by)
select distinct on (e.business_id,e.primary_branch_id,lower(btrim(e.department)))
       e.business_id,e.primary_branch_id,btrim(e.department),coalesce(e.created_by,auth.uid())
from public.employees e
where nullif(btrim(e.department),'') is not null
  and exists (
    select 1 from private.resolve_business_entitlement(e.business_id,'business.departments') x
    where coalesce(x.is_enabled,false)
  )
  and not exists (
    select 1 from public.departments d
    where d.business_id=e.business_id
      and d.branch_id is not distinct from e.primary_branch_id
      and lower(btrim(d.name))=lower(btrim(e.department))
  )
order by e.business_id,e.primary_branch_id,lower(btrim(e.department)),e.created_at,e.id;

update public.employees e
set department_id=d.id
from public.departments d
where d.business_id=e.business_id
  and d.branch_id is not distinct from e.primary_branch_id
  and lower(btrim(d.name))=lower(btrim(e.department))
  and nullif(btrim(e.department),'') is not null
  and e.department_id is distinct from d.id
  and exists (
    select 1 from private.resolve_business_entitlement(e.business_id,'business.departments') x
    where coalesce(x.is_enabled,false)
  );

create or replace function public.create_employee_with_structure(
  p_business_id uuid,
  p_full_name text,
  p_email text,
  p_phone text,
  p_job_title text,
  p_department_name text,
  p_branch_id uuid,
  p_employment_type text,
  p_salary_kobo bigint,
  p_pay_frequency text,
  p_custom_interval_value integer,
  p_custom_interval_unit text,
  p_start_date date,
  p_payday_weekday smallint,
  p_payday_day_of_month smallint,
  p_payday_month_end boolean,
  p_working_days smallint[],
  p_payday_time time without time zone,
  p_payday_timezone text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employee_id uuid;
  v_department text := nullif(btrim(p_department_name),'');
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',null,null)
     or not private.user_has_business_permission(p_business_id,auth.uid(),'salary.manage',null,null) then
    raise exception 'Employee registration permission required' using errcode='42501';
  end if;

  perform private.assert_business_entitlement(p_business_id,'business.departments',1);
  if p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active' and archived_at is null) then
      raise exception 'Choose an active branch belonging to this business' using errcode='22023';
    end if;
    if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',p_branch_id,null) then
      raise exception 'You do not have employee-management permission for this branch' using errcode='42501';
    end if;
  end if;

  v_employee_id := public.create_employee_with_schedule(
    p_business_id,p_full_name,p_email,p_phone,p_job_title,
    case when p_branch_id is null then v_department else null end,
    p_employment_type,p_salary_kobo,p_pay_frequency,p_custom_interval_value,
    p_custom_interval_unit,p_start_date,p_payday_weekday,p_payday_day_of_month,
    p_payday_month_end,p_working_days,p_payday_time,p_payday_timezone
  );

  if p_branch_id is not null then
    perform public.assign_employee_to_branch(
      p_business_id,v_employee_id,p_branch_id,coalesce(p_start_date,current_date),
      null,null,true,'Primary branch assigned during employee registration'
    );
    update public.employees
       set department=v_department,updated_at=now()
     where id=v_employee_id and business_id=p_business_id;
  end if;

  return v_employee_id;
end;
$function$;

revoke all on function public.create_employee_with_structure(uuid,text,text,text,text,text,uuid,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time without time zone,text) from public,anon;
grant execute on function public.create_employee_with_structure(uuid,text,text,text,text,text,uuid,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time without time zone,text) to authenticated;

-- Extend the existing atomic bulk-registration worker without replacing its plan,
-- quota, bank-detail, approval, idempotency, or audit protections.
do $patch$
declare
  v_definition text;
  v_old text;
  v_new text;
begin
  v_definition := pg_get_functiondef('private.bulk_register_employees_unchecked(uuid,uuid,jsonb)'::regprocedure);

  v_old := $old$     nullif(btrim(v_row->>'department'),''),$old$;
  v_new := $new$     case when nullif(v_row->>'branch_id','') is null then nullif(btrim(v_row->>'department'),'') else null end,$new$;
  if position(v_old in v_definition)=0 then
    raise exception 'Could not locate the existing bulk department argument; migration stopped safely';
  end if;
  v_definition := replace(v_definition,v_old,v_new);

  v_old := $old$   );
   v_bank :=$old$;
  v_new := $new$   );
   if nullif(v_row->>'branch_id','') is not null then
     perform private.assert_business_entitlement(p_business_id,'business.branches',1);
     perform public.assign_employee_to_branch(
       p_business_id,v_employee_id,(v_row->>'branch_id')::uuid,
       coalesce(nullif(v_row->>'start_date','')::date,current_date),
       null,null,true,'Primary branch assigned during bulk employee registration'
     );
     update public.employees
        set department=nullif(btrim(v_row->>'department'),''),updated_at=now()
      where id=v_employee_id and business_id=p_business_id;
   end if;
   v_bank :=$new$;
  if position(v_old in v_definition)=0 then
    raise exception 'Could not locate the bulk employee creation boundary; migration stopped safely';
  end if;
  v_definition := replace(v_definition,v_old,v_new);

  execute v_definition;
end;
$patch$;

create or replace function public.list_employee_directory(
  p_business_id uuid,
  p_include_archived boolean default false
)
returns table(
  id uuid,business_id uuid,full_name text,email text,phone text,job_title text,
  department text,department_id uuid,primary_branch_id uuid,branch_name text,
  employment_type text,salary_kobo bigint,pay_frequency text,
  custom_interval_value integer,custom_interval_unit text,start_date date,
  status text,archived_at timestamptz,created_at timestamptz,updated_at timestamptz,
  payday_weekday smallint,payday_day_of_month smallint,payday_month_end boolean,
  working_days smallint[],payday_time time,payday_timezone text,
  pay_schedule_anchor_date date,pay_schedule_configured boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_salary_visible boolean;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',null,null)
     and not private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',null,null) then
    raise exception 'Employee directory permission required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.departments',1);
  v_salary_visible := private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',null,null);

  return query
  select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,
         e.department_id,e.primary_branch_id,br.name,e.employment_type,
         case when v_salary_visible then e.salary_kobo else null end,
         e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.start_date,
         e.status,e.archived_at,e.created_at,e.updated_at,e.payday_weekday,
         e.payday_day_of_month,e.payday_month_end,e.working_days,e.payday_time,
         e.payday_timezone,e.pay_schedule_anchor_date,e.pay_schedule_configured
  from public.employees e
  left join public.branches br on br.id=e.primary_branch_id and br.business_id=e.business_id
  where e.business_id=p_business_id
    and ((p_include_archived and e.archived_at is not null) or (not p_include_archived and e.archived_at is null))
    and (
      private.user_has_business_permission(p_business_id,auth.uid(),'employees.view',e.primary_branch_id,e.department_id)
      or private.user_has_business_permission(p_business_id,auth.uid(),'employees.manage',e.primary_branch_id,e.department_id)
    )
  order by coalesce(br.name,''),coalesce(e.department,''),e.full_name,e.id;
end;
$function$;

revoke all on function public.list_employee_directory(uuid,boolean) from public,anon;
grant execute on function public.list_employee_directory(uuid,boolean) to authenticated;

create or replace function public.move_employees_to_group(
  p_business_id uuid,
  p_employee_ids uuid[],
  p_department_name text,
  p_branch_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_plan text;
  v_count integer;
  v_moved integer:=0;
  v_employee record;
  v_assignment record;
  v_department text:=nullif(btrim(p_department_name),'');
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_employee_ids is null or cardinality(p_employee_ids)<1 or cardinality(p_employee_ids)>5000 then
    raise exception 'Select between 1 and 5,000 employees' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',null,null) then
    raise exception 'Employee management permission required' using errcode='42501';
  end if;

  select plan_code into v_plan
  from private.resolve_business_entitlement(p_business_id,'business.departments');
  if v_plan not in ('professional','business') then
    raise exception 'Department folders are available on Professional and Business/Enterprise plans' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.departments',1);

  if p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and status='active' and archived_at is null) then
      raise exception 'Choose an active branch belonging to this business' using errcode='22023';
    end if;
    if not private.user_has_business_permission(p_business_id,v_actor,'employees.manage',p_branch_id,null) then
      raise exception 'Employee management permission required for the destination branch' using errcode='42501';
    end if;
  end if;

  select count(*) into v_count
  from public.employees e
  where e.business_id=p_business_id and e.id=any(p_employee_ids) and e.archived_at is null;
  if v_count<>cardinality(p_employee_ids) then
    raise exception 'One or more selected employees are unavailable in this business' using errcode='22023';
  end if;

  for v_employee in
    select e.id,e.primary_branch_id,e.department_id
    from public.employees e
    where e.business_id=p_business_id and e.id=any(p_employee_ids) and e.archived_at is null
    for update
  loop
    if p_branch_id is distinct from v_employee.primary_branch_id then
      select a.id,a.valid_from,a.branch_id into v_assignment
      from public.employee_branch_assignments a
      where a.business_id=p_business_id and a.employee_id=v_employee.id
        and a.is_primary and a.valid_to is null
      order by a.created_at desc limit 1 for update;

      if p_branch_id is null then
        if v_assignment.id is not null then
          update public.employee_branch_assignments
             set valid_to=greatest(valid_from,current_date),notes='Moved to unassigned branch directory',assigned_by=v_actor
           where id=v_assignment.id;
        end if;
        update public.employees set primary_branch_id=null where id=v_employee.id and business_id=p_business_id;
      elsif v_assignment.id is not null and v_assignment.valid_from>=current_date then
        update public.employee_branch_assignments
           set branch_id=p_branch_id,notes='Branch changed through employee directory',assigned_by=v_actor
         where id=v_assignment.id;
        update public.employees set primary_branch_id=p_branch_id where id=v_employee.id and business_id=p_business_id;
      else
        perform public.assign_employee_to_branch(
          p_business_id,v_employee.id,p_branch_id,current_date,null,null,true,
          'Branch changed through employee directory'
        );
      end if;
    end if;

    update public.employees
       set department=v_department,updated_at=now()
     where id=v_employee.id and business_id=p_business_id;

    v_moved:=v_moved+1;
  end loop;

  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employees.directory_group_changed','employee_group',null,
    jsonb_build_object('employee_ids',to_jsonb(p_employee_ids),'department',v_department,'branch_id',p_branch_id,'count',v_moved));

  return jsonb_build_object('moved_count',v_moved,'department',v_department,'branch_id',p_branch_id);
end;
$function$;

revoke all on function public.move_employees_to_group(uuid,uuid[],text,uuid) from public,anon;
grant execute on function public.move_employees_to_group(uuid,uuid[],text,uuid) to authenticated;

create or replace function public.rename_business_department(
  p_business_id uuid,p_department_id uuid,p_name text,p_description text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare v_branch_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select branch_id into v_branch_id from public.departments where id=p_department_id and business_id=p_business_id;
  if not found then raise exception 'Department not found' using errcode='P0002'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'departments.manage',v_branch_id,p_department_id) then
    raise exception 'Department management permission required' using errcode='42501';
  end if;
  if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then
    raise exception 'Department name must contain between 2 and 120 characters' using errcode='22023';
  end if;
  update public.departments set name=btrim(p_name),description=nullif(btrim(p_description),''),updated_at=now()
  where id=p_department_id and business_id=p_business_id;
  update public.employees set department=btrim(p_name),updated_at=now()
  where business_id=p_business_id and department_id=p_department_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,auth.uid(),'department.renamed','department',p_department_id,jsonb_build_object('name',btrim(p_name)));
end;
$function$;

create or replace function public.archive_business_department(p_business_id uuid,p_department_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare v_branch_id uuid;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select branch_id into v_branch_id from public.departments where id=p_department_id and business_id=p_business_id;
  if not found then raise exception 'Department not found' using errcode='P0002'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'departments.manage',v_branch_id,p_department_id) then
    raise exception 'Department management permission required' using errcode='42501';
  end if;
  update public.employees set department=null,department_id=null,updated_at=now()
  where business_id=p_business_id and department_id=p_department_id;
  update public.departments set status='inactive',updated_at=now()
  where id=p_department_id and business_id=p_business_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id)
  values(p_business_id,auth.uid(),'department.archived','department',p_department_id);
end;
$function$;

create or replace function public.rename_business_branch(
  p_business_id uuid,p_branch_id uuid,p_name text,p_branch_code text default null,
  p_email text default null,p_phone text default null,p_address text default null,
  p_city text default null,p_state text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'branches.manage',p_branch_id,null) then
    raise exception 'Branch management permission required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.branches',1);
  if p_name is null or char_length(btrim(p_name)) not between 2 and 120 then
    raise exception 'Branch name must contain between 2 and 120 characters' using errcode='22023';
  end if;
  update public.branches set name=btrim(p_name),branch_code=nullif(btrim(p_branch_code),''),
    email=nullif(btrim(p_email),''),phone=nullif(btrim(p_phone),''),address=nullif(btrim(p_address),''),
    city=nullif(btrim(p_city),''),state=nullif(btrim(p_state),''),updated_at=now()
  where id=p_branch_id and business_id=p_business_id and archived_at is null;
  if not found then raise exception 'Active branch not found' using errcode='P0002'; end if;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,auth.uid(),'branch.renamed','branch',p_branch_id,jsonb_build_object('name',btrim(p_name)));
end;
$function$;

create or replace function public.archive_business_branch(p_business_id uuid,p_branch_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare v_user uuid:=auth.uid();
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_user,'branches.manage',p_branch_id,null) then
    raise exception 'Branch management permission required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'business.branches',1);
  if not exists(select 1 from public.branches where id=p_branch_id and business_id=p_business_id and archived_at is null) then
    raise exception 'Active branch not found' using errcode='P0002';
  end if;

  update public.employee_branch_assignments
     set valid_to=greatest(valid_from,current_date),notes='Branch archived',assigned_by=v_user
   where business_id=p_business_id and branch_id=p_branch_id and is_primary and valid_to is null;

  update public.employees
     set primary_branch_id=null,updated_at=now()
   where business_id=p_business_id and primary_branch_id=p_branch_id;

  update public.departments set status='inactive',updated_at=now()
   where business_id=p_business_id and branch_id=p_branch_id;

  update public.branches set status='inactive',archived_at=now(),updated_at=now()
   where id=p_branch_id and business_id=p_business_id;

  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id)
  values(p_business_id,v_user,'branch.archived','branch',p_branch_id);
end;
$function$;

revoke all on function public.rename_business_department(uuid,uuid,text,text) from public,anon;
revoke all on function public.archive_business_department(uuid,uuid) from public,anon;
revoke all on function public.rename_business_branch(uuid,uuid,text,text,text,text,text,text,text) from public,anon;
revoke all on function public.archive_business_branch(uuid,uuid) from public,anon;
grant execute on function public.rename_business_department(uuid,uuid,text,text) to authenticated;
grant execute on function public.archive_business_department(uuid,uuid) to authenticated;
grant execute on function public.rename_business_branch(uuid,uuid,text,text,text,text,text,text,text) to authenticated;
grant execute on function public.archive_business_branch(uuid,uuid) to authenticated;

commit;
