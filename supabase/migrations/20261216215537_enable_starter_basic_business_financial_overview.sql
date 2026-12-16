-- Enable the approved Starter basic business financial overview using the existing plan config.
-- Starter receives summary/trend only; Pro and Business retain advanced channels and transaction details.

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
    'transactions',case when v_overview_tier='basic' then '[]'::jsonb else (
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
    ) end
  ) into v_result
  from private.business_transactions t
  where t.business_id=p_business_id and t.status='completed'
    and t.transaction_date between v_start and current_date;

  return v_result;
end;
$function$

