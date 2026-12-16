alter table private.business_webhook_deliveries
  add column if not exists processing_started_at timestamptz;

create or replace function public.claim_business_webhook_deliveries(p_limit integer default 25)
returns table(delivery_id uuid,endpoint_id uuid,endpoint_url text,signing_secret_id uuid,event_type text,payload jsonb,attempt integer)
language plpgsql security definer set search_path=''
as $function$
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_limit is null or p_limit<1 or p_limit>50 then raise exception 'Claim limit must be between 1 and 50' using errcode='22023'; end if;
  update private.business_webhook_deliveries
  set status='failed',processing_started_at=null,last_error='Maximum attempts reached after worker timeout'
  where status='processing' and processing_started_at<=now()-interval '5 minutes' and attempts>=8;
  return query
  with due as (
    select d.id from private.business_webhook_deliveries d
    join private.business_webhook_endpoints e on e.id=d.endpoint_id and e.business_id=d.business_id
    where e.status='active' and (
      (d.status='pending' and d.next_attempt_at<=now())
      or (d.status='processing' and d.processing_started_at<=now()-interval '5 minutes' and d.attempts<8)
    )
    order by d.next_attempt_at,d.created_at for update of d skip locked limit p_limit
  ), claimed as (
    update private.business_webhook_deliveries d set status='processing',attempts=d.attempts+1,processing_started_at=now()
    from due where d.id=due.id returning d.id,d.endpoint_id,d.event_type,d.payload,d.attempts,d.business_id
  )
  select c.id,c.endpoint_id,e.endpoint_url,e.signing_secret_id,c.event_type,c.payload,c.attempts
  from claimed c join private.business_webhook_endpoints e on e.id=c.endpoint_id and e.business_id=c.business_id
  where e.status='active';
end;
$function$;

create or replace function public.complete_business_webhook_delivery(p_delivery_id uuid,p_success boolean,p_http_status integer default null,p_error text default null)
returns text language plpgsql security definer set search_path=''
as $function$
declare v_delivery private.business_webhook_deliveries%rowtype; v_status text;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_http_status is not null and p_http_status not between 100 and 599 then raise exception 'Invalid HTTP status' using errcode='22023'; end if;
  select * into v_delivery from private.business_webhook_deliveries where id=p_delivery_id for update;
  if not found then raise exception 'Webhook delivery not found' using errcode='P0002'; end if;
  if v_delivery.status<>'processing' then raise exception 'Webhook delivery is not being processed' using errcode='55000'; end if;
  if p_success then
    v_status:='delivered';
    update private.business_webhook_deliveries set status='delivered',last_http_status=p_http_status,last_error=null,delivered_at=now(),processing_started_at=null where id=p_delivery_id;
  elsif v_delivery.attempts>=8 then
    v_status:='failed';
    update private.business_webhook_deliveries set status='failed',last_http_status=p_http_status,last_error=left(coalesce(p_error,'Delivery failed'),1000),processing_started_at=null where id=p_delivery_id;
  else
    v_status:='pending';
    update private.business_webhook_deliveries set status='pending',last_http_status=p_http_status,last_error=left(coalesce(p_error,'Delivery failed'),1000),processing_started_at=null,
      next_attempt_at=now()+case v_delivery.attempts when 1 then interval '1 minute' when 2 then interval '5 minutes' when 3 then interval '15 minutes' when 4 then interval '1 hour' when 5 then interval '3 hours' when 6 then interval '6 hours' else interval '12 hours' end
    where id=p_delivery_id;
  end if;
  return v_status;
end;
$function$;

create or replace function public.revoke_business_webhook_endpoint(p_business_id uuid,p_endpoint_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_rows integer;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'webhooks.manage',null,null) then raise exception 'Webhook management permission required' using errcode='42501'; end if;
  update private.business_webhook_endpoints set status='revoked',revoked_at=coalesce(revoked_at,now()),updated_at=now()
  where id=p_endpoint_id and business_id=p_business_id and status<>'revoked';
  get diagnostics v_rows=row_count;
  if v_rows=1 then
    update private.business_webhook_deliveries set status='failed',processing_started_at=null,last_error='Webhook endpoint revoked'
    where endpoint_id=p_endpoint_id and business_id=p_business_id and status in ('pending','processing');
    insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason)
    values(p_business_id,v_actor,'integration.webhook_revoked','business_webhook_endpoint',p_endpoint_id,btrim(p_reason));
  end if;
  return v_rows=1;
end;
$function$;
