insert into public.access_permissions(permission_key,category,description)
values
 ('organisation.command_center.view','Organisation','View organisation-wide operational command centre data.'),
 ('organisation.financials.view','Organisation','View consolidated organisation financial and payroll metrics.')
on conflict(permission_key) do update set category=excluded.category,description=excluded.description;

create or replace function public.get_organisation_command_center(p_organisation_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_allowed boolean; v_financial_permission boolean;
  v_result jsonb; v_business_count integer; v_financial_visible_count integer;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select exists(select 1 from public.organisations o where o.id=p_organisation_id and o.archived_at is null) into v_allowed;
  if not v_allowed then raise exception 'Organisation not found' using errcode='P0002'; end if;
  select
    exists(select 1 from public.organisation_members m where m.organisation_id=p_organisation_id and m.user_id=v_actor and m.role in ('owner','admin'))
    or exists(select 1 from public.organisation_member_role_assignments a join public.access_role_permissions rp
      on rp.role_id=a.role_id and rp.permission_key='organisation.command_center.view'
      where a.organisation_id=p_organisation_id and a.user_id=v_actor)
  into v_allowed;
  if not v_allowed then raise exception 'Organisation Command Center permission required' using errcode='42501'; end if;
  select exists(select 1 from public.organisation_members m where m.organisation_id=p_organisation_id and m.user_id=v_actor and m.role in ('owner','admin'))
    or exists(select 1 from public.organisation_member_role_assignments a join public.access_role_permissions rp
      on rp.role_id=a.role_id and rp.permission_key='organisation.financials.view'
      where a.organisation_id=p_organisation_id and a.user_id=v_actor)
  into v_financial_permission;
  select count(*) into v_business_count from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null;
  select count(*) into v_financial_visible_count from public.businesses b
  where b.organisation_id=p_organisation_id and b.archived_at is null
    and (public.is_business_owner(b.id) or (private.user_has_business_permission(b.id,v_actor,'payroll.view',null,null)
      and private.user_has_business_permission(b.id,v_actor,'salary.view',null,null)));

  if v_financial_permission then
    for v_allowed in select true from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null
    loop
      perform private.assert_business_entitlement(
        (select b.id from public.businesses b where b.organisation_id=p_organisation_id and b.archived_at is null order by b.id limit 1),
        'organisation.command_center',null
      );
      exit;
    end loop;
  end if;

  select jsonb_build_object(
    'organisation',(select jsonb_build_object('id',o.id,'name',o.name,'created_at',o.created_at) from public.organisations o where o.id=p_organisation_id),
    'summary',jsonb_build_object(
      'business_count',v_business_count,
      'active_employee_count',(select count(*) from public.employees e join public.businesses b on b.id=e.business_id where b.organisation_id=p_organisation_id and b.archived_at is null and e.archived_at is null and e.status='active'),
      'branch_count',(select count(*) from public.branches br join public.businesses b on b.id=br.business_id where b.organisation_id=p_organisation_id and b.archived_at is null and br.archived_at is null),
      'department_count',(select count(*) from public.departments d join public.businesses b on b.id=d.business_id where b.organisation_id=p_organisation_id and b.archived_at is null and d.status='active'),
      'pending_payroll_approvals',(select count(*) from private.payroll_runs pr join public.businesses b on b.id=pr.business_id where b.organisation_id=p_organisation_id and b.archived_at is null and pr.status='pending_approval'),
      'pending_business_invitations',(select count(*) from public.business_invitations i join public.businesses b on b.id=i.business_id where b.organisation_id=p_organisation_id and b.archived_at is null and i.status='pending' and i.expires_at>now()),
      'financial_data_visible_business_count',case when v_financial_permission then v_financial_visible_count else 0 end,
      'financial_data_complete',case when v_financial_permission then v_financial_visible_count=v_business_count else false end,
      'month_payroll_obligation_kobo',case when v_financial_permission then (
        select coalesce(sum(pr.total_obligation_kobo),0) from private.payroll_runs pr join public.businesses b on b.id=pr.business_id
        where b.organisation_id=p_organisation_id and b.archived_at is null
          and pr.business_id in (select b2.id from public.businesses b2 where b2.organisation_id=p_organisation_id and b2.archived_at is null
            and (public.is_business_owner(b2.id) or (private.user_has_business_permission(b2.id,v_actor,'payroll.view',null,null) and private.user_has_business_permission(b2.id,v_actor,'salary.view',null,null))))
          and pr.executed_at>=date_trunc('month',timezone('Africa/Lagos',now())) at time zone 'Africa/Lagos'
          and pr.status in ('processing','partially_paid','paid')
      ) else null end,
      'month_payroll_paid_kobo',case when v_financial_permission then (
        select coalesce(sum(pi.amount_paid_kobo),0) from private.payroll_items pi join private.payroll_runs pr on pr.business_id=pi.business_id and pr.id=pi.payroll_run_id
        join public.businesses b on b.id=pi.business_id where b.organisation_id=p_organisation_id and b.archived_at is null
          and pi.business_id in (select b2.id from public.businesses b2 where b2.organisation_id=p_organisation_id and b2.archived_at is null
            and (public.is_business_owner(b2.id) or (private.user_has_business_permission(b2.id,v_actor,'payroll.view',null,null) and private.user_has_business_permission(b2.id,v_actor,'salary.view',null,null))))
          and pr.executed_at>=date_trunc('month',timezone('Africa/Lagos',now())) at time zone 'Africa/Lagos'
          and pr.status in ('processing','partially_paid','paid')
      ) else null end
    ),
    'businesses',coalesce((
      select jsonb_agg(jsonb_build_object(
        'business_id',b.id,'business_name',b.name,'city',b.city,'state',b.state,'verification_status',b.verification_status,
        'subscription_plan',sp.display_name,'subscription_status',bs.status,
        'active_employee_count',(select count(*) from public.employees e where e.business_id=b.id and e.archived_at is null and e.status='active'),
        'branch_count',(select count(*) from public.branches br where br.business_id=b.id and br.archived_at is null),
        'department_count',(select count(*) from public.departments d where d.business_id=b.id and d.status='active'),
        'pending_payroll_approvals',(select count(*) from private.payroll_runs pr where pr.business_id=b.id and pr.status='pending_approval'),
        'financials_visible',(public.is_business_owner(b.id) or (private.user_has_business_permission(b.id,v_actor,'payroll.view',null,null) and private.user_has_business_permission(b.id,v_actor,'salary.view',null,null))),
        'month_payroll_obligation_kobo',case when public.is_business_owner(b.id) or (private.user_has_business_permission(b.id,v_actor,'payroll.view',null,null) and private.user_has_business_permission(b.id,v_actor,'salary.view',null,null)) then
          (select coalesce(sum(pr.total_obligation_kobo),0) from private.payroll_runs pr where pr.business_id=b.id and pr.executed_at>=date_trunc('month',timezone('Africa/Lagos',now())) at time zone 'Africa/Lagos' and pr.status in ('processing','partially_paid','paid')) else null end,
        'month_payroll_paid_kobo',case when public.is_business_owner(b.id) or (private.user_has_business_permission(b.id,v_actor,'payroll.view',null,null) and private.user_has_business_permission(b.id,v_actor,'salary.view',null,null)) then
          (select coalesce(sum(pi.amount_paid_kobo),0) from private.payroll_items pi join private.payroll_runs pr on pr.business_id=pi.business_id and pr.id=pi.payroll_run_id where pi.business_id=b.id and pr.executed_at>=date_trunc('month',timezone('Africa/Lagos',now())) at time zone 'Africa/Lagos' and pr.status in ('processing','partially_paid','paid')) else null end
      ) order by b.name)
      from public.businesses b
      left join lateral (select s.plan_id,s.status from public.business_subscriptions s where s.business_id=b.id and s.status in ('trialing','active','past_due','paused') order by s.created_at desc limit 1) bs on true
      left join public.subscription_plans sp on sp.id=bs.plan_id
      where b.organisation_id=p_organisation_id and b.archived_at is null
    ),'[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$function$;

revoke all on function public.get_organisation_command_center(uuid) from public,anon;
grant execute on function public.get_organisation_command_center(uuid) to authenticated;
