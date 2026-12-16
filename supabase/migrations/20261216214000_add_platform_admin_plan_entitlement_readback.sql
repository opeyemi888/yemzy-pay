-- Development-only plan entitlement read-back for the founder admin page.
-- Returns only active plan codes and entitlement values; never writes data.
create or replace function public.platform_admin_get_plan_entitlements()
returns table (
  plan_code text,
  display_name text,
  feature_key text,
  is_enabled boolean,
  limit_value bigint,
  config jsonb,
  entitlements_enforced boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if coalesce(auth.jwt()->'app_metadata'->>'platform_admin', 'false') <> 'true' then
    raise exception 'Platform administrator access required' using errcode = '42501';
  end if;

  return query
    select
      p.plan_code,
      p.display_name,
      e.feature_key,
      e.is_enabled,
      e.limit_value,
      e.config,
      p.entitlements_enforced
    from public.subscription_plans as p
    join public.subscription_plan_entitlements as e
      on e.plan_id = p.id
    where p.is_active = true
    order by p.plan_code, e.feature_key;
end;
$function$;

revoke all on function public.platform_admin_get_plan_entitlements() from public;
revoke all on function public.platform_admin_get_plan_entitlements() from anon;
grant execute on function public.platform_admin_get_plan_entitlements() to authenticated;

comment on function public.platform_admin_get_plan_entitlements()
is 'Read-only Development plan entitlement verification for authenticated platform administrators. Returns active plan entitlement values and enforcement flags only.';
