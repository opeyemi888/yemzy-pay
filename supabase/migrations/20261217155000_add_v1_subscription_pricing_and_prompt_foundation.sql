-- YEMZY PAY V1 subscription pricing and first-plan prompt foundation.
alter table public.business_subscriptions drop constraint if exists business_subscriptions_billing_interval_check;
alter table public.business_subscriptions add constraint business_subscriptions_billing_interval_check check (billing_interval is null or billing_interval in ('daily','weekly','monthly','yearly'));
alter table public.business_subscriptions add column if not exists grace_period_ends_at timestamptz, add column if not exists pending_plan_id uuid references public.subscription_plans(id) on delete restrict, add column if not exists pending_billing_interval text, add column if not exists pending_change_at timestamptz, add column if not exists first_plan_prompt_seen_at timestamptz, add column if not exists first_plan_prompt_dismissed_at timestamptz;
alter table public.business_subscriptions drop constraint if exists business_subscriptions_pending_interval_check;
alter table public.business_subscriptions add constraint business_subscriptions_pending_interval_check check (pending_billing_interval is null or pending_billing_interval in ('daily','weekly','monthly','yearly'));

create table if not exists public.subscription_prices(id uuid primary key default gen_random_uuid(),plan_id uuid not null references public.subscription_plans(id) on delete restrict,billing_interval text not null check(billing_interval in ('daily','weekly','monthly','yearly')),amount_kobo bigint not null check(amount_kobo>=0),currency text not null default 'NGN' check(currency='NGN'),is_active boolean not null default true,created_at timestamptz not null default now(),updated_at timestamptz not null default now(),unique(plan_id,billing_interval));
alter table public.subscription_prices enable row level security;
revoke all on public.subscription_prices from anon,authenticated;
grant select on public.subscription_prices to authenticated;
create policy "Authenticated users can read active subscription prices" on public.subscription_prices for select to authenticated using(is_active=true);

insert into public.subscription_prices(plan_id,billing_interval,amount_kobo) select p.id,v.billing_interval,v.amount_kobo from public.subscription_plans p cross join (values('daily',35000::bigint),('weekly',200000::bigint),('monthly',790000::bigint),('yearly',7900000::bigint)) v(billing_interval,amount_kobo) where p.plan_code='starter' on conflict(plan_id,billing_interval) do update set amount_kobo=excluded.amount_kobo,is_active=true,updated_at=now();
insert into public.subscription_prices(plan_id,billing_interval,amount_kobo) select p.id,v.billing_interval,v.amount_kobo from public.subscription_plans p cross join (values('daily',110000::bigint),('weekly',650000::bigint),('monthly',2590000::bigint),('yearly',25900000::bigint)) v(billing_interval,amount_kobo) where p.plan_code='professional' on conflict(plan_id,billing_interval) do update set amount_kobo=excluded.amount_kobo,is_active=true,updated_at=now();
insert into public.subscription_prices(plan_id,billing_interval,amount_kobo) select p.id,v.billing_interval,v.amount_kobo from public.subscription_plans p cross join (values('daily',330000::bigint),('weekly',2000000::bigint),('monthly',7990000::bigint),('yearly',79900000::bigint)) v(billing_interval,amount_kobo) where p.plan_code='business' on conflict(plan_id,billing_interval) do update set amount_kobo=excluded.amount_kobo,is_active=true,updated_at=now();
insert into public.subscription_prices(plan_id,billing_interval,amount_kobo) select p.id,v.billing_interval,0 from public.subscription_plans p cross join (values('daily'),('weekly'),('monthly'),('yearly')) v(billing_interval) where p.plan_code='free' on conflict(plan_id,billing_interval) do update set amount_kobo=0,is_active=true,updated_at=now();

create or replace function public.get_subscription_catalog() returns jsonb language sql stable security definer set search_path='' as $function$
select coalesce(jsonb_agg(jsonb_build_object('plan_code',p.plan_code,'display_name',p.display_name,'description',p.description,'prices',coalesce((select jsonb_object_agg(sp.billing_interval,sp.amount_kobo) from public.subscription_prices sp where sp.plan_id=p.id and sp.is_active),'{}'::jsonb),'features',coalesce((select jsonb_agg(jsonb_build_object('key',fc.feature_key,'name',fc.display_name,'enabled',e.is_enabled,'limit',e.limit_value,'config',e.config) order by fc.display_name) from public.subscription_plan_entitlements e join public.feature_catalog fc on fc.feature_key=e.feature_key where e.plan_id=p.id and fc.is_active),'[]'::jsonb)) order by case p.plan_code when 'free' then 1 when 'starter' then 2 when 'professional' then 3 when 'business' then 4 else 5 end),'[]'::jsonb) from public.subscription_plans p where p.is_active and p.plan_code in('free','starter','professional','business');
$function$;
revoke all on function public.get_subscription_catalog() from public,anon;
grant execute on function public.get_subscription_catalog() to authenticated;

create or replace function public.get_my_subscription_prompt_state(p_business_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $function$
declare v_row record;
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not exists(select 1 from public.business_members bm where bm.business_id=p_business_id and bm.user_id=auth.uid() and bm.role='owner') then raise exception 'Business access denied' using errcode='42501'; end if;
 select b.verification_status,bs.first_plan_prompt_seen_at,bs.first_plan_prompt_dismissed_at,p.plan_code,bs.status,bs.billing_interval,bs.current_period_end,bs.cancel_at_period_end,bs.grace_period_ends_at into v_row from public.businesses b left join lateral(select x.* from public.business_subscriptions x where x.business_id=b.id order by x.created_at desc limit 1) bs on true left join public.subscription_plans p on p.id=bs.plan_id where b.id=p_business_id and b.archived_at is null;
 if not found then raise exception 'Business not found' using errcode='P0002'; end if;
 return jsonb_build_object('verification_status',v_row.verification_status,'first_prompt_seen_at',v_row.first_plan_prompt_seen_at,'first_prompt_dismissed_at',v_row.first_plan_prompt_dismissed_at,'plan_code',coalesce(v_row.plan_code,'free'),'subscription_status',coalesce(v_row.status,'active'),'billing_interval',v_row.billing_interval,'current_period_end',v_row.current_period_end,'cancel_at_period_end',coalesce(v_row.cancel_at_period_end,false),'grace_period_ends_at',v_row.grace_period_ends_at,'should_show_first_prompt',v_row.verification_status='verified' and v_row.first_plan_prompt_seen_at is null);
end;$function$;
revoke all on function public.get_my_subscription_prompt_state(uuid) from public,anon;
grant execute on function public.get_my_subscription_prompt_state(uuid) to authenticated;

create or replace function public.dismiss_my_first_plan_prompt(p_business_id uuid) returns timestamptz language plpgsql security definer set search_path='' as $function$
declare v_now timestamptz:=clock_timestamp();
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not exists(select 1 from public.business_members bm where bm.business_id=p_business_id and bm.user_id=auth.uid() and bm.role='owner') then raise exception 'Business owner access required' using errcode='42501'; end if;
 update public.business_subscriptions set first_plan_prompt_seen_at=coalesce(first_plan_prompt_seen_at,v_now),first_plan_prompt_dismissed_at=coalesce(first_plan_prompt_dismissed_at,v_now),updated_at=v_now where business_id=p_business_id and status in('active','trialing','past_due','paused');
 return v_now;
end;$function$;
revoke all on function public.dismiss_my_first_plan_prompt(uuid) from public,anon;
grant execute on function public.dismiss_my_first_plan_prompt(uuid) to authenticated;
