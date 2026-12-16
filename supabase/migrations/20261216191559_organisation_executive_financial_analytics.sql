insert into public.access_permissions(permission_key,category,description)
values ('organisation.executive_analytics.view','Organisation','View consolidated executive financial and workforce analytics.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

create or replace function public.get_organisation_executive_analytics(p_organisation_id uuid,p_period_start date,p_period_end date)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_allowed boolean; v_financial_permission boolean; v_business_ids uuid[]; v_business_count integer; v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_period_start is null or p_period_end is null or p_period_end<p_period_start or p_period_end>p_period_start+interval '24 months' then
    raise exception 'Choose a valid reporting period of no more than 24 months' using errcode='22023';
  end if;
  select exists(select 1 from public.organisations o where o.id=p_organisation_id and o.archived_at is null) into v_allowed;
  if not v_allowed then raise exception 'Organisation not found' using errcode='P0002'; end if;
  select exists(select 1 from public.organisation_members m where m.organisation_id=p_organisation_id and m.user_id=v_actor and m.role in ('owner','admin'))
    or exists(select 1 from public.organisation_member_role_assignments a join public.access_role_permissions rp on rp.role_id=a.role_id and rp.permission_key='organisation.executive_analytics.view'
      where a.organisation_id=p_organisation_id and a.user_id=v_actor) into v_allowed;
  if not v_allowed then raise exception 'Organisation executive analytics permission required' using errcode='42501'; end if;
  select exists(select 1 from public.organisation_members m where m.organisation_id=p_organisation_id and m.user_id=v_actor and m.role in ('owner','admin'))
    or exists(select 1 from public.organisation_member_role_assignments a join public.access_role_permissions rp on rp.role_id=a.role_id and rp.permission_key='organisation.financials.view'
      where a.organisation_id=p_organisation_id and a.user_id=v_actor) into v_financial_permission;
  if not v_financial_permission then raise exception 'Organisation financial analytics permission required' using errcode='42501'; end if;
  select array_agg(b.id order by b.id),count(*) into v_business_ids,v_business_count from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null;
  if v_business_count=0 then raise exception 'The organisation has no active legal businesses' using errcode='P0002'; end if;
  if exists(select 1 from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null and not public.is_business_owner(b.id)
    and (not private.user_has_business_permission(b.id,v_actor,'payroll.view',null,null) or not private.user_has_business_permission(b.id,v_actor,'salary.view',null,null))) then
    raise exception 'Business-level payroll and salary permissions are required for every organisation business' using errcode='42501';
  end if;
  foreach v_business_ids in array array[v_business_ids] loop exit; end loop;
  for v_allowed in select true from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null loop
    perform private.assert_business_entitlement((select b.id from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null order by b.id limit 1),'reports.executive_intelligence',null);
    exit;
  end loop;
  select jsonb_build_object(
    'organisation_id',p_organisation_id,'period_start',p_period_start,'period_end',p_period_end,'business_count',v_business_count,'financial_data_complete',true,
    'monthly',coalesce((select jsonb_agg(jsonb_build_object('month',m.month_start,'payroll_obligation_kobo',coalesce(p.obligation_kobo,0),'payroll_paid_kobo',coalesce(p.paid_kobo,0),'payroll_runs',coalesce(p.run_count,0),
      'onboardings',coalesce(w.onboardings,0),'offboardings',coalesce(w.offboardings,0),'transfers',coalesce(w.transfers,0),'promotions',coalesce(w.promotions,0)) order by m.month_start)
      from generate_series(date_trunc('month',p_period_start::timestamp),date_trunc('month',p_period_end::timestamp),interval '1 month') m(month_start)
      left join lateral (select sum(pr.total_obligation_kobo) obligation_kobo,
        sum((select coalesce(sum(pi.amount_paid_kobo),0) from private.payroll_items pi where pi.business_id=pr.business_id and pi.payroll_run_id=pr.id)) paid_kobo,count(*) run_count
        from private.payroll_runs pr where pr.business_id=any(v_business_ids) and pr.executed_at is not null and pr.status in ('processing','partially_paid','paid')
          and date_trunc('month',pr.executed_at at time zone 'Africa/Lagos')=m.month_start and (pr.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end) p on true
      left join lateral (select count(*) filter(where ev.event_type in ('onboarding','rehire')) onboardings,count(*) filter(where ev.event_type='offboarding') offboardings,
        count(*) filter(where ev.event_type='transfer') transfers,count(*) filter(where ev.event_type='promotion') promotions
        from private.employee_lifecycle_events ev where ev.business_id=any(v_business_ids) and date_trunc('month',ev.effective_date::timestamp)=m.month_start
          and ev.effective_date between p_period_start and p_period_end) w on true),'[]'::jsonb),
    'businesses',coalesce((select jsonb_agg(jsonb_build_object('business_id',b.id,'business_name',b.name,'payroll_obligation_kobo',coalesce(x.obligation_kobo,0),
      'payroll_paid_kobo',coalesce(x.paid_kobo,0),'payroll_runs',coalesce(x.run_count,0),
      'active_employee_count',(select count(*) from public.employees e where e.business_id=b.id and e.archived_at is null and e.status='active'),
      'branch_count',(select count(*) from public.branches br where br.business_id=b.id and br.archived_at is null)) order by b.name)
      from public.businesses b left join lateral (select sum(pr.total_obligation_kobo) obligation_kobo,
        sum((select coalesce(sum(pi.amount_paid_kobo),0) from private.payroll_items pi where pi.business_id=pr.business_id and pi.payroll_run_id=pr.id)) paid_kobo,count(*) run_count
        from private.payroll_runs pr where pr.business_id=b.id and pr.executed_at is not null and pr.status in ('processing','partially_paid','paid')
          and (pr.executed_at at time zone 'Africa/Lagos')::date between p_period_start and p_period_end) x on true
      where b.id=any(v_business_ids)),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

revoke all on function public.get_organisation_executive_analytics(uuid,date,date) from public,anon;
grant execute on function public.get_organisation_executive_analytics(uuid,date,date) to authenticated;
