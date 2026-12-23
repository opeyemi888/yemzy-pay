create or replace function private.effective_business_plan_id(p_business_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $function$
  select case
    when p.plan_code <> 'free'
      and coalesce((s.metadata->>'development_plan_assignment')='true',false)=false
      and (
        s.current_period_end is null
        or now() >= coalesce(
          s.grace_period_ends_at,
          s.current_period_end + case s.billing_interval
            when 'monthly' then interval '5 days'
            when 'yearly' then interval '14 days'
            else interval '0'
          end
        )
      )
    then (select fp.id from public.subscription_plans fp where fp.plan_code='free' and fp.is_active limit 1)
    else s.plan_id
  end
  from public.business_subscriptions s
  join public.subscription_plans p on p.id=s.plan_id
  where s.business_id=p_business_id
    and s.status in ('trialing','active','past_due','paused')
  order by s.created_at desc
  limit 1;
$function$;

revoke all on function private.effective_business_plan_id(uuid) from public, anon, authenticated;

do $patch$
declare v_def text; v_old text; v_new text;
begin
  select pg_get_functiondef('private.resolve_business_entitlement(uuid,text)'::regprocedure) into v_def;
  v_old := 'join public.subscription_plans p on p.id = s.plan_id';
  v_new := 'join public.subscription_plans p on p.id = coalesce(private.effective_business_plan_id(p_business_id),s.plan_id)';
  if position(v_old in v_def)=0 then raise exception 'Entitlement resolver plan join not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.get_business_entitlements(uuid)'::regprocedure) into v_def;
  v_old := 'join public.subscription_plans p on p.id=s.plan_id';
  v_new := 'join public.subscription_plans p on p.id=coalesce(private.effective_business_plan_id(p_business_id),s.plan_id)';
  if position(v_old in v_def)=0 then raise exception 'Business entitlement API plan join not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.confirm_payroll_for_release(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION ''Only the business owner can confirm this payroll for release'' USING errcode=''42501''; END IF;';
  v_new := v_old || E'\n PERFORM private.assert_subscription_current_for_payroll(p_business_id);';
  if position(v_old in v_def)=0 then raise exception 'Direct payroll confirmation owner check not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.release_payroll_for_payment(uuid,uuid)'::regprocedure) into v_def;
  v_old := 'if not private.user_has_business_permission(p_business_id,v_user,''payroll.release'',null,null) then raise exception ''Not authorised to release payroll'' using errcode=''42501''; end if;';
  v_new := v_old || E'\n perform private.assert_subscription_current_for_payroll(p_business_id);';
  if position(v_old in v_def)=0 then raise exception 'Payroll release permission check not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.review_payroll(uuid,uuid,text,text)'::regprocedure) into v_def;
  v_old := 'if p_decision is null or p_decision not in (''approve'',''reject'') then raise exception ''Decision must be approve or reject'' using errcode=''22023''; end if;';
  v_new := v_old || E'\n if p_decision=''approve'' then perform private.assert_subscription_current_for_payroll(p_business_id); end if;';
  if position(v_old in v_def)=0 then raise exception 'Payroll review decision validation not found'; end if;
  execute replace(v_def,v_old,v_new);

  select pg_get_functiondef('public.finalize_subscription_payment(uuid,text,text,bigint,text,text)'::regprocedure) into v_def;
  v_old := '  update private.subscription_payment_transactions';
  v_new := '  update public.business_subscriptions' || E'\n  set grace_period_ends_at = v_end + case v_payment.billing_interval when ''monthly'' then interval ''5 days'' when ''yearly'' then interval ''14 days'' else interval ''0'' end,' || E'\n      updated_at = v_start' || E'\n  where id = v_subscription.id;' || E'\n\n' || v_old;
  if position(v_old in v_def)=0 then raise exception 'Subscription payment finalisation update point not found'; end if;
  execute replace(v_def,v_old,v_new);
end;
$patch$;

create or replace function private.assert_subscription_current_for_payroll(p_business_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_plan_code text;
  v_status text;
  v_billing_interval text;
  v_period_end timestamptz;
  v_grace_end timestamptz;
  v_metadata jsonb;
begin
  select p.plan_code,s.status,s.billing_interval,s.current_period_end,s.grace_period_ends_at,s.metadata
    into v_plan_code,v_status,v_billing_interval,v_period_end,v_grace_end,v_metadata
  from public.business_subscriptions s
  join public.subscription_plans p on p.id=s.plan_id
  where s.business_id=p_business_id
    and s.status in ('trialing','active','past_due','paused')
  order by s.created_at desc
  limit 1
  for update of s;

  if not found then
    raise exception 'A current business subscription is required before payroll can be executed'
      using errcode='42501';
  end if;

  if v_plan_code='free' or coalesce((v_metadata->>'development_plan_assignment')='true',false) then
    return;
  end if;

  if v_period_end is null then
    raise exception 'The paid subscription expiry could not be verified. Contact support before releasing payroll.'
      using errcode='55000';
  end if;

  if clock_timestamp() >= v_period_end then
    v_grace_end := coalesce(v_grace_end,v_period_end + case v_billing_interval
      when 'monthly' then interval '5 days'
      when 'yearly' then interval '14 days'
      else interval '0'
    end);
    if clock_timestamp() < v_grace_end then
      raise exception 'Your subscription has expired. Payroll execution is paused during the grace period. Renew to release payroll.'
        using errcode='42501';
    else
      raise exception 'Your subscription and grace period have expired. Renew your plan before executing payroll.'
        using errcode='42501';
    end if;
  end if;

  if v_status not in ('active','trialing') then
    raise exception 'Your subscription is not active. Renew or reactivate it before executing payroll.'
      using errcode='42501';
  end if;
end;
$function$;

revoke all on function private.assert_subscription_current_for_payroll(uuid) from public, anon, authenticated;

create table if not exists private.subscription_expiry_reminder_events (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  subscription_id uuid not null references public.business_subscriptions(id) on delete restrict,
  period_end timestamptz not null,
  reminder_days smallint not null check (reminder_days in (1,3,7)),
  created_at timestamptz not null default now(),
  unique (business_id,subscription_id,period_end,reminder_days)
);

revoke all on table private.subscription_expiry_reminder_events from public, anon, authenticated;

alter table public.user_notifications
  drop constraint if exists user_notifications_source_type_check;
alter table public.user_notifications
  add constraint user_notifications_source_type_check
  check (source_type is null or source_type = any(array[
    'business_audit','payroll_audit','employee_event','business_verification','subscription_expiry_reminder'
  ]::text[]));

create or replace function private.dispatch_subscription_expiry_reminders()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_sub record;
  v_owner record;
  v_days integer;
  v_event_id uuid;
  v_created integer := 0;
  v_local_end text;
begin
  for v_sub in
    select s.id as subscription_id,s.business_id,p.plan_code,s.billing_interval,
      s.current_period_end,
      coalesce(s.grace_period_ends_at,s.current_period_end + case s.billing_interval
        when 'monthly' then interval '5 days'
        when 'yearly' then interval '14 days'
        else interval '0'
      end) as grace_period_ends_at,
      b.name as business_name,
      (timezone('Africa/Lagos',s.current_period_end)::date - timezone('Africa/Lagos',now())::date) as days_until
    from public.business_subscriptions s
    join public.subscription_plans p on p.id=s.plan_id
    join public.businesses b on b.id=s.business_id
    where p.plan_code in ('starter','professional','business')
      and s.status='active'
      and s.billing_interval in ('monthly','yearly')
      and s.current_period_end is not null
      and (timezone('Africa/Lagos',s.current_period_end)::date - timezone('Africa/Lagos',now())::date) in (7,3,1)
  loop
    v_days := v_sub.days_until;
    v_event_id := null;
    insert into private.subscription_expiry_reminder_events(
      business_id,subscription_id,period_end,reminder_days
    ) values(v_sub.business_id,v_sub.subscription_id,v_sub.current_period_end,v_days)
    on conflict (business_id,subscription_id,period_end,reminder_days) do nothing
    returning id into v_event_id;

    if v_event_id is null then
      continue;
    end if;

    v_local_end := to_char(timezone('Africa/Lagos',v_sub.current_period_end),'DD Mon YYYY HH24:MI');
    for v_owner in
      select bm.user_id
      from public.business_members bm
      where bm.business_id=v_sub.business_id and bm.role='owner'
    loop
      insert into public.user_notifications(
        user_id,business_id,notification_type,title,body,payload,source_type,source_event_id
      ) values (
        v_owner.user_id,v_sub.business_id,'business_activity',
        'Subscription expires in '||v_days||' day'||case when v_days=1 then '' else 's' end,
        v_sub.business_name||' '||v_sub.plan_code||' subscription expires on '||v_local_end||
          ' (Lagos time). Renew before expiry to keep payroll execution available.',
        jsonb_build_object(
          'kind','subscription_expiry',
          'days_until_expiry',v_days,
          'plan_code',v_sub.plan_code,
          'billing_interval',v_sub.billing_interval,
          'current_period_end',v_sub.current_period_end,
          'grace_period_ends_at',v_sub.grace_period_ends_at
        ),
        'subscription_expiry_reminder',v_event_id
      ) on conflict do nothing;
    end loop;
    v_created := v_created + 1;
  end loop;
  return v_created;
end;
$function$;

revoke all on function private.dispatch_subscription_expiry_reminders() from public, anon, authenticated;

select cron.schedule(
  'yemzy-subscription-expiry-reminders',
  '10 23 * * *',
  'select private.dispatch_subscription_expiry_reminders();'
);
