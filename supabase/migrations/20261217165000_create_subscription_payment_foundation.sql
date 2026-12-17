-- YEMZY PAY subscription payment foundation.
-- Development project only. No live provider credentials or checkout are enabled.

create table private.subscription_payment_transactions (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  subscription_id uuid references public.business_subscriptions(id) on delete restrict,
  plan_id uuid not null references public.subscription_plans(id) on delete restrict,
  provider text not null check (provider in ('paystack','flutterwave')),
  environment text not null default 'test' check (environment in ('test','live')),
  billing_interval text not null check (billing_interval in ('daily','weekly','monthly','yearly')),
  amount_kobo bigint not null check (amount_kobo > 0),
  currency text not null default 'NGN' check (currency = 'NGN'),
  status text not null default 'initiated' check (status in ('initiated','pending','succeeded','failed','cancelled','partially_refunded','refunded')),
  reference text not null unique check (char_length(reference) between 8 and 120),
  provider_reference text,
  idempotency_key text not null check (char_length(idempotency_key) between 8 and 160),
  checkout_url text,
  initiated_by uuid references auth.users(id) on delete set null,
  expires_at timestamptz,
  paid_at timestamptz,
  refunded_amount_kobo bigint not null default 0 check (refunded_amount_kobo >= 0 and refunded_amount_kobo <= amount_kobo),
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (business_id, idempotency_key),
  check (provider_reference is null or char_length(provider_reference) between 1 and 200),
  check (checkout_url is null or (checkout_url like 'https://%' and char_length(checkout_url) <= 2048))
);

create unique index subscription_payment_provider_reference_uq on private.subscription_payment_transactions(provider, environment, provider_reference) where provider_reference is not null;
create index subscription_payment_business_history_idx on private.subscription_payment_transactions(business_id, created_at desc);
create index subscription_payment_pending_expiry_idx on private.subscription_payment_transactions(expires_at) where status in ('initiated','pending') and expires_at is not null;

create table private.subscription_payment_webhook_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (provider in ('paystack','flutterwave')),
  environment text not null check (environment in ('test','live')),
  provider_event_id text not null check (char_length(provider_event_id) between 1 and 200),
  event_type text not null check (char_length(event_type) between 1 and 120),
  payment_transaction_id uuid references private.subscription_payment_transactions(id) on delete restrict,
  signature_verified boolean not null default false,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  sanitized_payload jsonb not null default '{}'::jsonb check (jsonb_typeof(sanitized_payload) = 'object' and octet_length(sanitized_payload::text) <= 65536),
  processing_status text not null default 'received' check (processing_status in ('received','processing','processed','ignored','failed')),
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  last_error text,
  unique (provider, environment, provider_event_id)
);
create index subscription_payment_webhook_queue_idx on private.subscription_payment_webhook_events(processing_status, received_at) where processing_status in ('received','failed');

create table private.subscription_payment_refunds (
  id uuid primary key default gen_random_uuid(),
  payment_transaction_id uuid not null references private.subscription_payment_transactions(id) on delete restrict,
  provider_refund_reference text,
  amount_kobo bigint not null check (amount_kobo > 0),
  status text not null default 'pending' check (status in ('requested','pending','succeeded','failed','cancelled')),
  reason text,
  initiated_by uuid references auth.users(id) on delete set null,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz,
  check (provider_refund_reference is null or char_length(provider_refund_reference) between 1 and 200)
);
create unique index subscription_payment_refund_provider_reference_uq on private.subscription_payment_refunds(provider_refund_reference) where provider_refund_reference is not null;
create index subscription_payment_refunds_transaction_idx on private.subscription_payment_refunds(payment_transaction_id, created_at desc);

create table private.platform_payment_provider_settings (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (provider in ('paystack','flutterwave')),
  environment text not null check (environment in ('test','live')),
  currency text not null default 'NGN' check (currency = 'NGN'),
  enabled boolean not null default false,
  is_primary boolean not null default false,
  credentials_secret_id uuid references vault.secrets(id) on delete restrict,
  account_label text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (provider, environment)
);
create unique index platform_payment_one_primary_provider_per_environment on private.platform_payment_provider_settings(environment) where is_primary;

create table private.subscription_payment_audit_log (
  id uuid primary key default gen_random_uuid(),
  payment_transaction_id uuid references private.subscription_payment_transactions(id) on delete restrict,
  business_id uuid references public.businesses(id) on delete restrict,
  action text not null check (char_length(action) between 3 and 100),
  actor_user_id uuid references auth.users(id) on delete set null,
  source text not null check (source in ('system','provider_api','provider_webhook','admin')),
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now()
);
create index subscription_payment_audit_business_idx on private.subscription_payment_audit_log(business_id, created_at desc);

alter table private.subscription_payment_transactions enable row level security;
alter table private.subscription_payment_webhook_events enable row level security;
alter table private.subscription_payment_refunds enable row level security;
alter table private.platform_payment_provider_settings enable row level security;
alter table private.subscription_payment_audit_log enable row level security;

revoke all on private.subscription_payment_transactions from public, anon, authenticated;
revoke all on private.subscription_payment_webhook_events from public, anon, authenticated;
revoke all on private.subscription_payment_refunds from public, anon, authenticated;
revoke all on private.platform_payment_provider_settings from public, anon, authenticated;
revoke all on private.subscription_payment_audit_log from public, anon, authenticated;
grant select, insert, update on private.subscription_payment_transactions to service_role;
grant select, insert, update on private.subscription_payment_webhook_events to service_role;
grant select, insert, update on private.subscription_payment_refunds to service_role;
grant select, insert, update on private.platform_payment_provider_settings to service_role;
grant select, insert on private.subscription_payment_audit_log to service_role;

create or replace function public.finalize_subscription_payment(
  p_transaction_id uuid,p_provider text,p_provider_reference text,
  p_verified_amount_kobo bigint,p_currency text,p_provider_event_id text default null
) returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_payment private.subscription_payment_transactions%rowtype;
  v_plan public.subscription_plans%rowtype;
  v_subscription public.business_subscriptions%rowtype;
  v_start timestamptz := clock_timestamp();
  v_end timestamptz;
  v_event_id uuid;
begin
  if coalesce(auth.jwt()->>'role','') <> 'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_transaction_id is null or p_provider not in ('paystack','flutterwave')
     or p_provider_reference is null or char_length(btrim(p_provider_reference)) not between 1 and 200
     or p_verified_amount_kobo is null or p_verified_amount_kobo <= 0
     or upper(coalesce(p_currency,'')) <> 'NGN' then
    raise exception 'Verified payment details are invalid' using errcode='22023';
  end if;
  select * into v_payment from private.subscription_payment_transactions where id=p_transaction_id for update;
  if not found then raise exception 'Payment transaction not found' using errcode='P0002'; end if;
  if v_payment.provider <> p_provider then raise exception 'Payment provider does not match the transaction' using errcode='22023'; end if;
  if v_payment.amount_kobo <> p_verified_amount_kobo or v_payment.currency <> upper(p_currency) then
    raise exception 'Verified amount or currency does not match the transaction' using errcode='22023';
  end if;
  if p_provider_event_id is not null then
    select id into v_event_id from private.subscription_payment_webhook_events
    where provider=p_provider and environment=v_payment.environment
      and provider_event_id=p_provider_event_id and signature_verified=true for update;
    if not found then raise exception 'A verified provider webhook event is required' using errcode='42501'; end if;
  end if;
  if v_payment.status='succeeded' then
    if v_payment.provider_reference is distinct from p_provider_reference then
      raise exception 'Payment was already finalized with a different provider reference' using errcode='23505';
    end if;
    return jsonb_build_object('success',true,'already_finalized',true,'payment_transaction_id',v_payment.id,'subscription_id',v_payment.subscription_id);
  end if;
  if v_payment.status not in ('initiated','pending') then raise exception 'Payment transaction is not eligible for finalization' using errcode='55000'; end if;
  if v_payment.expires_at is not null and v_payment.expires_at<v_start then raise exception 'Payment transaction has expired' using errcode='55000'; end if;
  select * into v_plan from public.subscription_plans
  where id=v_payment.plan_id and is_active=true and plan_code in ('starter','professional','business');
  if not found then raise exception 'Paid subscription plan is unavailable' using errcode='22023'; end if;
  case v_payment.billing_interval
    when 'daily' then v_end:=v_start+interval '1 day';
    when 'weekly' then v_end:=v_start+interval '1 week';
    when 'monthly' then v_end:=v_start+interval '1 month';
    when 'yearly' then v_end:=v_start+interval '1 year';
    else raise exception 'Unsupported billing interval' using errcode='22023';
  end case;
  select * into v_subscription from public.business_subscriptions
  where business_id=v_payment.business_id and status in ('trialing','active','past_due','paused')
  order by created_at desc limit 1 for update;
  if found then
    update public.business_subscriptions set
      plan_id=v_plan.id,status='active',billing_interval=v_payment.billing_interval,
      started_at=coalesce(started_at,v_start),current_period_start=v_start,current_period_end=v_end,
      grace_period_ends_at=null,pending_plan_id=null,pending_billing_interval=null,pending_change_at=null,
      cancel_at_period_end=false,cancelled_at=null,provider=p_provider,
      provider_customer_id=null,provider_subscription_id=null,
      metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object(
        'last_verified_payment_transaction_id',v_payment.id,
        'last_verified_provider_reference',p_provider_reference,'last_verified_payment_at',v_start),
      updated_at=v_start
    where id=v_subscription.id returning * into v_subscription;
  else
    insert into public.business_subscriptions(
      business_id,plan_id,status,billing_interval,started_at,current_period_start,
      current_period_end,cancel_at_period_end,provider,metadata
    ) values (
      v_payment.business_id,v_plan.id,'active',v_payment.billing_interval,v_start,
      v_start,v_end,false,p_provider,jsonb_build_object(
        'last_verified_payment_transaction_id',v_payment.id,
        'last_verified_provider_reference',p_provider_reference,'last_verified_payment_at',v_start)
    ) returning * into v_subscription;
  end if;
  update private.subscription_payment_transactions set
    status='succeeded',provider_reference=p_provider_reference,paid_at=v_start,
    subscription_id=v_subscription.id,updated_at=v_start where id=v_payment.id;
  if v_event_id is not null then
    update private.subscription_payment_webhook_events set payment_transaction_id=v_payment.id,
      processing_status='processed',processed_at=v_start,last_error=null where id=v_event_id;
  end if;
  insert into private.subscription_payment_audit_log(
    payment_transaction_id,business_id,action,source,details
  ) values (
    v_payment.id,v_payment.business_id,'subscription_payment_verified',
    case when v_event_id is null then 'provider_api' else 'provider_webhook' end,
    jsonb_build_object('provider',p_provider,'provider_reference',p_provider_reference,
      'amount_kobo',p_verified_amount_kobo,'currency',upper(p_currency),
      'plan_code',v_plan.plan_code,'billing_interval',v_payment.billing_interval)
  );
  return jsonb_build_object('success',true,'already_finalized',false,
    'payment_transaction_id',v_payment.id,'subscription_id',v_subscription.id,
    'plan_code',v_plan.plan_code,'current_period_end',v_end);
end;
$function$;

revoke all on function public.finalize_subscription_payment(uuid,text,text,bigint,text,text) from public,anon,authenticated;
grant execute on function public.finalize_subscription_payment(uuid,text,text,bigint,text,text) to service_role;

comment on table private.subscription_payment_transactions is 'Server-managed YEMZY PAY subscription payment attempts. Never expose provider secrets or trust browser payment status.';
comment on table private.subscription_payment_webhook_events is 'Deduplicated provider webhook inbox. Only verified server-side webhook handlers may mark signatures verified.';
comment on table private.subscription_payment_refunds is 'Server-managed refund lifecycle records for subscription payments.';
comment on table private.platform_payment_provider_settings is 'Provider/environment configuration metadata. Actual credentials belong in Supabase Vault, never in this table or frontend code.';
comment on function public.finalize_subscription_payment(uuid,text,text,bigint,text,text) is 'Service-role-only finalizer. Activates a paid subscription only after server-side provider verification and exact amount/currency matching.';
