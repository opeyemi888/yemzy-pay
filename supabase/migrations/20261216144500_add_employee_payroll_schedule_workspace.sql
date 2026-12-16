-- Schedule-aware payroll workspace.
-- Each payroll item keeps its own payday/time snapshot so different employee payday times
-- can coexist in the same weekly or monthly payroll run.

alter table private.payroll_items
  add column if not exists payday_date_snapshot date,
  add column if not exists payday_time_snapshot time without time zone,
  add column if not exists payday_timezone_snapshot text;

create or replace function public.get_payroll_schedule(p_business_id uuid,p_from_date date,p_to_date date)
returns table(
 employee_id uuid,employee_name text,job_title text,salary_kobo bigint,pay_frequency text,
 custom_interval_value integer,custom_interval_unit text,payday_date date,
 payday_time time without time zone,payday_timezone text,period_start date,period_end date,
 existing_run_id uuid,existing_run_status text
)
language plpgsql stable security definer set search_path=''
as $$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not public.is_business_owner(p_business_id) then
   raise exception 'Only the business owner can view payroll schedules' using errcode='42501';
 end if;
 if p_from_date is null or p_to_date is null or p_to_date<p_from_date or p_to_date-p_from_date>92 then
   raise exception 'Choose a valid schedule date range of up to 93 days' using errcode='22023';
 end if;
 return query
 with eligible as (
   select e.* from public.employees e
   where e.business_id=p_business_id and e.archived_at is null
     and e.status='active' and e.pay_schedule_configured=true
 ),
 days as (
   select g::date as due_date from generate_series(p_from_date::timestamp,p_to_date::timestamp,interval '1 day') g
 ),
 due as (
   select e.*,d.due_date from eligible e cross join days d
   where case e.pay_frequency
     when 'daily' then extract(isodow from d.due_date)::integer=any(e.working_days)
     when 'weekly' then extract(isodow from d.due_date)::integer=e.payday_weekday
     when 'monthly' then extract(day from d.due_date)::integer=
       case when e.payday_month_end then extract(day from (date_trunc('month',d.due_date)+interval '1 month - 1 day'))::integer
       else least(e.payday_day_of_month,extract(day from (date_trunc('month',d.due_date)+interval '1 month - 1 day'))::integer) end
     when 'quarterly' then
       mod(((extract(year from d.due_date)::integer-extract(year from e.pay_schedule_anchor_date)::integer)*12
         +extract(month from d.due_date)::integer-extract(month from e.pay_schedule_anchor_date)::integer),3)=0
       and extract(day from d.due_date)::integer=
       case when e.payday_month_end then extract(day from (date_trunc('month',d.due_date)+interval '1 month - 1 day'))::integer
       else least(e.payday_day_of_month,extract(day from (date_trunc('month',d.due_date)+interval '1 month - 1 day'))::integer) end
     when 'custom' then case e.custom_interval_unit
       when 'hours' then
         extract(epoch from (((d.due_date+e.payday_time) at time zone e.payday_timezone)
           -((e.pay_schedule_anchor_date+e.payday_time) at time zone e.payday_timezone)))>=0
         and mod(extract(epoch from (((d.due_date+e.payday_time) at time zone e.payday_timezone)
           -((e.pay_schedule_anchor_date+e.payday_time) at time zone e.payday_timezone)))::bigint,
           e.custom_interval_value::bigint*3600)=0
       when 'days' then d.due_date>=e.pay_schedule_anchor_date
         and mod((d.due_date-e.pay_schedule_anchor_date)::integer,e.custom_interval_value)=0
       when 'weeks' then d.due_date>=e.pay_schedule_anchor_date
         and mod((d.due_date-e.pay_schedule_anchor_date)::integer,e.custom_interval_value*7)=0
       when 'months' then
         mod(((extract(year from d.due_date)::integer-extract(year from e.pay_schedule_anchor_date)::integer)*12
           +extract(month from d.due_date)::integer-extract(month from e.pay_schedule_anchor_date)::integer),e.custom_interval_value)=0
         and extract(day from d.due_date)::integer=least(extract(day from e.pay_schedule_anchor_date)::integer,
           extract(day from (date_trunc('month',d.due_date)+interval '1 month - 1 day'))::integer)
       when 'years' then
         mod((extract(year from d.due_date)::integer-extract(year from e.pay_schedule_anchor_date)::integer),e.custom_interval_value)=0
         and extract(month from d.due_date)::integer=extract(month from e.pay_schedule_anchor_date)::integer
         and extract(day from d.due_date)::integer=least(extract(day from e.pay_schedule_anchor_date)::integer,
           extract(day from (date_trunc('month',d.due_date)+interval '1 month - 1 day'))::integer)
       else false end
     else false end
 ),
 periods as (
   select d.*,
     case d.pay_frequency
       when 'daily' then d.due_date
       when 'weekly' then date_trunc('week',d.due_date)::date
       when 'monthly' then date_trunc('month',d.due_date)::date
       when 'quarterly' then date_trunc('quarter',d.due_date)::date
       when 'custom' then case d.custom_interval_unit
         when 'hours' then d.due_date-greatest(1,ceil(d.custom_interval_value::numeric/24)::integer)+1
         when 'days' then d.due_date-d.custom_interval_value+1
         when 'weeks' then d.due_date-(d.custom_interval_value*7)+1
         when 'months' then (d.due_date-make_interval(months=>d.custom_interval_value)+interval '1 day')::date
         when 'years' then (d.due_date-make_interval(years=>d.custom_interval_value)+interval '1 day')::date
         else d.due_date end
     end as run_period_start,
     case d.pay_frequency
       when 'daily' then d.due_date
       when 'weekly' then date_trunc('week',d.due_date)::date+6
       when 'monthly' then (date_trunc('month',d.due_date)+interval '1 month - 1 day')::date
       when 'quarterly' then (date_trunc('quarter',d.due_date)+interval '3 months - 1 day')::date
       when 'custom' then d.due_date
     end as run_period_end
   from due d
 )
 select p.id,p.full_name,p.job_title,p.salary_kobo,p.pay_frequency,p.custom_interval_value,p.custom_interval_unit,
        p.due_date,p.payday_time,p.payday_timezone,p.run_period_start,p.run_period_end,r.id,r.status
 from periods p
 left join private.payroll_runs r
   on r.business_id=p.business_id and r.period_start=p.run_period_start and r.period_end=p.run_period_end
  and r.pay_frequency=p.pay_frequency
  and r.custom_interval_value is not distinct from p.custom_interval_value
  and r.custom_interval_unit is not distinct from p.custom_interval_unit
  and r.status<>'cancelled'
 order by p.due_date,p.payday_time,p.full_name;
end;
$$;

create or replace function public.create_scheduled_payroll_draft(
 p_business_id uuid,p_period_start date,p_period_end date,p_pay_frequency text,
 p_custom_interval_value integer,p_custom_interval_unit text,p_employee_ids uuid[]
) returns uuid
language plpgsql security definer set search_path=''
as $$
declare v_run_id uuid;v_expected integer;v_found integer;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not public.is_business_owner(p_business_id) then
   raise exception 'Only the business owner can create payroll' using errcode='42501';
 end if;
 if p_employee_ids is null or cardinality(p_employee_ids)=0 or array_position(p_employee_ids,null) is not null then
   raise exception 'Select at least one employee' using errcode='22023';
 end if;
 select count(distinct x) into v_expected from unnest(p_employee_ids) x;
 if v_expected<>cardinality(p_employee_ids) then raise exception 'An employee can only appear once in a payroll' using errcode='22023'; end if;
 select count(distinct s.employee_id) into v_found
 from public.get_payroll_schedule(p_business_id,p_period_start,p_period_end) s
 where s.period_start=p_period_start and s.period_end=p_period_end and s.pay_frequency=p_pay_frequency
   and s.custom_interval_value is not distinct from p_custom_interval_value
   and s.custom_interval_unit is not distinct from p_custom_interval_unit
   and s.employee_id=any(p_employee_ids) and s.existing_run_id is null;
 if v_found<>v_expected then
   raise exception 'One or more selected employees are not due in this payroll period, or a payroll draft already exists' using errcode='22023';
 end if;
 v_run_id:=public.create_payroll_draft(p_business_id,p_period_start,p_period_end,p_pay_frequency,
   p_custom_interval_value,p_custom_interval_unit,p_employee_ids);
 update private.payroll_items i
 set payday_date_snapshot=s.payday_date,payday_time_snapshot=s.payday_time,payday_timezone_snapshot=s.payday_timezone
 from public.get_payroll_schedule(p_business_id,p_period_start,p_period_end) s
 where i.business_id=p_business_id and i.payroll_run_id=v_run_id and i.employee_id=s.employee_id
   and s.period_start=p_period_start and s.period_end=p_period_end and s.pay_frequency=p_pay_frequency
   and s.custom_interval_value is not distinct from p_custom_interval_value
   and s.custom_interval_unit is not distinct from p_custom_interval_unit;
 return v_run_id;
end;
$$;

revoke all on function public.get_payroll_schedule(uuid,date,date) from public,anon;
grant execute on function public.get_payroll_schedule(uuid,date,date) to authenticated;
revoke all on function public.create_scheduled_payroll_draft(uuid,date,date,text,integer,text,uuid[]) from public,anon;
grant execute on function public.create_scheduled_payroll_draft(uuid,date,date,text,integer,text,uuid[]) to authenticated;
