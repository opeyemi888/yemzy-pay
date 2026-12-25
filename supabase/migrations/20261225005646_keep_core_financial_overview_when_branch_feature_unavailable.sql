-- Missing branch feature configuration should hide branch analytics, not break core overview.
CREATE OR REPLACE FUNCTION public.get_business_financial_overview(p_business_id uuid, p_days integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_days integer; v_start date; v_result jsonb; v_overview_tier text; v_entitlement record; v_branch_enabled boolean:=false;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  select * into v_entitlement from private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  if not found then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
  if not coalesce(v_entitlement.entitlements_enforced,false) then v_overview_tier:='advanced';
  else
    v_overview_tier:=v_entitlement.config->>'business_overview';
    if v_overview_tier not in ('basic','full','advanced') then raise exception 'Business financial overview is not included in the current subscription plan' using errcode='42501'; end if;
    if v_overview_tier in ('full','advanced') then perform private.assert_business_entitlement(p_business_id,'reports.advanced',1); end if;
  end if;
  if p_days is null or p_days not in (7,30,90) or (v_overview_tier='basic' and p_days not in (7,30)) then raise exception 'Invalid period. Choose 7, 30 or 90 days.'; end if;
  v_days:=p_days;
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.currency='NGN') then raise exception 'Business not found or unsupported currency'; end if;
  begin
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    v_branch_enabled:=true;
  exception when insufficient_privilege or object_not_in_prerequisite_state then
    v_branch_enabled:=false;
  end;
  v_start:=current_date-(v_days-1);

  select jsonb_build_object(
    'days',v_days,
    'summary',jsonb_build_object(
      'total_income_kobo',coalesce(sum(t.amount_kobo) filter(where t.transaction_type='income'),0),
      'total_expenses_kobo',coalesce(sum(t.amount_kobo) filter(where t.transaction_type='expense'),0),
      'transaction_count',count(t.id),
      'net_kobo',coalesce(sum(t.amount_kobo) filter(where t.transaction_type='income'),0)-coalesce(sum(t.amount_kobo) filter(where t.transaction_type='expense'),0)
    ),
    'trend',(
      select coalesce(jsonb_agg(jsonb_build_object('date',to_char(d.day::date,'YYYY-MM-DD'),
        'income_kobo',coalesce(x.income_kobo,0),'expense_kobo',coalesce(x.expense_kobo,0),
        'net_kobo',coalesce(x.income_kobo,0)-coalesce(x.expense_kobo,0)) order by d.day),'[]'::jsonb)
      from generate_series(v_start,current_date,interval '1 day') d(day)
      left join (
        select transaction_date,sum(amount_kobo) filter(where transaction_type='income') income_kobo,
          sum(amount_kobo) filter(where transaction_type='expense') expense_kobo
        from private.business_transactions where business_id=p_business_id and status='completed'
          and transaction_date between v_start and current_date group by transaction_date
      ) x on x.transaction_date=d.day::date
    ),
    'channels',case when v_overview_tier='basic' then '[]'::jsonb else (
      select coalesce(jsonb_agg(jsonb_build_object('payment_method',c.payment_method,'amount_kobo',c.amount_kobo) order by c.amount_kobo desc),'[]'::jsonb)
      from (select payment_method,sum(amount_kobo) amount_kobo from private.business_transactions
        where business_id=p_business_id and status='completed' and transaction_type='income'
          and transaction_date between v_start and current_date group by payment_method) c
    ) end,
    'branch_analytics_enabled',v_branch_enabled,
    'branch_financials',case when v_branch_enabled then (
      select coalesce(jsonb_agg(jsonb_build_object('branch_id',q.branch_id,'branch_name',q.branch_name,
        'total_income_kobo',q.income_kobo,'total_expenses_kobo',q.expense_kobo,
        'net_kobo',q.income_kobo-q.expense_kobo,'transaction_count',q.transaction_count) order by q.branch_name),'[]'::jsonb)
      from (
        select br.id branch_id,br.name branch_name,
          coalesce(sum(t.amount_kobo) filter(where t.transaction_type='income' and t.status='completed' and t.transaction_date between v_start and current_date),0) income_kobo,
          coalesce(sum(t.amount_kobo) filter(where t.transaction_type='expense' and t.status='completed' and t.transaction_date between v_start and current_date),0) expense_kobo,
          count(t.id) filter(where t.status='completed' and t.transaction_date between v_start and current_date) transaction_count
        from public.branches br left join private.business_transactions t on t.branch_id=br.id and t.business_id=p_business_id
        where br.business_id=p_business_id and br.archived_at is null
        group by br.id,br.name
        union all
        select null::uuid,'Unassigned / legacy',coalesce(sum(t.amount_kobo) filter(where t.transaction_type='income'),0),
          coalesce(sum(t.amount_kobo) filter(where t.transaction_type='expense'),0),count(t.id)
        from private.business_transactions t where t.business_id=p_business_id and t.branch_id is null
          and t.status='completed' and t.transaction_date between v_start and current_date
      ) q
    ) else '[]'::jsonb end,
    'transactions',(
      select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'transaction_type',r.transaction_type,
        'amount_kobo',r.amount_kobo,'payment_method',r.payment_method,'category',r.category,
        'description',r.description,'transaction_date',r.transaction_date,'status',r.status,
        'created_at',r.created_at,'correction_of_transaction_id',r.correction_of_transaction_id,
        'branch_id',r.branch_id,'branch_name',br.name) order by r.transaction_date desc,r.created_at desc),'[]'::jsonb)
      from (select * from private.business_transactions where business_id=p_business_id
        and transaction_date between v_start and current_date order by transaction_date desc,created_at desc limit 30) r
      left join public.branches br on br.id=r.branch_id and br.business_id=p_business_id
    )
  ) into v_result
  from private.business_transactions t
  where t.business_id=p_business_id and t.status='completed' and t.transaction_date between v_start and current_date;
  return v_result;
end;
$function$
;
revoke all on function public.get_business_financial_overview(uuid,integer) from public,anon;
grant execute on function public.get_business_financial_overview(uuid,integer) to authenticated;
