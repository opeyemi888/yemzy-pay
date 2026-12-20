-- YEMZY PAY: ownership-aware team work access and dedicated bank-details permission.
-- Existing domain tables retain creator attribution, including employees.created_by,
-- employee_bank_details.created_by and payroll_runs.created_by.
create or replace function private.user_can_edit_owned_business_work(
  p_business_id uuid,
  p_creator_user_id uuid,
  p_permission_key text,
  p_branch_id uuid default null,
  p_department_id uuid default null
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null
     and p_business_id is not null
     and (
       public.is_business_owner(p_business_id)
       or p_creator_user_id = auth.uid()
       or (
         p_permission_key is not null
         and private.user_has_business_permission(
           p_business_id, auth.uid(), p_permission_key, p_branch_id, p_department_id
         )
       )
     );
$function$;

revoke all on function private.user_can_edit_owned_business_work(uuid,uuid,text,uuid,uuid) from public, anon, authenticated;

insert into public.access_permissions(permission_key, category, description)
values (
  'employees.bank_details.manage',
  'Employees',
  'Add and update bank details for employees within the assigned branch and department. Members can view only bank details they personally added.'
)
on conflict (permission_key) do update
set category = excluded.category, description = excluded.description;

create or replace function public.list_employee_work_workspace(p_business_id uuid)
returns table(
  id uuid, business_id uuid, full_name text, email text, phone text, job_title text,
  department text, department_id uuid, primary_branch_id uuid, branch_name text,
  employment_type text, salary_kobo bigint, pay_frequency text,
  custom_interval_value integer, custom_interval_unit text, start_date date,
  status text, archived_at timestamptz, created_at timestamptz, updated_at timestamptz,
  payday_weekday smallint, payday_day_of_month smallint, payday_month_end boolean,
  working_days smallint[], payday_time time, payday_timezone text,
  pay_schedule_anchor_date date, pay_schedule_configured boolean,
  is_created_by_me boolean, bank_details_status text,
  can_edit_registration boolean, can_manage_bank_details boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or not public.is_business_member(p_business_id) then
    raise exception 'Business membership required' using errcode='42501';
  end if;

  return query
  select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,
    e.department_id,e.primary_branch_id,br.name,e.employment_type,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.salary_kobo else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.pay_frequency else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.custom_interval_value else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.custom_interval_unit else null end,
    e.start_date,e.status,e.archived_at,e.created_at,e.updated_at,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.payday_weekday else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.payday_day_of_month else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.payday_month_end else false end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.working_days else '{}'::smallint[] end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.payday_time else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.payday_timezone else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.pay_schedule_anchor_date else null end,
    case when private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id) then e.pay_schedule_configured else false end,
    e.created_by=v_actor,
    case when bd.employee_id is null then 'pending' when bd.created_by=v_actor then 'completed_by_you' else 'completed' end,
    (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_actor,'employees.edit',e.primary_branch_id,e.department_id)
      or private.user_has_business_permission(p_business_id,v_actor,'employees.manage',e.primary_branch_id,e.department_id)
      or (e.created_by=v_actor and private.user_has_business_permission(p_business_id,v_actor,'employees.create',e.primary_branch_id,e.department_id))
    ),
    (
      public.is_business_owner(p_business_id)
      or (
        private.user_has_business_permission(p_business_id,v_actor,'employees.bank_details.manage',e.primary_branch_id,e.department_id)
        and (bd.employee_id is null or bd.created_by=v_actor)
      )
    )
  from public.employees e
  left join public.branches br on br.id=e.primary_branch_id and br.business_id=e.business_id
  left join public.employee_bank_details bd on bd.employee_id=e.id and bd.business_id=e.business_id
  where e.business_id=p_business_id and e.archived_at is null
    and (
      public.is_business_owner(p_business_id)
      or private.user_has_business_permission(p_business_id,v_actor,'employees.view',e.primary_branch_id,e.department_id)
      or private.user_has_business_permission(p_business_id,v_actor,'employees.manage',e.primary_branch_id,e.department_id)
      or (e.created_by=v_actor and private.user_has_business_permission(p_business_id,v_actor,'employees.create',e.primary_branch_id,e.department_id))
      or (
        private.user_has_business_permission(p_business_id,v_actor,'employees.bank_details.manage',e.primary_branch_id,e.department_id)
        and (bd.employee_id is null or bd.created_by=v_actor)
      )
    )
  order by coalesce(br.name,''),coalesce(e.department,''),e.full_name,e.id;
end;
$function$;

revoke all on function public.list_employee_work_workspace(uuid) from public, anon;
grant execute on function public.list_employee_work_workspace(uuid) to authenticated;

create or replace function public.update_employee_registration_by_creator(
  p_business_id uuid,p_employee_id uuid,p_full_name text,p_email text,p_phone text,
  p_job_title text,p_employment_type text,p_start_date date
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_branch_id uuid;
  v_department_id uuid;
  v_creator uuid;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_full_name is null or char_length(btrim(p_full_name)) not between 2 and 150 then
    raise exception 'Employee name must contain between 2 and 150 characters' using errcode='22023';
  end if;
  if p_employment_type not in ('full-time','part-time','contract') then
    raise exception 'Choose a valid employment type' using errcode='22023';
  end if;
  select e.primary_branch_id,e.department_id,e.created_by into v_branch_id,v_department_id,v_creator
  from public.employees e
  where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null
  for update;
  if not found or v_creator is distinct from v_actor
     or not private.user_has_business_permission(p_business_id,v_actor,'employees.create',v_branch_id,v_department_id) then
    raise exception 'You can edit only employee registrations you personally created within your assigned scope' using errcode='42501';
  end if;
  update public.employees set full_name=btrim(p_full_name),email=nullif(btrim(p_email),''),
    phone=nullif(btrim(p_phone),''),job_title=nullif(btrim(p_job_title),''),
    employment_type=p_employment_type,start_date=p_start_date,updated_at=now()
  where id=p_employee_id and business_id=p_business_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'employee.registration_owner_updated','employee',p_employee_id,
    jsonb_build_object('full_name',btrim(p_full_name),'job_title',nullif(btrim(p_job_title),''),'employment_type',p_employment_type));
end;
$function$;

revoke all on function public.update_employee_registration_by_creator(uuid,uuid,text,text,text,text,text,date) from public, anon;
grant execute on function public.update_employee_registration_by_creator(uuid,uuid,text,text,text,text,text,date) to authenticated;

create or replace function public.add_employee_bank_details(
  p_business_id uuid,p_employee_id uuid,p_bank_name text,p_account_name text,p_account_number text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_branch_id uuid;
  v_department_id uuid;
  v_existing_creator uuid;
  v_account_number text;
  v_encrypted_payload bytea;
  v_owner boolean;
begin
  if v_actor is null then raise exception 'Unable to save bank details' using errcode='42501'; end if;
  if p_business_id is null or p_employee_id is null or nullif(btrim(p_bank_name),'') is null
     or nullif(btrim(p_account_name),'') is null or p_account_number is null then
    raise exception 'Required bank details are missing' using errcode='22023';
  end if;
  v_account_number:=regexp_replace(btrim(p_account_number),'[^0-9]','','g');
  if v_account_number !~ '^[0-9]{10}$' then raise exception 'Invalid account number' using errcode='22023'; end if;
  select e.primary_branch_id,e.department_id into v_branch_id,v_department_id
  from public.employees e where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null for update;
  if not found then raise exception 'Active employee not found' using errcode='P0002'; end if;
  v_owner:=public.is_business_owner(p_business_id);
  if not v_owner and not private.user_has_business_permission(p_business_id,v_actor,'employees.bank_details.manage',v_branch_id,v_department_id) then
    raise exception 'Employee bank-details permission required for this branch and department' using errcode='42501';
  end if;
  select bd.created_by into v_existing_creator from public.employee_bank_details bd
  where bd.business_id=p_business_id and bd.employee_id=p_employee_id for update;
  if found and not v_owner and v_existing_creator is distinct from v_actor then
    raise exception 'You may update only bank details you personally added' using errcode='42501';
  end if;
  v_encrypted_payload:=private.encrypt_bank_payload(jsonb_build_object(
    'bank_name',btrim(p_bank_name),'account_name',btrim(p_account_name),'account_number',v_account_number
  )::text,1);
  insert into public.employee_bank_details(employee_id,business_id,encrypted_payload,account_number_last4,encryption_key_version,created_by,updated_at)
  values(p_employee_id,p_business_id,v_encrypted_payload,right(v_account_number,4),1,v_actor,now())
  on conflict(employee_id) do update set encrypted_payload=excluded.encrypted_payload,
    account_number_last4=excluded.account_number_last4,encryption_key_version=excluded.encryption_key_version,updated_at=now();
end;
$function$;

revoke all on function public.add_employee_bank_details(uuid,uuid,text,text,text) from public, anon;
grant execute on function public.add_employee_bank_details(uuid,uuid,text,text,text) to authenticated;

create or replace function public.get_employee_bank_details(p_business_id uuid,p_employee_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid:=auth.uid();
  v_bank_record public.employee_bank_details%rowtype;
  v_branch_id uuid;
  v_department_id uuid;
  v_owner boolean;
  v_decrypted_payload jsonb;
begin
  if v_actor is null then raise exception 'Unable to retrieve bank details' using errcode='42501'; end if;
  select e.primary_branch_id,e.department_id into v_branch_id,v_department_id
  from public.employees e where e.id=p_employee_id and e.business_id=p_business_id and e.archived_at is null;
  if not found then raise exception 'Employee not found' using errcode='P0002'; end if;
  v_owner:=public.is_business_owner(p_business_id);
  select * into v_bank_record from public.employee_bank_details bd
  where bd.business_id=p_business_id and bd.employee_id=p_employee_id;
  if not found then raise exception 'Bank details not found' using errcode='P0002'; end if;
  if not v_owner and (
    v_bank_record.created_by is distinct from v_actor
    or not private.user_has_business_permission(p_business_id,v_actor,'employees.bank_details.manage',v_branch_id,v_department_id)
  ) then
    raise exception 'You can view only bank details you personally added within your assigned scope' using errcode='42501';
  end if;
  v_decrypted_payload:=private.decrypt_bank_payload(v_bank_record.encrypted_payload,v_bank_record.encryption_key_version)::jsonb;
  perform private.log_bank_details_decrypt_read(p_business_id,p_employee_id,v_bank_record.encryption_key_version);
  return v_decrypted_payload || jsonb_build_object(
    'account_number_last4',v_bank_record.account_number_last4,
    'updated_at',v_bank_record.updated_at,
    'created_by_me',v_bank_record.created_by=v_actor
  );
end;
$function$;

revoke all on function public.get_employee_bank_details(uuid,uuid) from public, anon;
grant execute on function public.get_employee_bank_details(uuid,uuid) to authenticated;
