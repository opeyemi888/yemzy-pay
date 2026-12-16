create or replace function public.authenticate_business_api_key(p_api_key text,p_required_scope text default null)
returns jsonb
language plpgsql
security definer
set search_path=''
as $function$
declare v_key private.business_api_keys%rowtype;
begin
  if auth.uid() is not null then raise exception 'Service authentication only' using errcode='42501'; end if;
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_api_key is null or char_length(p_api_key)<>72 or p_api_key not like 'yp_live_%' then return null; end if;
  select * into v_key from private.business_api_keys
  where key_hash=extensions.digest(convert_to(p_api_key,'UTF8'),'sha256')
    and revoked_at is null and (expires_at is null or expires_at>now()) limit 1;
  if not found then return null; end if;
  if p_required_scope is not null and not (p_required_scope=any(v_key.scopes)) then return null; end if;
  update private.business_api_keys set last_used_at=now() where id=v_key.id;
  return jsonb_build_object('business_id',v_key.business_id,'api_key_id',v_key.id,'scopes',v_key.scopes);
end;
$function$;

create or replace function public.create_business_webhook_endpoint(p_business_id uuid,p_label text,p_endpoint_url text,p_event_types text[])
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_id uuid:=gen_random_uuid(); v_secret text; v_secret_id uuid; v_events text[];
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_label is null or char_length(btrim(p_label)) not between 2 and 80 then raise exception 'Webhook label must contain 2 to 80 characters' using errcode='22023'; end if;
  if p_endpoint_url is null or char_length(p_endpoint_url) not between 12 and 2048
     or p_endpoint_url !~ '^https://[^/[:space:]]+([/][^[:space:]]*)?$'
     or p_endpoint_url ~ '^https://[^/@]+@'
     or lower(p_endpoint_url) ~ '^https://(localhost|[^/]*[.]localhost|[^/]*[.]local|[^/]*[.]internal|127[.]|10[.]|192[.]168[.]|172[.](1[6-9]|2[0-9]|3[01])[.]|0[.]0[.]0[.]0)(:|/|$)'
     or position('[' in p_endpoint_url)>0 then
    raise exception 'Webhook endpoint must be a public HTTPS URL without credentials or a local/private host' using errcode='22023';
  end if;
  if p_event_types is null or cardinality(p_event_types) not between 1 and 30 then raise exception 'Choose at least one supported webhook event' using errcode='22023'; end if;
  select array_agg(distinct x order by x) into v_events from unnest(p_event_types) x;
  if not v_events <@ array['employee.created','employee.updated','employee.archived','employee.leave_requested','employee.leave_approved','employee.leave_rejected','payroll.draft_created','payroll.submitted','payroll.approved','payroll.released','payroll.payment_recorded','business.branch_created','business.department_created']::text[] then raise exception 'One or more webhook event types are unsupported' using errcode='22023'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'webhooks.manage',null,null) then raise exception 'Webhook management permission required' using errcode='42501'; end if;
  v_secret:='yemzy_whsec_'||encode(extensions.gen_random_bytes(32),'hex');
  v_secret_id:=vault.create_secret(v_secret,'yemzy_webhook_'||v_id::text,'YEMZY PAY webhook signing secret for endpoint '||v_id::text,null);
  insert into private.business_webhook_endpoints(id,business_id,label,endpoint_url,event_types,signing_secret_id,created_by)
  values(v_id,p_business_id,btrim(p_label),p_endpoint_url,v_events,v_secret_id,v_actor);
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'integration.webhook_created','business_webhook_endpoint',v_id,jsonb_build_object('label',btrim(p_label),'endpoint_host',split_part(split_part(p_endpoint_url,'/',3),':',1),'event_types',v_events));
  return jsonb_build_object('id',v_id,'label',btrim(p_label),'endpoint_url',p_endpoint_url,'event_types',v_events,'signing_secret',v_secret);
end;
$function$;

create or replace function public.claim_business_webhook_deliveries(p_limit integer default 25)
returns table(delivery_id uuid,endpoint_id uuid,endpoint_url text,signing_secret_id uuid,event_type text,payload jsonb,attempt integer)
language plpgsql
security definer
set search_path=''
as $function$
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_limit is null or p_limit<1 or p_limit>50 then raise exception 'Claim limit must be between 1 and 50' using errcode='22023'; end if;
  return query
  with due as (
    select d.id from private.business_webhook_deliveries d
    join private.business_webhook_endpoints e on e.id=d.endpoint_id and e.business_id=d.business_id
    where d.status='pending' and d.next_attempt_at<=now() and e.status='active'
    order by d.next_attempt_at,d.created_at for update of d skip locked limit p_limit
  ), claimed as (
    update private.business_webhook_deliveries d set status='processing',attempts=d.attempts+1
    from due where d.id=due.id returning d.id,d.endpoint_id,d.event_type,d.payload,d.attempts,d.business_id
  )
  select c.id,c.endpoint_id,e.endpoint_url,e.signing_secret_id,c.event_type,c.payload,c.attempts
  from claimed c join private.business_webhook_endpoints e on e.id=c.endpoint_id and e.business_id=c.business_id
  where e.status='active';
end;
$function$;
