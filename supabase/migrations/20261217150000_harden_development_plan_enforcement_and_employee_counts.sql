-- Development-only plan enforcement, payroll draft semantics, finance access and employee summary.

ALTER TABLE private.payroll_runs ADD COLUMN IF NOT EXISTS draft_employee_id uuid REFERENCES public.employees(id) ON DELETE SET NULL;

DROP INDEX IF EXISTS private.payroll_runs_one_active_period_idx;

CREATE UNIQUE INDEX payroll_runs_one_active_period_idx ON private.payroll_runs (
 business_id,period_start,period_end,pay_frequency,
 coalesce(custom_interval_value,0),coalesce(custom_interval_unit,''),
 coalesce(draft_employee_id,'00000000-0000-0000-0000-000000000000'::uuid)
) WHERE status NOT IN ('cancelled','rejected');

CREATE OR REPLACE FUNCTION private.assert_business_finances_access(p_business_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_entitlement record;
BEGIN
 IF p_business_id IS NULL THEN RAISE EXCEPTION 'Business is required' USING errcode='22023'; END IF;
 SELECT * INTO v_entitlement FROM private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
 IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000'; END IF;
 IF NOT coalesce(v_entitlement.entitlements_enforced,false) THEN RETURN; END IF;
 PERFORM private.assert_business_entitlement(p_business_id,'payroll.bulk_workspace',1);
 IF coalesce(v_entitlement.config->>'business_overview','none') NOT IN ('basic','full','advanced') THEN
  RAISE EXCEPTION 'Business Finances are not included in the current subscription plan' USING errcode='42501';
 END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_employee_summary(p_business_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid:=auth.uid(); v_invalid_count integer; v_result jsonb;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
 IF p_business_id IS NULL OR NOT private.user_has_any_business_permission(p_business_id,v_actor,'employees.view') THEN
  RAISE EXCEPTION 'Employee viewing permission required' USING errcode='42501';
 END IF;
 WITH visible AS (
  SELECT e.id,e.status,e.archived_at FROM public.employees e
  WHERE e.business_id=p_business_id AND (
   private.user_has_business_permission(p_business_id,v_actor,'employees.view',e.primary_branch_id,e.department_id)
   OR EXISTS (SELECT 1 FROM public.employee_branch_assignments a
    WHERE a.employee_id=e.id AND a.business_id=p_business_id
     AND (a.valid_to IS NULL OR a.valid_to>=current_date) AND a.valid_from<=current_date
     AND private.user_has_business_permission(p_business_id,v_actor,'employees.view',a.branch_id,e.department_id))
  )
 )
 SELECT count(*) FILTER (WHERE archived_at IS NULL AND status NOT IN ('active','inactive')) INTO v_invalid_count FROM visible;
 IF coalesce(v_invalid_count,0)>0 THEN RAISE EXCEPTION 'Unsupported employee status found. Summary was not calculated.' USING errcode='55000'; END IF;
 WITH visible AS (
  SELECT e.status,e.archived_at FROM public.employees e
  WHERE e.business_id=p_business_id AND (
   private.user_has_business_permission(p_business_id,v_actor,'employees.view',e.primary_branch_id,e.department_id)
   OR EXISTS (SELECT 1 FROM public.employee_branch_assignments a
    WHERE a.employee_id=e.id AND a.business_id=p_business_id
     AND (a.valid_to IS NULL OR a.valid_to>=current_date) AND a.valid_from<=current_date
     AND private.user_has_business_permission(p_business_id,v_actor,'employees.view',a.branch_id,e.department_id))
  )
 )
 SELECT jsonb_build_object('total_count',count(*),
  'active_count',count(*) FILTER (WHERE archived_at IS NULL AND status='active'),
  'inactive_count',count(*) FILTER (WHERE archived_at IS NULL AND status='inactive'),
  'archived_count',count(*) FILTER (WHERE archived_at IS NOT NULL)) INTO v_result FROM visible;
 RETURN coalesce(v_result,jsonb_build_object('total_count',0,'active_count',0,'inactive_count',0,'archived_count',0));
END;
$function$;

REVOKE ALL ON FUNCTION private.assert_business_finances_access(uuid) FROM PUBLIC,anon,authenticated;

REVOKE ALL ON FUNCTION public.get_employee_summary(uuid) FROM PUBLIC,anon;

GRANT EXECUTE ON FUNCTION public.get_employee_summary(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_payroll_draft(p_business_id uuid, p_period_start date, p_period_end date, p_pay_frequency text DEFAULT 'monthly'::text, p_custom_interval_value integer DEFAULT NULL::integer, p_custom_interval_unit text DEFAULT NULL::text, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_role text;
  v_sandbox boolean := false;
  v_run_id uuid;
  v_selected_count integer;
  v_total bigint;
  v_draft_employee_id uuid;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_period_start is null or p_period_end is null or p_period_end < p_period_start then
    raise exception 'A valid business and payroll period are required' using errcode='22023';
  end if;
  if coalesce(p_pay_frequency, '') not in ('daily','weekly','monthly','quarterly','custom') then
    raise exception 'Invalid payroll frequency' using errcode='22023';
  end if;
  if p_pay_frequency='custom' then
    if p_custom_interval_value is null or p_custom_interval_value<1 or p_custom_interval_value>17520
       or p_custom_interval_unit not in ('hours','days','weeks','months','years') then
      raise exception 'A valid custom payroll interval is required' using errcode='22023';
    end if;
  elsif p_custom_interval_value is not null or p_custom_interval_unit is not null then
    raise exception 'Custom interval values are only valid for custom payroll frequency' using errcode='22023';
  end if;
  select bm.role into v_role from public.business_members bm
   where bm.business_id=p_business_id and bm.user_id=v_user;
  if coalesce(v_role,'') <> 'owner' then
    raise exception 'Only the business owner can prepare payroll until team salary permissions are configured' using errcode='42501';
  end if;
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    if coalesce(public.is_dev_payroll_preview(p_business_id),false) then
      v_sandbox := true;
    else
      raise exception 'Business verification is required before payroll can be prepared' using errcode='42501';
    end if;
  end if;
  if p_employee_ids is not null and cardinality(p_employee_ids)=0 then
    raise exception 'Select at least one employee' using errcode='22023';
  end if;
  select count(*) into v_selected_count
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids));
  if v_selected_count=0 then raise exception 'No eligible active employees match this payroll frequency' using errcode='22023'; end if;
  if v_selected_count<>1 then raise exception 'An individual payroll draft must contain exactly one employee. Create a separate draft for each employee.' using errcode='22023'; end if;
  if p_employee_ids is not null and v_selected_count <> cardinality(p_employee_ids) then
    raise exception 'One or more selected employees are inactive, archived, or use a different pay frequency' using errcode='22023';
  end if;

  perform private.assert_payroll_workspace(p_business_id,'per_employee',v_selected_count);
  select e.id into v_draft_employee_id from public.employees e
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
    and e.pay_frequency=p_pay_frequency
    and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
    and (p_employee_ids is null or e.id=any(p_employee_ids)) limit 1;
  if v_draft_employee_id is null then raise exception 'The selected employee could not be confirmed' using errcode='22023'; end if;
  if exists (select 1 from private.payroll_items i join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    where i.business_id=p_business_id and i.employee_id=v_draft_employee_id and r.status not in ('cancelled','rejected')
      and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
        && daterange(p_period_start,p_period_end,'[]')) then
    raise exception 'This employee already has a payroll draft covering this period. Review or cancel the existing draft first.' using errcode='23505';
  end if;
  insert into private.payroll_runs(
    business_id,draft_employee_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,v_draft_employee_id,p_period_start,p_period_end,p_pay_frequency,p_custom_interval_value,p_custom_interval_unit,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,
    department_snapshot,pay_frequency_snapshot,base_salary_kobo,net_pay_kobo
  )
  select p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,e.salary_kobo,e.salary_kobo
    from public.employees e
   where e.business_id=p_business_id and e.archived_at is null and e.status='active'
     and e.pay_frequency=p_pay_frequency
     and (p_pay_frequency<>'custom' or (e.custom_interval_value=p_custom_interval_value and e.custom_interval_unit=p_custom_interval_unit))
     and (p_employee_ids is null or e.id=any(p_employee_ids));

  select coalesce(sum(net_pay_kobo),0) into v_total from private.payroll_items where payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total where id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',jsonb_build_object('employee_count',v_selected_count,'employee_id',v_draft_employee_id,'draft_mode','per_employee','total_obligation_kobo',v_total,'sandbox',v_sandbox,'pay_frequency',p_pay_frequency));
  return v_run_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_payroll_schedule(p_business_id uuid, p_from_date date, p_to_date date)
 RETURNS TABLE(employee_id uuid, employee_name text, job_title text, salary_kobo bigint, pay_frequency text, custom_interval_value integer, custom_interval_unit text, payday_date date, payday_time time without time zone, payday_timezone text, period_start date, period_end date, existing_run_id uuid, existing_run_status text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_cutoff timestamptz;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_business_id is null or not private.user_has_business_permission(p_business_id,auth.uid(),'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',null,null) then
   raise exception 'Only the business owner can view payroll schedules' using errcode='42501';
 end if;
 if p_from_date is null or p_to_date is null or p_to_date<p_from_date or p_to_date-p_from_date>92 then
   raise exception 'Choose a valid schedule date range of up to 93 days' using errcode='22023';
 end if;
 v_cutoff := private.payroll_history_cutoff(p_business_id);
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
         when 'months' then ((date_trunc('month',d.due_date)-make_interval(months=>d.custom_interval_value))::date + least(extract(day from d.pay_schedule_anchor_date)::integer,extract(day from ((date_trunc('month',d.due_date)-make_interval(months=>d.custom_interval_value))+interval '1 month - 1 day'))::integer))
         when 'years' then (make_date(extract(year from d.due_date)::integer-d.custom_interval_value,extract(month from d.pay_schedule_anchor_date)::integer,1) + least(extract(day from d.pay_schedule_anchor_date)::integer,extract(day from (make_date(extract(year from d.due_date)::integer-d.custom_interval_value,extract(month from d.pay_schedule_anchor_date)::integer,1)+interval '1 month - 1 day'))::integer))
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
   on r.business_id=p.business_id and r.status not in ('cancelled','rejected')
  and (v_cutoff is null or r.period_end>=v_cutoff::date)
  and exists (select 1 from private.payroll_items i
    where i.business_id=p.business_id and i.payroll_run_id=r.id and i.employee_id=p.id
      and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
        && daterange(p.run_period_start,p.run_period_end,'[]'))
 order by p.due_date,p.payday_time,p.full_name;
end;
$function$;

CREATE OR REPLACE FUNCTION public.create_unified_payroll_draft(p_business_id uuid, p_window_start date, p_window_end date, p_employee_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid:=auth.uid();
  v_sandbox boolean:=false;
  v_run_id uuid;
  v_expected integer;
  v_found integer;
  v_total bigint;
  v_plan record;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_business_id is null or p_window_start is null or p_window_end is null or p_window_end<p_window_start then
    raise exception 'A valid business and payroll window are required' using errcode='22023';
  end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'Only the business owner can prepare payroll until team salary permissions are configured' using errcode='42501';
  end if;
  select * into v_plan from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
  if v_plan.plan_code='business' and p_employee_ids is not null then
    raise exception 'Business/Enterprise payroll automatically includes every active employee. Create the full draft, then edit the saved draft.' using errcode='42501';
  end if;
  perform private.assert_payroll_workspace(p_business_id,'combined',null);
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.verification_status='verified') then
    if coalesce(public.is_dev_payroll_preview(p_business_id),false) then
      v_sandbox:=true;
    else
      raise exception 'Business verification is required before payroll can be prepared' using errcode='42501';
    end if;
  end if;

  if p_employee_ids is not null then
    if cardinality(p_employee_ids)=0 or array_position(p_employee_ids,null) is not null then
      raise exception 'Select at least one employee' using errcode='22023';
    end if;
    select count(distinct x) into v_expected from unnest(p_employee_ids) x;
    if v_expected<>cardinality(p_employee_ids) then raise exception 'An employee can only appear once in a payroll' using errcode='22023'; end if;
    select count(*) into v_found
    from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active'
      and e.id=any(p_employee_ids);
    if v_found<>v_expected then raise exception 'One or more selected employees are inactive, archived or belong to another business' using errcode='22023'; end if;
  else
    select count(*) into v_expected from public.employees e
    where e.business_id=p_business_id and e.archived_at is null and e.status='active';
  end if;

  if v_expected=0 then raise exception 'There are no active employees to include in this payroll' using errcode='22023'; end if;
perform private.assert_payroll_workspace(p_business_id,'combined',v_expected);

  if exists (
    select 1
    from private.payroll_items i
    join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
    where i.business_id=p_business_id
      and r.status not in ('cancelled','rejected')
      and (p_employee_ids is null or i.employee_id=any(p_employee_ids))
      and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),
                    coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
          && daterange(p_window_start,p_window_end,'[]')
  ) then
    raise exception 'One or more selected employees already appear in a payroll covering this window. Review the existing draft or choose a different window.' using errcode='23505';
  end if;

  insert into private.payroll_runs(
    business_id,period_start,period_end,pay_frequency,custom_interval_value,custom_interval_unit,
    is_sandbox,created_by,updated_by
  )
  values(p_business_id,p_window_start,p_window_end,'mixed',null,null,v_sandbox,v_user,v_user)
  returning id into v_run_id;

  insert into private.payroll_items(
    business_id,payroll_run_id,employee_id,employee_name_snapshot,job_title_snapshot,department_snapshot,
    pay_frequency_snapshot,base_salary_kobo,allowances_kobo,deductions_kobo,net_pay_kobo,
    payday_date_snapshot,payday_time_snapshot,payday_timezone_snapshot,
    pay_period_start_snapshot,pay_period_end_snapshot,pay_schedule_configured_snapshot,
    branch_id_snapshot,department_id_snapshot,branch_allocations_snapshot
  )
  select
    p_business_id,v_run_id,e.id,e.full_name,e.job_title,e.department,e.pay_frequency,
    e.salary_kobo,0,0,e.salary_kobo,s.payday_date,s.payday_time,s.payday_timezone,
    coalesce(s.period_start,p_window_start),coalesce(s.period_end,p_window_end),e.pay_schedule_configured,
    e.primary_branch_id,e.department_id,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'branch_id',a.branch_id,'allocation_percent',a.allocation_percent,'is_primary',a.is_primary,
        'valid_from',a.valid_from,'valid_to',a.valid_to
      ) order by a.is_primary desc,a.valid_from)
      from public.employee_branch_assignments a
      where a.employee_id=e.id and a.valid_from<=p_window_end
        and coalesce(a.valid_to,'infinity'::date)>=p_window_start
    ),'[]'::jsonb)
  from public.employees e
  left join lateral (
    select s1.period_start,s1.period_end,s1.payday_date,s1.payday_time,s1.payday_timezone
    from public.get_payroll_schedule(p_business_id,p_window_start,p_window_end) s1
    where s1.employee_id=e.id order by s1.payday_date limit 1
  ) s on true
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
    and (p_employee_ids is null or e.id=any(p_employee_ids));

  select coalesce(sum(net_pay_kobo),0) into v_total
  from private.payroll_items where business_id=p_business_id and payroll_run_id=v_run_id;
  update private.payroll_runs set total_obligation_kobo=v_total,updated_at=now()
  where business_id=p_business_id and id=v_run_id;
  insert into private.payroll_audit_log(business_id,payroll_run_id,actor_user_id,action,after_data)
  values(p_business_id,v_run_id,v_user,'created',
    jsonb_build_object('employee_count',v_expected,'total_obligation_kobo',v_total,'sandbox',v_sandbox,'unified_batch',true,
      'window_start',p_window_start,'window_end',p_window_end));
  return v_run_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_unified_payroll_candidates(p_business_id uuid, p_window_start date, p_window_end date)
 RETURNS TABLE(employee_id uuid, full_name text, job_title text, department_id uuid, department_name text, primary_branch_id uuid, branch_name text, salary_kobo bigint, pay_frequency text, custom_interval_value integer, custom_interval_unit text, schedule_configured boolean, suggested_period_start date, suggested_period_end date, suggested_payday_date date, suggested_payday_time time without time zone, suggested_payday_timezone text, branch_allocations jsonb, already_in_open_payroll boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_plan record;
begin
  if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,auth.uid(),'payroll.prepare',null,null) or not private.user_has_business_permission(p_business_id,auth.uid(),'salary.view',null,null) then
    raise exception 'Only the business owner can view salary and payroll preparation data' using errcode='42501';
  end if;
  if p_window_start is null or p_window_end is null or p_window_end<p_window_start then
    raise exception 'A valid payroll window is required' using errcode='22023';
  end if;

  select * into v_plan from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
  perform private.assert_payroll_workspace(p_business_id,coalesce(v_plan.config->>'draft_mode',''),null);

  return query
  select
    e.id,e.full_name,e.job_title,e.department_id,d.name,e.primary_branch_id,b.name,e.salary_kobo,
    e.pay_frequency,e.custom_interval_value,e.custom_interval_unit,e.pay_schedule_configured,
    coalesce(s.period_start,p_window_start),coalesce(s.period_end,p_window_end),
    s.payday_date,s.payday_time,s.payday_timezone,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'branch_id',a.branch_id,'allocation_percent',a.allocation_percent,'is_primary',a.is_primary,
        'valid_from',a.valid_from,'valid_to',a.valid_to
      ) order by a.is_primary desc,a.valid_from)
      from public.employee_branch_assignments a
      where a.employee_id=e.id and a.valid_from<=p_window_end
        and coalesce(a.valid_to,'infinity'::date)>=p_window_start
    ),'[]'::jsonb),
    exists(
      select 1
      from private.payroll_items i
      join private.payroll_runs r on r.id=i.payroll_run_id and r.business_id=i.business_id
      where i.business_id=p_business_id and i.employee_id=e.id
        and r.status not in ('cancelled','rejected')
        and daterange(coalesce(i.pay_period_start_snapshot,r.period_start),
                      coalesce(i.pay_period_end_snapshot,r.period_end),'[]')
            && daterange(p_window_start,p_window_end,'[]')
    )
  from public.employees e
  left join public.departments d on d.id=e.department_id and d.business_id=e.business_id
  left join public.branches b on b.id=e.primary_branch_id and b.business_id=e.business_id
  left join lateral (
    select s1.period_start,s1.period_end,s1.payday_date,s1.payday_time,s1.payday_timezone
    from public.get_payroll_schedule(p_business_id,p_window_start,p_window_end) s1
    where s1.employee_id=e.id
    order by s1.payday_date
    limit 1
  ) s on true
  where e.business_id=p_business_id and e.archived_at is null and e.status='active'
  order by e.full_name,e.id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_payroll_workspace(p_business_id uuid, p_period_start date DEFAULT (date_trunc('month'::text, (CURRENT_DATE)::timestamp with time zone))::date, p_period_end date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_result jsonb; v_cutoff timestamptz; v_entitlement record; v_report_tier text;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Not authorised to view payroll' using errcode='42501'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Invalid payroll reporting period' using errcode='22023'; end if;
 select * into v_entitlement from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
 if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
 if not coalesce(v_entitlement.entitlements_enforced,false) then v_report_tier:='executive_business_intelligence';
 else v_report_tier:=coalesce(v_entitlement.config->>'financial_reports','none'); end if;
 if v_report_tier='none' then raise exception 'Payroll reports are not included in the current subscription plan' using errcode='42501'; end if;
 if v_report_tier='basic' then
   if p_period_start<>date_trunc('month',p_period_start::timestamp)::date
      or p_period_end<>least((date_trunc('month',p_period_start::timestamp)+interval '1 month - 1 day')::date,current_date) then
     raise exception 'Starter reports use standard monthly periods. Choose the first day through the last day of the month, or today for the current month.' using errcode='22023';
   end if;
 elsif v_report_tier in ('detailed_payroll_employee_salary_monthly_annual_pdf_excel_custom_dates','executive_business_intelligence') then
   perform private.assert_business_entitlement(p_business_id,'reports.advanced',1);
 else raise exception 'Payroll reporting configuration is invalid' using errcode='55000';
 end if;
 v_cutoff := private.payroll_history_cutoff(p_business_id);
 if v_cutoff is not null and p_period_start<v_cutoff::date then
   raise exception 'This report period is older than the payroll history included in your subscription' using errcode='42501';
 end if;
 select jsonb_build_object(
  'summary',jsonb_build_object(
   'total_obligation_kobo',coalesce(sum(r.total_obligation_kobo),0),
   'total_paid_kobo',coalesce((select sum(i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0),
   'total_outstanding_kobo',coalesce((select sum(greatest(i.net_pay_kobo-i.amount_paid_kobo,0)) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0),
   'employees_included',coalesce((select count(distinct i.employee_id) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0)
  ),
  'runs',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'period_start',x.period_start,'period_end',x.period_end,'status',x.status,'pay_frequency',x.pay_frequency,'custom_interval_value',x.custom_interval_value,'custom_interval_unit',x.custom_interval_unit,'total_obligation_kobo',x.total_obligation_kobo,'is_sandbox',x.is_sandbox,'created_at',x.created_at) order by x.created_at desc) from private.payroll_runs x where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end),'[]'::jsonb),
  'trend',coalesce((select jsonb_agg(jsonb_build_object('month',m,'obligation_kobo',ob,'paid_kobo',pd) order by m) from (
    select date_trunc('month',x.period_start)::date m,sum(x.total_obligation_kobo) ob,
      sum((select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i where i.payroll_run_id=x.id)) pd
    from private.payroll_runs x where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.status in ('processing','partially_paid','paid') and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox
    group by 1 order by 1 desc limit 12
  ) t),'[]'::jsonb)
 ) into v_result
 from private.payroll_runs r
 where r.business_id=p_business_id and (v_cutoff is null or r.period_end>=v_cutoff::date) and r.period_start>=p_period_start and r.period_end<=p_period_end and r.status in ('approved','processing','partially_paid','paid') and not r.is_sandbox;
 return coalesce(v_result,jsonb_build_object('summary',jsonb_build_object('total_obligation_kobo',0,'total_paid_kobo',0,'total_outstanding_kobo',0,'employees_included',0),'runs','[]'::jsonb,'trend','[]'::jsonb));
end; $function$;

CREATE OR REPLACE FUNCTION public.get_business_financial_overview(p_business_id uuid, p_days integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_days integer;
  v_start date;
  v_result jsonb;
  v_overview_tier text;
  v_entitlement record;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  select * into v_entitlement from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
if not coalesce(v_entitlement.entitlements_enforced,false) then
  v_overview_tier:='advanced';
else
  v_overview_tier:=v_entitlement.config->>'business_overview';
  if v_overview_tier not in ('basic','full','advanced') then raise exception 'Business financial overview is not included in the current subscription plan' using errcode='42501'; end if;
  if v_overview_tier in ('full','advanced') then perform private.assert_business_entitlement(p_business_id,'reports.advanced',1); end if;
end if;
  if p_days is null or p_days not in (7,30,90) or (v_overview_tier='basic' and p_days not in (7,30)) then
    raise exception 'Invalid period. Choose 7, 30 or 90 days.';
  end if;
  v_days := p_days;
  if not exists (select 1 from public.businesses b where b.id=p_business_id and b.currency='NGN') then
    raise exception 'Business not found or unsupported currency';
  end if;
  v_start := current_date - (v_days - 1);

  select jsonb_build_object(
    'days',v_days,
    'summary',jsonb_build_object(
      'total_income_kobo',coalesce(sum(t.amount_kobo) filter (where t.transaction_type='income'),0),
      'total_expenses_kobo',coalesce(sum(t.amount_kobo) filter (where t.transaction_type='expense'),0),
      'transaction_count',count(t.id),
      'net_kobo',coalesce(sum(t.amount_kobo) filter (where t.transaction_type='income'),0)
        - coalesce(sum(t.amount_kobo) filter (where t.transaction_type='expense'),0)
    ),
    'trend',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'date',to_char(d.day::date,'YYYY-MM-DD'),
        'income_kobo',coalesce(x.income_kobo,0),
        'expense_kobo',coalesce(x.expense_kobo,0),
        'net_kobo',coalesce(x.income_kobo,0)-coalesce(x.expense_kobo,0)
      ) order by d.day),'[]'::jsonb)
      from generate_series(v_start,current_date,interval '1 day') as d(day)
      left join (
        select transaction_date,
          sum(amount_kobo) filter (where transaction_type='income') as income_kobo,
          sum(amount_kobo) filter (where transaction_type='expense') as expense_kobo
        from private.business_transactions
        where business_id=p_business_id and status='completed'
          and transaction_date between v_start and current_date
        group by transaction_date
      ) x on x.transaction_date=d.day::date
    ),
    'channels',case when v_overview_tier='basic' then '[]'::jsonb else (
      select coalesce(jsonb_agg(jsonb_build_object('payment_method',c.payment_method,'amount_kobo',c.amount_kobo) order by c.amount_kobo desc),'[]'::jsonb)
      from (
        select payment_method,sum(amount_kobo) as amount_kobo
        from private.business_transactions
        where business_id=p_business_id and status='completed' and transaction_type='income'
          and transaction_date between v_start and current_date
        group by payment_method
      ) c
    ) end,
    'transactions',(
      select coalesce(jsonb_agg(jsonb_build_object(
        'id',r.id,'transaction_type',r.transaction_type,'amount_kobo',r.amount_kobo,
        'payment_method',r.payment_method,'category',r.category,'description',r.description,
        'transaction_date',r.transaction_date,'status',r.status,'created_at',r.created_at,
        'correction_of_transaction_id',r.correction_of_transaction_id
      ) order by r.transaction_date desc,r.created_at desc),'[]'::jsonb)
      from (
        select * from private.business_transactions
        where business_id=p_business_id and transaction_date between v_start and current_date
        order by transaction_date desc,created_at desc limit 30
      ) r
    )
  ) into v_result
  from private.business_transactions t
  where t.business_id=p_business_id and t.status='completed'
    and t.transaction_date between v_start and current_date;

  return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_payroll_intelligence_context(p_business_id uuid, p_period_start date, p_period_end date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end>p_period_start+interval '24 months' then raise exception 'Choose a valid payroll intelligence period of no more than 24 months' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and (not private.user_has_business_permission(p_business_id,v_actor,'payroll.view',null,null)
  or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null)
  or not private.user_has_business_permission(p_business_id,v_actor,'payroll.intelligence.view',null,null)) then
  raise exception 'Payroll intelligence, payroll and salary-view permissions are required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'payroll.intelligence_assistant',null);
 v_cutoff:=private.payroll_history_cutoff(p_business_id);
 if v_cutoff is not null and p_period_start<v_cutoff::date then
   raise exception 'Payroll intelligence cannot access data older than the history included in this plan' using errcode='42501';
 end if;
 select jsonb_build_object(
  'business_id',p_business_id,'period_start',p_period_start,'period_end',p_period_end,
  'workforce',jsonb_build_object('active_employees',(select count(*) from public.employees e where e.business_id=p_business_id and e.archived_at is null and e.status='active'),
   'employees_by_pay_frequency',coalesce((select jsonb_object_agg(pay_frequency,total) from (select e.pay_frequency,count(*) total from public.employees e where e.business_id=p_business_id and e.archived_at is null and e.status='active' group by e.pay_frequency) x),'{}'::jsonb)),
  'payroll',jsonb_build_object(
   'run_count',(select count(*) from private.payroll_runs r where r.business_id=p_business_id and r.created_at::date between p_period_start and p_period_end),
   'pending_approval_count',(select count(*) from private.payroll_runs r where r.business_id=p_business_id and r.status='pending_approval'),
   'released_obligation_kobo',(select coalesce(sum(r.total_obligation_kobo),0) from private.payroll_runs r where r.business_id=p_business_id and r.executed_at is not null and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end and r.status in ('processing','partially_paid','paid')),
   'paid_amount_kobo',(select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i join private.payroll_runs r on r.business_id=i.business_id and r.id=i.payroll_run_id where i.business_id=p_business_id and r.executed_at is not null and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end and r.status in ('processing','partially_paid','paid')),
   'outstanding_amount_kobo',(select coalesce(sum(greatest(i.net_pay_kobo-i.amount_paid_kobo,0)),0) from private.payroll_items i join private.payroll_runs r on r.business_id=i.business_id and r.id=i.payroll_run_id where i.business_id=p_business_id and r.executed_at is not null and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end and r.status in ('processing','partially_paid','paid')),
   'payment_failure_count',(select count(*) from private.payroll_payment_failures f where f.business_id=p_business_id and f.created_at::date between p_period_start and p_period_end),
   'monthly_trend',coalesce((select jsonb_agg(jsonb_build_object('month',m.month_start,'run_count',coalesce(x.run_count,0),'obligation_kobo',coalesce(x.obligation_kobo,0),'paid_kobo',coalesce(x.paid_kobo,0)) order by m.month_start)
    from generate_series(date_trunc('month',p_period_start::timestamp),date_trunc('month',p_period_end::timestamp),interval '1 month') m(month_start)
    left join lateral (select count(*) run_count,sum(r.total_obligation_kobo) obligation_kobo,
      sum((select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i where i.business_id=r.business_id and i.payroll_run_id=r.id)) paid_kobo
     from private.payroll_runs r where r.business_id=p_business_id and r.executed_at is not null and r.status in ('processing','partially_paid','paid')
      and date_trunc('month',r.executed_at at time zone 'Africa/Lagos')=m.month_start and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end) x on true),'[]'::jsonb)),
  'guardian',jsonb_build_object('open_critical_findings',(select count(*) from private.payroll_guardian_findings f join private.payroll_runs r on r.id=f.payroll_run_id and r.business_id=f.business_id where f.business_id=p_business_id and f.status='open' and f.severity='critical' and r.created_at::date between p_period_start and p_period_end),
   'open_warning_findings',(select count(*) from private.payroll_guardian_findings f join private.payroll_runs r on r.id=f.payroll_run_id and r.business_id=f.business_id where f.business_id=p_business_id and f.status='open' and f.severity='warning' and r.created_at::date between p_period_start and p_period_end))
 ) into v_result;
 return v_result;
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_business_transaction(p_business_id uuid, p_transaction_type text, p_amount_kobo bigint, p_payment_method text, p_category text, p_transaction_date date, p_description text DEFAULT NULL::text, p_idempotency_key text DEFAULT NULL::text, p_correction_of_transaction_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_id uuid;
  v_row jsonb;
  v_key text := coalesce(nullif(btrim(p_idempotency_key),''),gen_random_uuid()::text);
  v_existing private.business_transactions%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  perform private.assert_business_finances_access(p_business_id);
  if p_transaction_type not in ('income','expense') then raise exception 'Choose income or expense'; end if;
  if p_amount_kobo is null or p_amount_kobo <= 0 then raise exception 'Amount must be greater than zero'; end if;
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_transaction_date is null or p_transaction_date > current_date then raise exception 'Transaction date cannot be in the future'; end if;
  if p_description is not null and char_length(p_description) > 500 then raise exception 'Description is too long'; end if;
  if char_length(v_key) not between 8 and 128 then raise exception 'Invalid idempotency key'; end if;
  if not exists (select 1 from public.businesses b where b.id=p_business_id and b.currency='NGN') then
    raise exception 'Business not found or unsupported currency';
  end if;

  if p_correction_of_transaction_id is not null and not exists (
    select 1 from private.business_transactions original
    where original.id=p_correction_of_transaction_id
      and original.business_id=p_business_id and original.status='voided'
  ) then
    raise exception 'A correction must link to a voided transaction in this business';
  end if;

  insert into private.business_transactions (
    business_id,transaction_type,amount_kobo,payment_method,category,
    description,transaction_date,created_by,idempotency_key,correction_of_transaction_id
  ) values (
    p_business_id,p_transaction_type,p_amount_kobo,p_payment_method,btrim(p_category),
    nullif(btrim(coalesce(p_description,'')),''),p_transaction_date,v_user,v_key,
    p_correction_of_transaction_id
  )
  on conflict do nothing
  returning id into v_id;

  if v_id is null then
    select * into v_existing
    from private.business_transactions
    where business_id=p_business_id and idempotency_key=v_key;
    if v_existing.id is null then
      raise exception 'Transaction could not be recorded because of a conflicting record';
    end if;
    if v_existing.transaction_type is distinct from p_transaction_type
       or v_existing.amount_kobo is distinct from p_amount_kobo
       or v_existing.payment_method is distinct from p_payment_method
       or v_existing.category is distinct from btrim(p_category)
       or v_existing.transaction_date is distinct from p_transaction_date
       or v_existing.description is distinct from nullif(btrim(coalesce(p_description,'')),'')
       or v_existing.correction_of_transaction_id is distinct from p_correction_of_transaction_id then
      raise exception 'This idempotency key was already used for different transaction details';
    end if;
    return v_existing.id;
  end if;

  select to_jsonb(t) into v_row from private.business_transactions t where t.id=v_id;
  insert into private.business_financial_audit_log (
    business_id,transaction_id,actor_user_id,operation,after_record
  ) values (p_business_id,v_id,v_user,'CREATE',v_row);
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.update_transaction_metadata(p_business_id uuid, p_transaction_id uuid, p_payment_method text, p_category text, p_description text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  perform private.assert_business_finances_access(p_business_id);
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_description is not null and char_length(p_description)>500 then raise exception 'Description is too long'; end if;
  if p_reason is null or char_length(btrim(p_reason))<10 or char_length(p_reason)>500 then
    raise exception 'Please provide an edit reason of at least 10 characters';
  end if;

  select to_jsonb(t) into v_before
  from private.business_transactions t
  where t.id=p_transaction_id and t.business_id=p_business_id and t.status='completed'
  for update;
  if v_before is null then raise exception 'Transaction not found or already voided'; end if;

  update private.business_transactions
  set payment_method=p_payment_method,
      category=btrim(p_category),
      description=nullif(btrim(coalesce(p_description,'')),''),
      updated_by=v_user,
      updated_at=now()
  where id=p_transaction_id and business_id=p_business_id
  returning to_jsonb(private.business_transactions.*) into v_after;

  insert into private.business_financial_audit_log (
    business_id,transaction_id,actor_user_id,operation,reason,before_record,after_record
  ) values (
    p_business_id,p_transaction_id,v_user,'UPDATE_METADATA',btrim(p_reason),v_before,v_after
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.void_business_transaction(p_business_id uuid, p_transaction_id uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_before jsonb;
  v_after jsonb;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  perform private.assert_business_finances_access(p_business_id);
  if p_reason is null or char_length(btrim(p_reason)) < 10 or char_length(p_reason) > 500 then
    raise exception 'Please provide a reason of at least 10 characters';
  end if;
  select to_jsonb(t) into v_before
  from private.business_transactions t
  where t.id=p_transaction_id and t.business_id=p_business_id and t.status='completed'
  for update;
  if v_before is null then raise exception 'Transaction not found or already voided'; end if;
  update private.business_transactions
  set status='voided', voided_at=now(), void_reason=btrim(p_reason),
      updated_by=v_user, updated_at=now()
  where id=p_transaction_id and business_id=p_business_id
  returning to_jsonb(private.business_transactions.*) into v_after;
  insert into private.business_financial_audit_log (
    business_id, transaction_id, actor_user_id, operation, reason, before_record, after_record
  ) values (p_business_id,p_transaction_id,v_user,'VOID',btrim(p_reason),v_before,v_after);
end;
$function$;

UPDATE public.subscription_plan_entitlements e SET is_enabled=true
 FROM public.subscription_plans p
 WHERE e.plan_id=p.id AND p.plan_code='business'
 AND e.feature_key IN ('enterprise.account_management','payroll.intelligence_assistant');