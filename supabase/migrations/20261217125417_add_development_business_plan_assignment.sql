-- Development-only business subscription assignment for YEMZY PAY testing.
create or replace function public.platform_admin_list_business_subscriptions()
returns table (business_id uuid,business_name text,plan_code text,plan_name text,subscription_status text)
language plpgsql stable security definer set search_path = ''
as $function$
begin
 if auth.uid() is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if coalesce(auth.jwt()->'app_metadata'->>'platform_admin','false')<>'true' then raise exception 'Platform administrator access required' using errcode='42501'; end if;
 return query
 select b.id,b.name,p.plan_code,p.display_name,s.status
 from public.businesses b
 left join lateral (
  select bs.plan_id,bs.status from public.business_subscriptions bs
  where bs.business_id=b.id and bs.status in ('trialing','active','past_due','paused')
  order by bs.created_at desc limit 1
 ) s on true
 left join public.subscription_plans p on p.id=s.plan_id
 where b.archived_at is null order by b.created_at desc,b.name;
end;$function$;

create or replace function public.platform_admin_assign_business_plan(p_business_id uuid,p_plan_code text,p_reason text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
 v_user uuid:=auth.uid();
 v_plan public.subscription_plans%rowtype;
 v_subscription public.business_subscriptions%rowtype;
 v_before jsonb;
 v_after jsonb;
begin
 if v_user is null then raise exception 'Authentication required' using errcode='28000'; end if;
 if coalesce(auth.jwt()->'app_metadata'->>'platform_admin','false')<>'true' then raise exception 'Platform administrator access required' using errcode='42501'; end if;
 if p_business_id is null then raise exception 'A business is required' using errcode='22023'; end if;
 if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
 perform 1 from public.businesses where id=p_business_id and archived_at is null for update;
 if not found then raise exception 'Business not found or archived' using errcode='22023'; end if;
 select * into v_plan from public.subscription_plans where plan_code=lower(btrim(p_plan_code)) and is_active for share;
 if not found then raise exception 'The selected plan is not active or does not exist' using errcode='22023'; end if;
 select * into v_subscription from public.business_subscriptions
 where business_id=p_business_id and status in ('trialing','active','past_due','paused')
 order by created_at desc limit 1 for update;
 if found then
  v_before:=jsonb_build_object('subscription_id',v_subscription.id,'plan_id',v_subscription.plan_id,'status',v_subscription.status);
  update public.business_subscriptions set plan_id=v_plan.id,status='active',provider='development_admin',
   provider_customer_id=null,provider_subscription_id=null,
   metadata=coalesce(metadata,'{}'::jsonb)||jsonb_build_object('development_plan_assignment',true,'assigned_by',v_user,'assignment_reason',btrim(p_reason),'assigned_at',now()),
   updated_at=now() where id=v_subscription.id returning * into v_subscription;
 else
  insert into public.business_subscriptions(business_id,plan_id,status,provider,metadata)
  values(p_business_id,v_plan.id,'active','development_admin',jsonb_build_object('development_plan_assignment',true,'assigned_by',v_user,'assignment_reason',btrim(p_reason),'assigned_at',now()))
  returning * into v_subscription;
  v_before:=null;
 end if;
 v_after:=jsonb_build_object('subscription_id',v_subscription.id,'plan_code',v_plan.plan_code,'plan_name',v_plan.display_name,'status',v_subscription.status);
 insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,before_data,after_data,reason)
 values(p_business_id,v_user,'subscription.development_plan_assigned','business_subscription',v_subscription.id,v_before,v_after,btrim(p_reason));
 return v_after;
end;$function$;

revoke all on function public.platform_admin_list_business_subscriptions() from public,anon;
revoke all on function public.platform_admin_assign_business_plan(uuid,text,text) from public,anon;
grant execute on function public.platform_admin_list_business_subscriptions() to authenticated;
grant execute on function public.platform_admin_assign_business_plan(uuid,text,text) to authenticated;
