-- Employee-specific pay schedules: expected payday, working days, local time and timezone.
-- Existing employee records remain readable; their new schedule is marked unconfigured until an owner sets it.

alter table public.employees
  add column if not exists payday_weekday smallint,
  add column if not exists payday_day_of_month smallint,
  add column if not exists payday_month_end boolean not null default false,
  add column if not exists working_days smallint[] not null default array[1,2,3,4,5]::smallint[],
  add column if not exists payday_time time without time zone not null default time '17:00',
  add column if not exists payday_timezone text not null default 'Africa/Lagos',
  add column if not exists pay_schedule_anchor_date date not null default current_date,
  add column if not exists pay_schedule_configured boolean not null default false;

alter table public.employees
  drop constraint if exists employees_payday_weekday_check,
  add constraint employees_payday_weekday_check check (payday_weekday is null or payday_weekday between 1 and 7),
  drop constraint if exists employees_payday_day_of_month_check,
  add constraint employees_payday_day_of_month_check check (payday_day_of_month is null or payday_day_of_month between 1 and 31),
  drop constraint if exists employees_working_days_check,
  add constraint employees_working_days_check check (
    cardinality(working_days) between 1 and 7
    and array_position(working_days, null) is null
    and working_days <@ array[1,2,3,4,5,6,7]::smallint[]
  ),
  drop constraint if exists employees_payday_timezone_check,
  add constraint employees_payday_timezone_check check (char_length(btrim(payday_timezone)) between 1 and 64);

create or replace function public.create_employee_with_schedule(
  p_business_id uuid,p_full_name text,p_email text,p_phone text,p_job_title text,p_department text,
  p_employment_type text,p_salary_kobo bigint,p_pay_frequency text,p_custom_interval_value integer,
  p_custom_interval_unit text,p_start_date date,p_payday_weekday smallint,p_payday_day_of_month smallint,
  p_payday_month_end boolean,p_working_days smallint[],p_payday_time time without time zone,p_payday_timezone text
) returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_employee_id uuid;
  v_frequency text := lower(btrim(coalesce(p_pay_frequency, '')));
  v_days smallint[] := coalesce(p_working_days, array[1,2,3,4,5]::smallint[]);
  v_timezone text := coalesce(nullif(btrim(p_payday_timezone, ''), ''), 'Africa/Lagos');
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode = '28000'; end if;
  if p_business_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can add employees' using errcode = '42501';
  end if;
  if p_payday_time is null then raise exception 'Expected payment time is required' using errcode = '22023'; end if;
  if cardinality(v_days) not between 1 and 7 or array_position(v_days, null) is not null
     or exists (select 1 from unnest(v_days) d where d < 1 or d > 7)
     or (select count(distinct d) from unnest(v_days) d) <> cardinality(v_days) then
    raise exception 'Choose one or more valid working days' using errcode = '22023';
  end if;
  if not exists (select 1 from pg_timezone_names where name = v_timezone) then
    raise exception 'Choose a valid time zone' using errcode = '22023';
  end if;
  if v_frequency not in ('daily','weekly','monthly','quarterly','custom') then
    raise exception 'Invalid salary frequency' using errcode = '22023';
  end if;
  if v_frequency = 'weekly' and (p_payday_weekday is null or p_payday_weekday not between 1 and 7) then
    raise exception 'Choose the weekly payday' using errcode = '22023';
  end if;
  if v_frequency in ('monthly','quarterly') and coalesce(p_payday_month_end,false) = false
     and (p_payday_day_of_month is null or p_payday_day_of_month not between 1 and 31) then
    raise exception 'Choose a valid payday in the month' using errcode = '22023';
  end if;

  v_employee_id := public.create_employee(
    p_business_id,p_full_name,p_email,p_phone,p_job_title,p_department,p_employment_type,
    p_salary_kobo,p_pay_frequency,p_custom_interval_value,p_custom_interval_unit,p_start_date
  );

  update public.employees
     set payday_weekday = case when v_frequency='weekly' then p_payday_weekday else null end,
         payday_day_of_month = case when v_frequency in ('monthly','quarterly') then p_payday_day_of_month else null end,
         payday_month_end = case when v_frequency in ('monthly','quarterly') then coalesce(p_payday_month_end,false) else false end,
         working_days = v_days,payday_time = p_payday_time,payday_timezone = v_timezone,
         pay_schedule_anchor_date = coalesce(p_start_date,current_date),
         pay_schedule_configured = true,updated_at = now()
   where id = v_employee_id and business_id = p_business_id;
  return v_employee_id;
end;
$$;

create or replace function public.update_employee_pay_schedule(
  p_business_id uuid,p_employee_id uuid,p_salary_kobo bigint,p_pay_frequency text,
  p_custom_interval_value integer,p_custom_interval_unit text,p_payday_weekday smallint,
  p_payday_day_of_month smallint,p_payday_month_end boolean,p_working_days smallint[],
  p_payday_time time without time zone,p_payday_timezone text,p_anchor_date date
) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_frequency text := lower(btrim(coalesce(p_pay_frequency,'')));
  v_days smallint[] := coalesce(p_working_days,array[1,2,3,4,5]::smallint[]);
  v_timezone text := coalesce(nullif(btrim(p_payday_timezone,'')),'Africa/Lagos');
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_employee_id is null or not public.is_business_owner(p_business_id) then
    raise exception 'Only the business owner can update employee pay settings' using errcode='42501';
  end if;
  if p_salary_kobo is null or p_salary_kobo < 0 then raise exception 'Salary must be zero or greater' using errcode='22023'; end if;
  if p_payday_time is null then raise exception 'Expected payment time is required' using errcode='22023'; end if;
  if cardinality(v_days) not between 1 and 7 or array_position(v_days,null) is not null
     or exists(select 1 from unnest(v_days) d where d<1 or d>7)
     or (select count(distinct d) from unnest(v_days) d) <> cardinality(v_days) then
    raise exception 'Choose one or more valid working days' using errcode='22023';
  end if;
  if not exists(select 1 from pg_timezone_names where name=v_timezone) then raise exception 'Choose a valid time zone' using errcode='22023'; end if;
  if v_frequency not in ('daily','weekly','monthly','quarterly','custom') then raise exception 'Invalid salary frequency' using errcode='22023'; end if;
  if v_frequency='custom' then
    if p_custom_interval_value is null or p_custom_interval_unit is null
       or not ((p_custom_interval_unit='hours' and p_custom_interval_value between 24 and 17520)
       or (p_custom_interval_unit='days' and p_custom_interval_value between 1 and 730)
       or (p_custom_interval_unit='weeks' and p_custom_interval_value between 1 and 104)
       or (p_custom_interval_unit='months' and p_custom_interval_value between 1 and 24)
       or (p_custom_interval_unit='years' and p_custom_interval_value between 1 and 2)) then
      raise exception 'Enter a valid custom salary interval' using errcode='22023';
    end if;
  elsif p_custom_interval_value is not null or p_custom_interval_unit is not null then
    raise exception 'Custom interval values are only valid for custom frequency' using errcode='22023';
  end if;
  if v_frequency='weekly' and (p_payday_weekday is null or p_payday_weekday not between 1 and 7) then
    raise exception 'Choose the weekly payday' using errcode='22023';
  end if;
  if v_frequency in ('monthly','quarterly') and coalesce(p_payday_month_end,false)=false
     and (p_payday_day_of_month is null or p_payday_day_of_month not between 1 and 31) then
    raise exception 'Choose a valid payday in the month' using errcode='22023';
  end if;
  update public.employees
     set salary_kobo=p_salary_kobo,pay_frequency=v_frequency,
         custom_interval_value=case when v_frequency='custom' then p_custom_interval_value else null end,
         custom_interval_unit=case when v_frequency='custom' then p_custom_interval_unit else null end,
         payday_weekday=case when v_frequency='weekly' then p_payday_weekday else null end,
         payday_day_of_month=case when v_frequency in ('monthly','quarterly') then p_payday_day_of_month else null end,
         payday_month_end=case when v_frequency in ('monthly','quarterly') then coalesce(p_payday_month_end,false) else false end,
         working_days=v_days,payday_time=p_payday_time,payday_timezone=v_timezone,
         pay_schedule_anchor_date=coalesce(p_anchor_date,pay_schedule_anchor_date,current_date),
         pay_schedule_configured=true,updated_at=now()
   where id=p_employee_id and business_id=p_business_id and archived_at is null;
  if not found then raise exception 'Employee not found or unavailable' using errcode='P0002'; end if;
end;
$$;

create or replace function public.list_employees_owner_with_schedule(p_business_id uuid)
returns table(
 id uuid,business_id uuid,full_name text,email text,phone text,job_title text,department text,
 employment_type text,salary_kobo bigint,pay_frequency text,custom_interval_value integer,
 custom_interval_unit text,start_date date,status text,archived_at timestamptz,created_at timestamptz,
 updated_at timestamptz,payday_weekday smallint,payday_day_of_month smallint,payday_month_end boolean,
 working_days smallint[],payday_time time without time zone,payday_timezone text,
 pay_schedule_anchor_date date,pay_schedule_configured boolean
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not public.is_business_owner(p_business_id) then
   raise exception 'Only the business owner can view employee salary and pay schedules' using errcode='42501';
 end if;
 return query
 select e.id,e.business_id,e.full_name,e.email,e.phone,e.job_title,e.department,e.employment_type,
        e.salary_kobo,e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.start_date,
        e.status,e.archived_at,e.created_at,e.updated_at,e.payday_weekday,e.payday_day_of_month,
        e.payday_month_end,e.working_days,e.payday_time,e.payday_timezone,e.pay_schedule_anchor_date,
        e.pay_schedule_configured
 from public.employees e where e.business_id=p_business_id and e.archived_at is null
 order by e.created_at desc,e.id asc;
end;
$$;

revoke all on function public.create_employee_with_schedule(uuid,text,text,text,text,text,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text) from public,anon;
grant execute on function public.create_employee_with_schedule(uuid,text,text,text,text,text,text,bigint,text,integer,text,date,smallint,smallint,boolean,smallint[],time,text) to authenticated;
revoke all on function public.update_employee_pay_schedule(uuid,uuid,bigint,text,integer,text,smallint,smallint,boolean,smallint[],time,text,date) from public,anon;
grant execute on function public.update_employee_pay_schedule(uuid,uuid,bigint,text,integer,text,smallint,smallint,boolean,smallint[],time,text,date) to authenticated;
revoke all on function public.list_employees_owner_with_schedule(uuid) from public,anon;
grant execute on function public.list_employees_owner_with_schedule(uuid) to authenticated;
