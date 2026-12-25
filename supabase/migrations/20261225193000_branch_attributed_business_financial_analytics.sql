-- Branch-attributed business financial records and plan-gated branch reporting.
alter table private.business_transactions add column if not exists branch_id uuid null;
do $$
begin
  if not exists(select 1 from pg_constraint where conname='business_transactions_branch_id_fkey' and conrelid='private.business_transactions'::regclass) then
    alter table private.business_transactions add constraint business_transactions_branch_id_fkey foreign key(branch_id) references public.branches(id) on delete restrict;
  end if;
end $$;
create index if not exists business_transactions_business_branch_date_idx on private.business_transactions(business_id,branch_id,transaction_date desc) where status='completed';

CREATE OR REPLACE FUNCTION public.get_business_finance_branches(p_business_id uuid)
 RETURNS TABLE(branch_id uuid, branch_name text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required' using errcode='42501'; end if;
  perform private.assert_business_finances_access(p_business_id);
  perform private.assert_business_entitlement(p_business_id,'business.branches',1);
  return query
    select br.id,br.name from public.branches br
    where br.business_id=p_business_id and br.status='active' and br.archived_at is null
    order by br.name;
end;
$function$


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
  exception when insufficient_privilege then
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


CREATE OR REPLACE FUNCTION public.record_business_transaction_by_branch(p_business_id uuid, p_transaction_type text, p_amount_kobo bigint, p_payment_method text, p_category text, p_transaction_date date, p_description text, p_idempotency_key text, p_correction_of_transaction_id uuid, p_branch_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid:=auth.uid(); v_id uuid; v_row jsonb; v_key text:=coalesce(nullif(btrim(p_idempotency_key),''),gen_random_uuid()::text);
  v_existing private.business_transactions%rowtype;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  perform private.assert_business_finances_access(p_business_id);
  if p_transaction_type not in ('income','expense') then raise exception 'Choose income or expense'; end if;
  if p_amount_kobo is null or p_amount_kobo<=0 then raise exception 'Amount must be greater than zero'; end if;
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_transaction_date is null or p_transaction_date>current_date then raise exception 'Transaction date cannot be in the future'; end if;
  if p_description is not null and char_length(p_description)>500 then raise exception 'Description is too long'; end if;
  if char_length(v_key) not between 8 and 128 then raise exception 'Invalid idempotency key'; end if;
  if not exists(select 1 from public.businesses b where b.id=p_business_id and b.currency='NGN') then raise exception 'Business not found or unsupported currency'; end if;
  if p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches br where br.id=p_branch_id and br.business_id=p_business_id and br.status='active' and br.archived_at is null) then
      raise exception 'Choose an active branch belonging to this business';
    end if;
  end if;
  if p_correction_of_transaction_id is not null and not exists(
    select 1 from private.business_transactions original
    where original.id=p_correction_of_transaction_id and original.business_id=p_business_id and original.status='voided'
  ) then raise exception 'A correction must link to a voided transaction in this business'; end if;

  insert into private.business_transactions(
    business_id,branch_id,transaction_type,amount_kobo,payment_method,category,
    description,transaction_date,created_by,idempotency_key,correction_of_transaction_id
  ) values(
    p_business_id,p_branch_id,p_transaction_type,p_amount_kobo,p_payment_method,btrim(p_category),
    nullif(btrim(coalesce(p_description,'')),''),p_transaction_date,v_user,v_key,p_correction_of_transaction_id
  ) on conflict do nothing returning id into v_id;

  if v_id is null then
    select * into v_existing from private.business_transactions
    where business_id=p_business_id and idempotency_key=v_key;
    if v_existing.id is null then raise exception 'Transaction could not be recorded because of a conflicting record'; end if;
    if v_existing.transaction_type is distinct from p_transaction_type
      or v_existing.amount_kobo is distinct from p_amount_kobo
      or v_existing.payment_method is distinct from p_payment_method
      or v_existing.category is distinct from btrim(p_category)
      or v_existing.transaction_date is distinct from p_transaction_date
      or v_existing.description is distinct from nullif(btrim(coalesce(p_description,'')),'')
      or v_existing.correction_of_transaction_id is distinct from p_correction_of_transaction_id
      or v_existing.branch_id is distinct from p_branch_id then
      raise exception 'This idempotency key was already used for different transaction details';
    end if;
    return v_existing.id;
  end if;
  select to_jsonb(t) into v_row from private.business_transactions t where t.id=v_id;
  insert into private.business_financial_audit_log(business_id,transaction_id,actor_user_id,operation,after_record)
  values(p_business_id,v_id,v_user,'CREATE',v_row);
  return v_id;
end;
$function$


CREATE OR REPLACE FUNCTION public.update_transaction_metadata_by_branch(p_business_id uuid, p_transaction_id uuid, p_payment_method text, p_category text, p_description text, p_reason text, p_branch_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_user uuid:=auth.uid(); v_before jsonb; v_after jsonb;
begin
  if v_user is null then raise exception 'Authentication required'; end if;
  if not public.is_business_owner(p_business_id) then raise exception 'Owner access required'; end if;
  perform private.assert_business_finances_access(p_business_id);
  if p_payment_method not in ('bank_transfer','cash','card','other') then raise exception 'Invalid payment method'; end if;
  if p_category is null or char_length(btrim(p_category)) not between 1 and 80 then raise exception 'Category is required'; end if;
  if p_description is not null and char_length(p_description)>500 then raise exception 'Description is too long'; end if;
  if p_reason is null or char_length(btrim(p_reason))<10 or char_length(p_reason)>500 then raise exception 'Please provide an edit reason of at least 10 characters'; end if;
  if p_branch_id is not null then
    perform private.assert_business_entitlement(p_business_id,'business.branches',1);
    if not exists(select 1 from public.branches br where br.id=p_branch_id and br.business_id=p_business_id and br.status='active' and br.archived_at is null) then
      raise exception 'Choose an active branch belonging to this business';
    end if;
  end if;
  select to_jsonb(t) into v_before from private.business_transactions t
  where t.id=p_transaction_id and t.business_id=p_business_id and t.status='completed' for update;
  if v_before is null then raise exception 'Transaction not found or already voided'; end if;
  update private.business_transactions
  set payment_method=p_payment_method,category=btrim(p_category),
      description=nullif(btrim(coalesce(p_description,'')),''),
      branch_id=p_branch_id,updated_by=v_user,updated_at=now()
  where id=p_transaction_id and business_id=p_business_id
  returning to_jsonb(private.business_transactions.*) into v_after;
  insert into private.business_financial_audit_log(business_id,transaction_id,actor_user_id,operation,reason,before_record,after_record)
  values(p_business_id,p_transaction_id,v_user,'UPDATE_METADATA',btrim(p_reason),v_before,v_after);
end;
$function$


revoke all on function public.record_business_transaction_by_branch(uuid,text,bigint,text,text,date,text,text,uuid,uuid) from public,anon;
grant execute on function public.record_business_transaction_by_branch(uuid,text,bigint,text,text,date,text,text,uuid,uuid) to authenticated;
revoke all on function public.update_transaction_metadata_by_branch(uuid,uuid,text,text,text,text,uuid) from public,anon;
grant execute on function public.update_transaction_metadata_by_branch(uuid,uuid,text,text,text,text,uuid) to authenticated;
revoke all on function public.get_business_finance_branches(uuid) from public,anon;
grant execute on function public.get_business_finance_branches(uuid) to authenticated;
revoke all on function public.get_business_financial_overview(uuid,integer) from public,anon;
grant execute on function public.get_business_financial_overview(uuid,integer) to authenticated;
