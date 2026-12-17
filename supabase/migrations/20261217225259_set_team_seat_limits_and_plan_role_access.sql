-- Team seat entitlement values represent additional seats beyond the permanent owner seat.
-- Product-facing allowance = owner + additional seats:
-- Free 1, Starter 3, Professional 8, Business/Enterprise 25.
update public.subscription_plan_entitlements e
set limit_value = case p.plan_code
  when 'free' then 0
  when 'starter' then 2
  when 'professional' then 7
  when 'business' then 24
end,
is_enabled = true,
updated_at = now()
from public.subscription_plans p
where e.plan_id = p.id
  and e.feature_key = 'team.user_seats'
  and p.plan_code in ('free','starter','professional','business');

-- Custom permission-built roles are reserved for Business/Enterprise.
-- Starter and Professional continue using protected standard role templates.
update public.subscription_plan_entitlements e
set is_enabled = (p.plan_code = 'business'),
    updated_at = now()
from public.subscription_plans p
where e.plan_id = p.id
  and e.feature_key = 'team.custom_roles'
  and p.plan_code in ('free','starter','professional','business');
