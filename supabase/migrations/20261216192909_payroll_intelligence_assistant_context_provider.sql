insert into public.access_permissions(permission_key,category,description)
values ('payroll.intelligence.view','Payroll','View structured payroll intelligence insights and assistant context.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

create or replace function public.get_payroll_intelligence_context(p_business_id uuid,p_period_start date,p_period_end date)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
 if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end>p_period_start+interval '24 months' then
  raise exception 'Choose a valid payroll intelligence period of no more than 24 months' using errcode='22023'; end if;
 if not public.is_business_owner(p_business_id) and (
  not private.user_has_business_permission(p_business_id,v_actor,'payroll.view',null,null)
  or not private.user_has_business_permission(p_business_id,v_actor,'salary.view',null,null)
  or not private.user_has_business_permission(p_business_id,v_actor,'payroll.intelligence.view',null,null)
 ) then raise exception 'Payroll intelligence, payroll and salary-view permissions are required' using errcode='42501'; end if;
 perform private.assert_business_entitlement(p_business_id,'payroll.intelligence',null);
 select jsonb_build_object(
  'business_id',p_business_id,'period_start',p_period_start,'period_end',p_period_end,
  'workforce',jsonb_build_object(
   'active_employees',(select count(*) from public.employees e where e.business_id=p_business_id and e.archived_at is null and e.status='active'),
   'employees_by_pay_frequency',coalesce((select jsonb_object_agg(pay_frequency,total) from (select e.pay_frequency,count(*) total from public.employees e where e.business_id=p_business_id and e.archived_at is null and e.status='active' group by e.pay_frequency) x),'{}'::jsonb)
  ),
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
      and date_trunc('month',r.executed_at at time zone 'Africa/Lagos')=m.month_start and (r.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end) x on true),'[]'::jsonb)
  ),
  'guardian',jsonb_build_object(
   'open_critical_findings',(select count(*) from private.payroll_guardian_findings f join private.payroll_runs r on r.id=f.payroll_run_id and r.business_id=f.business_id where f.business_id=p_business_id and f.status='open' and f.severity='critical' and r.created_at::date between p_period_start and p_period_end),
   'open_warning_findings',(select count(*) from private.payroll_guardian_findings f join private.payroll_runs r on r.id=f.payroll_run_id and r.business_id=f.business_id where f.business_id=p_business_id and f.status='open' and f.severity='warning' and r.created_at::date between p_period_start and p_period_end)
  )
 ) into v_result;
 return v_result;
end;
$function$;
revoke all on function public.get_payroll_intelligence_context(uuid,date,date) from public,anon;
grant execute on function public.get_payroll_intelligence_context(uuid,date,date) to authenticated;
