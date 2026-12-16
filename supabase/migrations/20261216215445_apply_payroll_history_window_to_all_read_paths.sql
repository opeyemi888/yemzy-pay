-- Apply configured payroll history windows to every user-facing payroll read path.
-- Uses payroll period end (not row creation time) to define accessible history.
-- Function definitions are the exact deployed Development versions.

CREATE OR REPLACE FUNCTION public.get_payroll_history(p_business_id uuid, p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_cutoff timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Not authorised to view payroll history' using errcode='42501'; end if;
 if p_limit is null or p_offset is null or p_limit<1 or p_limit>100 or p_offset<0 then raise exception 'Invalid history pagination' using errcode='22023'; end if;
v_cutoff := private.payroll_history_cutoff(p_business_id);
 return coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'period_start',r.period_start,'period_end',r.period_end,'status',r.status,'pay_frequency',r.pay_frequency,'custom_interval_value',r.custom_interval_value,'custom_interval_unit',r.custom_interval_unit,'total_obligation_kobo',r.total_obligation_kobo,'created_at',r.created_at,'is_sandbox',r.is_sandbox) order by r.created_at desc)
 from (select * from private.payroll_runs where business_id=p_business_id and (v_cutoff is null or period_end>=v_cutoff::date) order by created_at desc limit p_limit offset p_offset) r),'[]'::jsonb);
end; $function$


CREATE OR REPLACE FUNCTION public.get_payroll_run_detail(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
  if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null)
     or not private.user_has_business_permission(p_business_id,v_user,'salary.view',null,null) then
    raise exception 'Not authorised to view salary details' using errcode='42501';
  end if;
  v_cutoff := private.payroll_history_cutoff(p_business_id);
  select jsonb_build_object('run',to_jsonb(r),'items',coalesce((
    select jsonb_agg(jsonb_build_object(
      'id',i.id,'employee_id',i.employee_id,'employee_name',i.employee_name_snapshot,'job_title',i.job_title_snapshot,
      'department',i.department_snapshot,'pay_frequency',i.pay_frequency_snapshot,'base_salary_kobo',i.base_salary_kobo,
      'allowances_kobo',i.allowances_kobo,'deductions_kobo',i.deductions_kobo,'net_pay_kobo',i.net_pay_kobo,
      'compensation_components',i.compensation_components_snapshot,
      'amount_paid_kobo',i.amount_paid_kobo,'payment_status',i.payment_status,
      'payday_date',i.payday_date_snapshot,'payday_time',i.payday_time_snapshot,'payday_timezone',i.payday_timezone_snapshot,
      'pay_period_start',coalesce(i.pay_period_start_snapshot,r.period_start),'pay_period_end',coalesce(i.pay_period_end_snapshot,r.period_end),
      'payments',coalesce((select jsonb_agg(to_jsonb(p) order by p.payment_date desc,p.created_at desc) from private.payroll_payments p where p.payroll_item_id=i.id),'[]'::jsonb),
      'payment_failures',coalesce((select jsonb_agg(to_jsonb(f) order by f.attempt_date desc,f.created_at desc) from private.payroll_payment_failures f where f.payroll_item_id=i.id),'[]'::jsonb)
    ) order by i.employee_name_snapshot) from private.payroll_items i where i.payroll_run_id=r.id
  ),'[]'::jsonb),'audit',coalesce((
    select jsonb_agg(jsonb_build_object('action',a.action,'reason',a.reason,'created_at',a.created_at,'actor_user_id',a.actor_user_id) order by a.created_at desc)
    from private.payroll_audit_log a where a.payroll_run_id=r.id
  ),'[]'::jsonb)) into v_result
  from private.payroll_runs r where r.id=p_payroll_run_id and r.business_id=p_business_id and (v_cutoff is null or r.period_end>=v_cutoff::date);
  if v_result is null then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.get_payroll_approval_status(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Business owner access required' using errcode='42501'; end if;
 v_cutoff := private.payroll_history_cutoff(p_business_id);
if not exists(select 1 from private.payroll_runs where business_id=p_business_id and id=p_payroll_run_id and (v_cutoff is null or period_end>=v_cutoff::date)) then raise exception 'Payroll run not found' using errcode='22023'; end if;
 select coalesce(jsonb_agg(jsonb_build_object(
  'step_id',s.id,'stage_order',s.stage_order,'stage_name',st.stage_name,'status',s.status,
  'required_approvals',s.required_approvals,'approval_count',(select count(*) from public.payroll_run_approval_decisions d where d.approval_step_id=s.id and d.decision='approve'),
  'assigned_user_id',s.assigned_user_id,'approver_role_id',st.approver_role_id,
  'decisions',(select coalesce(jsonb_agg(jsonb_build_object('approver_user_id',d.approver_user_id,'decision',d.decision,'reason',d.reason,'created_at',d.created_at) order by d.created_at),'[]'::jsonb)
    from public.payroll_run_approval_decisions d where d.approval_step_id=s.id)
 ) order by s.stage_order),'[]'::jsonb)
 into v_result
 from public.payroll_run_approval_steps s
 left join public.business_payroll_approval_stages st on st.id=s.stage_id
 where s.business_id=p_business_id and s.payroll_run_id=p_payroll_run_id;
 return v_result;
end;
$function$


CREATE OR REPLACE FUNCTION public.get_payroll_workspace(p_business_id uuid, p_period_start date DEFAULT (date_trunc('month'::text, (CURRENT_DATE)::timestamp with time zone))::date, p_period_end date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_role text; v_result jsonb; v_cutoff timestamptz;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 select bm.role into v_role from public.business_members bm where bm.business_id=p_business_id and bm.user_id=v_user;
 if not private.user_has_business_permission(p_business_id,v_user,'payroll.view',null,null) then raise exception 'Not authorised to view payroll' using errcode='42501'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start then raise exception 'Invalid payroll reporting period' using errcode='22023'; end if;
v_cutoff := private.payroll_history_cutoff(p_business_id);
 select jsonb_build_object(
  'summary',jsonb_build_object(
   'total_obligation_kobo',coalesce(sum(r.total_obligation_kobo),0),
   'total_paid_kobo',coalesce((select sum(i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0),
   'total_outstanding_kobo',coalesce((select sum(i.net_pay_kobo-i.amount_paid_kobo) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0),
   'employees_included',coalesce((select count(*) from private.payroll_items i join private.payroll_runs x on x.id=i.payroll_run_id where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end and x.status in ('approved','processing','partially_paid','paid') and not x.is_sandbox),0)
  ),
  'runs',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'period_start',x.period_start,'period_end',x.period_end,'status',x.status,'pay_frequency',x.pay_frequency,'custom_interval_value',x.custom_interval_value,'custom_interval_unit',x.custom_interval_unit,'total_obligation_kobo',x.total_obligation_kobo,'is_sandbox',x.is_sandbox,'created_at',x.created_at) order by x.created_at desc) from private.payroll_runs x where x.business_id=p_business_id and (v_cutoff is null or x.period_end>=v_cutoff::date) and x.period_start>=p_period_start and x.period_end<=p_period_end),'[]'::jsonb),
  'trend',coalesce((select jsonb_agg(jsonb_build_object('month',m,'obligation_kobo',ob,'paid_kobo',pd) order by m) from (
    select date_trunc('month',x.period_start)::date m,sum(x.total_obligation_kobo) ob,
      sum((select coalesce(sum(i.amount_paid_kobo),0) from private.payroll_items i where i.payroll_run_id=x.id)) pd
    from private.payroll_runs x where x.business_id=p_business_id and x.status in ('processing','partially_paid','paid') and x.period_start>=p_period_start and x.period_end<=p_period_end and not x.is_sandbox
    group by 1 order by 1 desc limit 12
  ) t),'[]'::jsonb)
 ) into v_result
 from private.payroll_runs r
 where r.business_id=p_business_id and (v_cutoff is null or r.period_end>=v_cutoff::date) and r.period_start>=p_period_start and r.period_end<=p_period_end and r.status in ('approved','processing','partially_paid','paid') and not r.is_sandbox;
 return coalesce(v_result,jsonb_build_object('summary',jsonb_build_object('total_obligation_kobo',0,'total_paid_kobo',0,'total_outstanding_kobo',0,'employees_included',0),'runs','[]'::jsonb,'trend','[]'::jsonb));
end; $function$


CREATE OR REPLACE FUNCTION public.get_payroll_guardian_findings(p_business_id uuid, p_payroll_run_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_actor uuid:=auth.uid(); v_result jsonb; v_cutoff timestamptz;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id)
     and not private.user_has_any_business_permission(p_business_id,v_actor,'payroll.guardian.manage') then
    raise exception 'Payroll Guardian permission required' using errcode='42501';
  end if;
  perform private.assert_business_entitlement(p_business_id,'payroll.guardian',null);
v_cutoff := private.payroll_history_cutoff(p_business_id);
if v_cutoff is not null and not exists(select 1 from private.payroll_runs where business_id=p_business_id and id=p_payroll_run_id and period_end>=v_cutoff::date) then raise exception 'Payroll record not found' using errcode='P0002'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',f.id,'payroll_item_id',f.payroll_item_id,'employee_id',f.employee_id,
    'code',f.code,'severity',f.severity,'message',f.message,'comparison_basis',f.comparison_basis,
    'previous_value_kobo',f.previous_value_kobo,'current_value_kobo',f.current_value_kobo,
    'status',f.status,'detected_at',f.detected_at,'reviewed_by',f.reviewed_by,
    'reviewed_at',f.reviewed_at,'review_reason',f.review_reason
  ) order by case f.severity when 'critical' then 0 when 'warning' then 1 else 2 end,f.detected_at desc),'[]'::jsonb)
  into v_result from private.payroll_guardian_findings f
  join private.payroll_items pi on pi.id=f.payroll_item_id
  join public.employees e on e.id=pi.employee_id and e.business_id=pi.business_id
  where f.business_id=p_business_id and f.payroll_run_id=p_payroll_run_id
    and (
      public.is_business_owner(p_business_id)
      or (
        private.user_has_business_permission(p_business_id,v_actor,'payroll.guardian.manage',e.primary_branch_id,e.department_id)
        and private.user_has_business_permission(p_business_id,v_actor,'salary.view',e.primary_branch_id,e.department_id)
      )
    );
  return v_result;
end;
$function$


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
   on r.business_id=p.business_id and r.period_start=p.run_period_start and r.period_end=p.run_period_end
  and r.pay_frequency=p.pay_frequency
  and r.custom_interval_value is not distinct from p.custom_interval_value
  and r.custom_interval_unit is not distinct from p.custom_interval_unit
  and r.status<>'cancelled'
  and (v_cutoff is null or r.period_end>=v_cutoff::date)
 order by p.due_date,p.payday_time,p.full_name;
end;
$function$

