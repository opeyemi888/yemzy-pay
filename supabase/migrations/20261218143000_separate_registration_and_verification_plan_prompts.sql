-- Show the plan-selection prompt once after business registration and once again after verification.
-- Existing first_plan_prompt_* fields track the registration milestone.
-- The new verification_plan_prompt_* fields track the later verification milestone.

alter table public.business_subscriptions
  add column if not exists verification_plan_prompt_seen_at timestamptz,
  add column if not exists verification_plan_prompt_dismissed_at timestamptz;

create or replace function public.get_my_subscription_prompt_state(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  v_row record;
  v_should_show boolean;
  v_prompt_stage text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  if not exists (
    select 1
    from public.business_members bm
    where bm.business_id = p_business_id
      and bm.user_id = auth.uid()
      and bm.role = 'owner'
  ) then
    raise exception 'Business access denied' using errcode='42501';
  end if;

  select
    b.verification_status,
    bs.first_plan_prompt_seen_at,
    bs.first_plan_prompt_dismissed_at,
    bs.verification_plan_prompt_seen_at,
    bs.verification_plan_prompt_dismissed_at,
    p.plan_code,
    bs.status,
    bs.billing_interval,
    bs.current_period_end,
    bs.cancel_at_period_end,
    bs.grace_period_ends_at
  into v_row
  from public.businesses b
  left join lateral (
    select x.*
    from public.business_subscriptions x
    where x.business_id = b.id
    order by x.created_at desc
    limit 1
  ) bs on true
  left join public.subscription_plans p on p.id = bs.plan_id
  where b.id = p_business_id
    and b.archived_at is null;

  if not found then
    raise exception 'Business not found' using errcode='P0002';
  end if;

  if v_row.verification_status = 'verified' then
    v_prompt_stage := 'verification';
    v_should_show := v_row.verification_plan_prompt_seen_at is null;
  else
    v_prompt_stage := 'registration';
    v_should_show := v_row.first_plan_prompt_seen_at is null;
  end if;

  return jsonb_build_object(
    'verification_status', v_row.verification_status,
    'first_prompt_seen_at', v_row.first_plan_prompt_seen_at,
    'first_prompt_dismissed_at', v_row.first_plan_prompt_dismissed_at,
    'verification_prompt_seen_at', v_row.verification_plan_prompt_seen_at,
    'verification_prompt_dismissed_at', v_row.verification_plan_prompt_dismissed_at,
    'prompt_stage', v_prompt_stage,
    'plan_code', coalesce(v_row.plan_code, 'free'),
    'subscription_status', coalesce(v_row.status, 'active'),
    'billing_interval', v_row.billing_interval,
    'current_period_end', v_row.current_period_end,
    'cancel_at_period_end', coalesce(v_row.cancel_at_period_end, false),
    'grace_period_ends_at', v_row.grace_period_ends_at,
    'should_show_first_prompt', coalesce(v_should_show, false)
  );
end;
$function$;

create or replace function public.dismiss_my_first_plan_prompt(p_business_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_now timestamptz := clock_timestamp();
  v_verification_status text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  if not exists (
    select 1
    from public.business_members bm
    where bm.business_id = p_business_id
      and bm.user_id = auth.uid()
      and bm.role = 'owner'
  ) then
    raise exception 'Business owner access required' using errcode='42501';
  end if;

  select b.verification_status
    into v_verification_status
  from public.businesses b
  where b.id = p_business_id
    and b.archived_at is null;

  if not found then
    raise exception 'Business not found' using errcode='P0002';
  end if;

  if v_verification_status = 'verified' then
    update public.business_subscriptions
    set verification_plan_prompt_seen_at = coalesce(verification_plan_prompt_seen_at, v_now),
        verification_plan_prompt_dismissed_at = coalesce(verification_plan_prompt_dismissed_at, v_now),
        updated_at = v_now
    where business_id = p_business_id
      and status in ('active', 'trialing', 'past_due', 'paused');
  else
    update public.business_subscriptions
    set first_plan_prompt_seen_at = coalesce(first_plan_prompt_seen_at, v_now),
        first_plan_prompt_dismissed_at = coalesce(first_plan_prompt_dismissed_at, v_now),
        updated_at = v_now
    where business_id = p_business_id
      and status in ('active', 'trialing', 'past_due', 'paused');
  end if;

  return v_now;
end;
$function$;
