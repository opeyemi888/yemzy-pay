create or replace function public.platform_admin_set_plan_enforcement(p_plan_code text,p_enforced boolean,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
 v_user uuid:=auth.uid();
 v_plan_id uuid;
 v_old boolean;
 v_revision integer;
 v_missing integer;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if coalesce(auth.jwt()->'app_metadata'->>'platform_admin','false')<>'true' then raise exception 'Platform administrator access required' using errcode='42501'; end if;
 if p_enforced is null then raise exception 'Enforcement setting is required' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A change reason of at least 8 characters is required' using errcode='22023'; end if;
 select id,entitlements_enforced into v_plan_id,v_old from public.subscription_plans where plan_code=p_plan_code and is_active for update;
 if v_plan_id is null then raise exception 'Active subscription plan not found' using errcode='22023'; end if;
 if p_enforced and not coalesce(v_old,false) then
  select count(*) into v_missing from public.feature_catalog fc
  where fc.is_active and not exists(select 1 from public.subscription_plan_entitlements e where e.plan_id=v_plan_id and e.feature_key=fc.feature_key);
  if v_missing>0 then raise exception 'Cannot enable plan enforcement: configure all % active feature entitlements first',v_missing using errcode='55000'; end if;
 end if;
 update public.subscription_plans set entitlements_enforced=p_enforced,revision=revision+1,updated_at=now() where id=v_plan_id returning revision into v_revision;
 insert into private.business_platform_audit_log(actor_user_id,action,entity_type,entity_id,before_data,after_data,reason)
 values(v_user,'subscription.plan_enforcement_changed','subscription_plan',v_plan_id,
  jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',v_old),
  jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',p_enforced,'revision',v_revision),btrim(p_reason));
 return jsonb_build_object('plan_code',p_plan_code,'entitlements_enforced',p_enforced,'revision',v_revision);
end; $function$;