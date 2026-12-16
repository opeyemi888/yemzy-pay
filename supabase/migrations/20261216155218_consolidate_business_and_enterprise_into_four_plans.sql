begin;
update public.subscription_plans set is_active=false,display_name='Enterprise (retired)',description='Retired legacy plan identifier. Enterprise-level capabilities are included in the Business plan.',updated_at=clock_timestamp(),revision=revision+1 where plan_code='enterprise' and is_active=true;
update public.subscription_plans set display_name='Business',description='Business plan, including Enterprise-level capabilities; independently configurable.',updated_at=clock_timestamp(),revision=revision+1 where plan_code='business';
alter table public.subscription_plans add constraint subscription_plans_only_four_active_plans_chk check (not is_active or plan_code in ('free','starter','professional','business'));
commit;