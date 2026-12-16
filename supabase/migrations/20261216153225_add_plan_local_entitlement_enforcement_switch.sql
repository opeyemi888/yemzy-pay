-- Plan-local entitlement enforcement switch.
-- Each subscription plan can be configured and enforced independently; pre-launch plans remain unrestricted.

alter table public.subscription_plans
 add column if not exists entitlements_enforced boolean not null default false;

create or replace function private.assert_business_entitlement(
 p_business_id uuid,p_feature_key text,p_requested_quantity bigint default null
)
returns void language plpgsql security definer set search_path=''
as $$
declare v_enabled boolean; v_limit bigint; v_configured boolean; v_enforced boolean;
begin
 select p.entitlements_enforced,
        coalesce(o.is_enabled,e.is_enabled),
        coalesce(o.limit_value,e.limit_value),
        (e.plan_id is not null or o.id is not null)
 into v_enforced,v_enabled,v_limit,v_configured
 from public.business_subscriptions s
 join public.subscription_plans p on p.id=s.plan_id
 left join public.subscription_plan_entitlements e on e.plan_id=p.id and e.feature_key=p_feature_key
 left join lateral (
  select x.* from public.business_entitlement_overrides x
  where x.business_id=p_business_id and x.feature_key=p_feature_key
   and x.starts_at<=now() and (x.ends_at is null or x.ends_at>now())
  order by x.starts_at desc,x.created_at desc limit 1
 ) o on true
 where s.business_id=p_business_id and s.status in ('trialing','active','past_due','paused')
 order by s.created_at desc limit 1;

 if not found or not coalesce(v_enforced,false) then return; end if;
 if not coalesce(v_configured,false) then raise exception 'This feature has not been configured for the current subscription plan' using errcode='42501'; end if;
 if coalesce(v_enabled,false)=false then raise exception 'This feature is not included in the current subscription plan' using errcode='42501'; end if;
 if v_limit is not null and p_requested_quantity is not null and p_requested_quantity>v_limit then raise exception 'This action exceeds the current subscription plan limit' using errcode='54000'; end if;
end;
$$;
revoke all on function private.assert_business_entitlement(uuid,text,bigint) from public,anon,authenticated,service_role;

create or replace function public.get_business_entitlements(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_result jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not public.is_business_member(p_business_id) then raise exception 'Business membership required' using errcode='42501'; end if;
 select jsonb_build_object(
  'business_id',p_business_id,'plan_code',p.plan_code,'plan_name',p.display_name,
  'plan_revision',p.revision,'entitlements_enforced',p.entitlements_enforced,
  'subscription_status',s.status,
  'features',coalesce((
   select jsonb_object_agg(fc.feature_key,jsonb_build_object(
    'enabled',case when not p.entitlements_enforced then coalesce(ov.is_enabled,pe.is_enabled,true) else coalesce(ov.is_enabled,pe.is_enabled,false) end,
    'configured',(pe.plan_id is not null or ov.id is not null),
    'limit',coalesce(ov.limit_value,pe.limit_value),
    'config',coalesce(ov.config,pe.config,'{}'::jsonb),
    'source',case when ov.id is not null then 'override' else 'plan' end
   ))
   from public.feature_catalog fc
   left join public.subscription_plan_entitlements pe on pe.plan_id=p.id and pe.feature_key=fc.feature_key
   left join lateral (
    select o.* from public.business_entitlement_overrides o where o.business_id=p_business_id and o.feature_key=fc.feature_key
     and o.starts_at<=now() and (o.ends_at is null or o.ends_at>now())
    order by o.starts_at desc,o.created_at desc limit 1
   ) ov on true where fc.is_active
  ),'{}'::jsonb)
 ) into v_result
 from public.business_subscriptions s join public.subscription_plans p on p.id=s.plan_id
 where s.business_id=p_business_id and s.status in ('trialing','active','past_due','paused')
 order by s.created_at desc limit 1;
 if v_result is null then raise exception 'Business subscription is not configured' using errcode='55000'; end if;
 return v_result;
end; $$;

create or replace function public.platform_admin_set_plan_enforcement(p_plan_code text,p_enforced boolean,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_plan_id uuid; v_old boolean; v_revision integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if coalesce(auth.jwt()->'app_metadata'->>'platform_admin','false')<>'true' then raise exception 'Platform administrator access required' using errcode='42501'; end if;
 if p_enforced is null then raise exception 'Enforcement setting is required' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A change reason of at least 8 characters is required' using errcode='22023'; end if;
 select id,entitlements_enforced into v_plan_id,v_old from public.subscription_plans where plan_code=p_plan_code and is_active for update;
 if v_plan_id is null then raise exception 'Active subscription plan not found' using errcode='22023'; end if;
 update public.subscription_plans set entitlements_enforced=p_enforced,revision=revision+1,updated_at=now() where id=v_plan_id returning revision into v_revision;
 insert into private.business_platform_audit_log(actor_user_id,action,entity_type,entity_id,before_data,after_data,reason)
 values(v_user,'subscription.plan_enforcement_changed','subscription_plan',v_plan_id,
  jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',v_old),
  jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',p_enforced,'revision',v_revision),btrim(p_reason));
 return jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',p_enforced,'revision',v_revision);
end; $$;

revoke all on function public.platform_admin_set_plan_enforcement(text,boolean,text) from public,anon;
grant execute on function public.platform_admin_set_plan_enforcement(text,boolean,text) to authenticated;
