-- Separate account-level legal businesses from operating branches.
-- Additional legal businesses are gated by an existing owned business plan; branches remain scoped to one legal business.

create or replace function private.assert_user_can_create_additional_business(p_user_id uuid)
returns void language plpgsql security definer set search_path=''
as $$
declare v_owned_count bigint; v_allowed boolean;
begin
 select count(*) into v_owned_count from public.business_members where user_id=p_user_id and role='owner';
 if v_owned_count=0 then return; end if;
 select exists(
  select 1 from public.business_members bm
  join public.business_subscriptions s on s.business_id=bm.business_id
  join public.subscription_plans p on p.id=s.plan_id
  left join public.subscription_plan_entitlements e on e.plan_id=p.id and e.feature_key='organisation.multiple_businesses'
  left join lateral (
   select o.* from public.business_entitlement_overrides o
   where o.business_id=bm.business_id and o.feature_key='organisation.multiple_businesses'
    and o.starts_at<=now() and (o.ends_at is null or o.ends_at>now())
   order by o.starts_at desc,o.created_at desc limit 1
  ) ov on true
  where bm.user_id=p_user_id and bm.role='owner' and s.status in ('trialing','active','past_due','paused')
   and (not p.entitlements_enforced or (coalesce(ov.is_enabled,e.is_enabled,false)=true
    and (coalesce(ov.limit_value,e.limit_value) is null or v_owned_count+1<=coalesce(ov.limit_value,e.limit_value)))
   )
 ) into v_allowed;
 if not coalesce(v_allowed,false) then
  raise exception 'Your current subscription does not allow creating another legal business. Add a separate branch under the existing business if it is the same legal entity.' using errcode='42501';
 end if;
end; $$;
revoke all on function private.assert_user_can_create_additional_business(uuid) from public,anon,authenticated,service_role;

create or replace function public.create_business_with_owner(
 p_name text,p_email text,p_phone text,p_address text,p_city text,p_state text,p_industry text,p_company_size text
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user_id uuid:=auth.uid(); v_business_id uuid;
begin
 if v_user_id is null then raise exception 'Not authenticated' using errcode='28000'; end if;
 if p_name is null or pg_catalog.char_length(pg_catalog.btrim(p_name))=0 then raise exception 'Business name is required' using errcode='22023'; end if;
 perform private.assert_user_can_create_additional_business(v_user_id);
 insert into public.businesses(name,email,phone,address,city,state,industry,company_size,currency,created_by)
 values(pg_catalog.btrim(p_name),p_email,p_phone,p_address,p_city,p_state,p_industry,p_company_size,'NGN',v_user_id) returning id into v_business_id;
 insert into public.business_members(business_id,user_id,role,added_by) values(v_business_id,v_user_id,'owner',v_user_id);
 return v_business_id;
end; $$;

create or replace function public.create_business_with_owner_in_organisation(
 p_organisation_id uuid,p_name text,p_email text,p_phone text,p_address text,p_city text,p_state text,p_industry text,p_company_size text
)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_business uuid; v_existing_business uuid; v_existing_count bigint;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if not exists(select 1 from public.organisation_members om where om.organisation_id=p_organisation_id and om.user_id=v_user and om.role in ('owner','admin')) then raise exception 'Organisation owner or admin access required' using errcode='42501'; end if;
 select count(*),min(id) into v_existing_count,v_existing_business from public.businesses where organisation_id=p_organisation_id and archived_at is null;
 if v_existing_count>0 then perform private.assert_business_entitlement(v_existing_business,'organisation.multiple_businesses',v_existing_count+1); end if;
 v_business:=public.create_business_with_owner(p_name,p_email,p_phone,p_address,p_city,p_state,p_industry,p_company_size);
 update public.businesses set organisation_id=p_organisation_id,updated_at=now() where id=v_business;
 insert into private.business_platform_audit_log(organisation_id,business_id,actor_user_id,action,entity_type,entity_id)
 values(p_organisation_id,v_business,v_user,'business.added_to_organisation','business',v_business);
 return v_business;
end; $$;

revoke all on function public.create_business_with_owner(text,text,text,text,text,text,text,text) from public,anon;
grant execute on function public.create_business_with_owner(text,text,text,text,text,text,text,text) to authenticated;
revoke all on function public.create_business_with_owner_in_organisation(uuid,text,text,text,text,text,text,text,text) from public,anon;
grant execute on function public.create_business_with_owner_in_organisation(uuid,text,text,text,text,text,text,text,text) to authenticated;
