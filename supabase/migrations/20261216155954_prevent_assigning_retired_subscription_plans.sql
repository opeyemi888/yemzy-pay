create or replace function private.enforce_active_subscription_plan()
returns trigger
language plpgsql
security definer
set search_path=''
as $function$
begin
 if not exists(select 1 from public.subscription_plans p where p.id=new.plan_id and p.is_active) then
  raise exception 'This subscription plan is inactive and cannot be assigned' using errcode='23514';
 end if;
 return new;
end;
$function$;

revoke all on function private.enforce_active_subscription_plan() from public,anon,authenticated;

drop trigger if exists enforce_active_subscription_plan_trigger on public.business_subscriptions;
create trigger enforce_active_subscription_plan_trigger
before insert or update of plan_id on public.business_subscriptions
for each row execute function private.enforce_active_subscription_plan();