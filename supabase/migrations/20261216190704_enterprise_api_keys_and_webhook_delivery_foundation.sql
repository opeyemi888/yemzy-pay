insert into public.access_permissions(permission_key,category,description)
values
 ('api_keys.manage','Integrations','Create, view and revoke business API credentials.'),
 ('webhooks.manage','Integrations','Create, view and revoke business webhook endpoints.')
on conflict(permission_key) do update
set category=excluded.category,description=excluded.description;

create table if not exists private.business_api_keys (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  label text not null check (char_length(btrim(label)) between 2 and 80),
  key_prefix text not null,
  key_hash bytea not null unique,
  scopes text[] not null check (cardinality(scopes) between 1 and 25),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  expires_at timestamptz,
  revoked_at timestamptz,
  constraint business_api_keys_expiry_check check (expires_at is null or expires_at>created_at)
);
create index if not exists business_api_keys_business_active_idx
  on private.business_api_keys(business_id,created_at desc) where revoked_at is null;

create table if not exists private.business_webhook_endpoints (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  label text not null check (char_length(btrim(label)) between 2 and 80),
  endpoint_url text not null check (char_length(endpoint_url) between 12 and 2048),
  event_types text[] not null check (
    cardinality(event_types) between 1 and 30 and
    event_types <@ array[
      'employee.created','employee.updated','employee.archived',
      'employee.leave_requested','employee.leave_approved','employee.leave_rejected',
      'payroll.draft_created','payroll.submitted','payroll.approved',
      'payroll.released','payroll.payment_recorded',
      'business.branch_created','business.department_created'
    ]::text[]
  ),
  signing_secret_id uuid not null references vault.secrets(id) on delete restrict,
  status text not null default 'active' check (status in ('active','disabled','revoked')),
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  revoked_at timestamptz
);
create index if not exists business_webhook_endpoints_business_status_idx
  on private.business_webhook_endpoints(business_id,status,created_at desc);

create table if not exists private.business_webhook_deliveries (
  id uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete restrict,
  endpoint_id uuid not null references private.business_webhook_endpoints(id) on delete restrict,
  event_type text not null,
  payload jsonb not null check (jsonb_typeof(payload)='object'),
  status text not null default 'pending' check (status in ('pending','processing','delivered','failed')),
  attempts integer not null default 0 check (attempts between 0 and 8),
  next_attempt_at timestamptz not null default now(),
  last_http_status integer,
  last_error text,
  created_at timestamptz not null default now(),
  delivered_at timestamptz
);
create index if not exists business_webhook_deliveries_due_idx
  on private.business_webhook_deliveries(status,next_attempt_at,created_at)
  where status in ('pending','processing');

alter table private.business_api_keys enable row level security;
alter table private.business_webhook_endpoints enable row level security;
alter table private.business_webhook_deliveries enable row level security;
revoke all on private.business_api_keys from public,anon,authenticated;
revoke all on private.business_webhook_endpoints from public,anon,authenticated;
revoke all on private.business_webhook_deliveries from public,anon,authenticated;

create or replace function public.create_business_api_key(
  p_business_id uuid,p_label text,p_scopes text[],p_expires_at timestamptz default null
) returns jsonb language plpgsql security definer set search_path=''
as $function$
declare
  v_actor uuid:=auth.uid(); v_key text; v_hash bytea; v_id uuid; v_scopes text[]; v_scope text;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_label is null or char_length(btrim(p_label)) not between 2 and 80 then raise exception 'API key label must contain 2 to 80 characters' using errcode='22023'; end if;
  if p_scopes is null or cardinality(p_scopes) not between 1 and 25 then raise exception 'Choose between 1 and 25 API permission scopes' using errcode='22023'; end if;
  if p_expires_at is not null and (p_expires_at<=now() or p_expires_at>now()+interval '365 days') then raise exception 'API keys may expire within the next 365 days' using errcode='22023'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'api_keys.manage',null,null) then raise exception 'API key management permission required' using errcode='42501'; end if;
  select array_agg(distinct x order by x) into v_scopes from unnest(p_scopes) x;
  foreach v_scope in array v_scopes loop
    if not exists(select 1 from public.access_permissions where permission_key=v_scope) then raise exception 'Unknown API permission scope: %',v_scope using errcode='22023'; end if;
    if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,v_scope,null,null) then raise exception 'You cannot create an API key with a permission you do not hold: %',v_scope using errcode='42501'; end if;
  end loop;
  v_key:='yp_live_'||encode(extensions.gen_random_bytes(32),'hex');
  v_hash:=extensions.digest(convert_to(v_key,'UTF8'),'sha256');
  insert into private.business_api_keys(business_id,label,key_prefix,key_hash,scopes,created_by,expires_at)
  values(p_business_id,btrim(p_label),left(v_key,16),v_hash,v_scopes,v_actor,p_expires_at) returning id into v_id;
  insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,after_data)
  values(p_business_id,v_actor,'integration.api_key_created','business_api_key',v_id,jsonb_build_object('label',btrim(p_label),'prefix',left(v_key,16),'scopes',v_scopes,'expires_at',p_expires_at));
  return jsonb_build_object('id',v_id,'label',btrim(p_label),'api_key',v_key,'key_prefix',left(v_key,16),'scopes',v_scopes,'expires_at',p_expires_at);
end;
$function$;

create or replace function public.list_business_api_keys(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'api_keys.manage',null,null) then raise exception 'API key management permission required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'key_prefix',key_prefix,'scopes',scopes,'created_at',created_at,'last_used_at',last_used_at,'expires_at',expires_at,'revoked_at',revoked_at) order by created_at desc),'[]'::jsonb)
  into v_result from private.business_api_keys where business_id=p_business_id;
  return v_result;
end;
$function$;

create or replace function public.revoke_business_api_key(p_business_id uuid,p_api_key_id uuid,p_reason text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_rows integer;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_reason is null or char_length(btrim(p_reason))<8 or char_length(p_reason)>500 then raise exception 'A reason of at least 8 characters is required' using errcode='22023'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'api_keys.manage',null,null) then raise exception 'API key management permission required' using errcode='42501'; end if;
  update private.business_api_keys set revoked_at=coalesce(revoked_at,now()) where id=p_api_key_id and business_id=p_business_id and revoked_at is null;
  get diagnostics v_rows=row_count;
  if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason) values(p_business_id,v_actor,'integration.api_key_revoked','business_api_key',p_api_key_id,btrim(p_reason)); end if;
  return v_rows=1;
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
     or p_endpoint_url ~ '^https://\\[' then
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

create or replace function public.list_business_webhook_endpoints(p_business_id uuid)
returns jsonb language plpgsql stable security definer set search_path=''
as $function$
declare v_actor uuid:=auth.uid(); v_result jsonb;
begin
  if v_actor is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if not public.is_business_owner(p_business_id) and not private.user_has_business_permission(p_business_id,v_actor,'webhooks.manage',null,null) then raise exception 'Webhook management permission required' using errcode='42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label,'endpoint_url',endpoint_url,'event_types',event_types,'status',status,'created_at',created_at,'updated_at',updated_at,'revoked_at',revoked_at) order by created_at desc),'[]'::jsonb)
  into v_result from private.business_webhook_endpoints where business_id=p_business_id;
  return v_result;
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
  update private.business_webhook_endpoints set status='revoked',revoked_at=coalesce(revoked_at,now()),updated_at=now() where id=p_endpoint_id and business_id=p_business_id and status<>'revoked';
  get diagnostics v_rows=row_count;
  if v_rows=1 then insert into private.business_platform_audit_log(business_id,actor_user_id,action,entity_type,entity_id,reason) values(p_business_id,v_actor,'integration.webhook_revoked','business_webhook_endpoint',p_endpoint_id,btrim(p_reason)); end if;
  return v_rows=1;
end;
$function$;

create or replace function public.authenticate_business_api_key(p_api_key text,p_required_scope text default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_key private.business_api_keys%rowtype;
begin
  if auth.uid() is not null then raise exception 'Service authentication only' using errcode='42501'; end if;
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_api_key is null or char_length(p_api_key)<>79 or p_api_key not like 'yp_live_%' then return null; end if;
  select * into v_key from private.business_api_keys where key_hash=extensions.digest(convert_to(p_api_key,'UTF8'),'sha256') and revoked_at is null and (expires_at is null or expires_at>now()) limit 1;
  if not found then return null; end if;
  if p_required_scope is not null and not (p_required_scope=any(v_key.scopes)) then return null; end if;
  update private.business_api_keys set last_used_at=now() where id=v_key.id;
  return jsonb_build_object('business_id',v_key.business_id,'api_key_id',v_key.id,'scopes',v_key.scopes);
end;
$function$;

create or replace function public.enqueue_business_webhook_event(p_business_id uuid,p_event_type text,p_payload jsonb)
returns integer language plpgsql security definer set search_path=''
as $function$
declare v_count integer;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload)<>'object' or octet_length(p_payload::text)>262144 then raise exception 'Webhook payload must be an object no larger than 256 KB' using errcode='22023'; end if;
  if p_event_type not in ('employee.created','employee.updated','employee.archived','employee.leave_requested','employee.leave_approved','employee.leave_rejected','payroll.draft_created','payroll.submitted','payroll.approved','payroll.released','payroll.payment_recorded','business.branch_created','business.department_created') then raise exception 'Unsupported webhook event type' using errcode='22023'; end if;
  insert into private.business_webhook_deliveries(business_id,endpoint_id,event_type,payload)
  select e.business_id,e.id,p_event_type,p_payload from private.business_webhook_endpoints e
  where e.business_id=p_business_id and e.status='active' and p_event_type=any(e.event_types);
  get diagnostics v_count=row_count;
  return v_count;
end;
$function$;

create or replace function public.claim_business_webhook_deliveries(p_limit integer default 25)
returns table(delivery_id uuid,endpoint_id uuid,endpoint_url text,signing_secret_id uuid,event_type text,payload jsonb,attempt integer)
language plpgsql security definer set search_path=''
as $function$
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  if p_limit is null or p_limit<1 or p_limit>50 then raise exception 'Claim limit must be between 1 and 50' using errcode='22023'; end if;
  return query
  with due as (
    select d.id from private.business_webhook_deliveries d
    where d.status='pending' and d.next_attempt_at<=now()
    order by d.next_attempt_at,d.created_at for update skip locked limit p_limit
  ), claimed as (
    update private.business_webhook_deliveries d set status='processing',attempts=d.attempts+1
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
    update private.business_webhook_deliveries set status='delivered',last_http_status=p_http_status,last_error=null,delivered_at=now() where id=p_delivery_id;
  elsif v_delivery.attempts>=8 then
    v_status:='failed';
    update private.business_webhook_deliveries set status='failed',last_http_status=p_http_status,last_error=left(coalesce(p_error,'Delivery failed'),1000) where id=p_delivery_id;
  else
    v_status:='pending';
    update private.business_webhook_deliveries set status='pending',last_http_status=p_http_status,last_error=left(coalesce(p_error,'Delivery failed'),1000),
      next_attempt_at=now()+case v_delivery.attempts when 1 then interval '1 minute' when 2 then interval '5 minutes' when 3 then interval '15 minutes' when 4 then interval '1 hour' when 5 then interval '3 hours' when 6 then interval '6 hours' else interval '12 hours' end
    where id=p_delivery_id;
  end if;
  return v_status;
end;
$function$;

create or replace function public.get_business_webhook_signing_secret(p_secret_id uuid)
returns text language plpgsql stable security definer set search_path=''
as $function$
declare v_secret text;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
  select decrypted_secret into v_secret from vault.decrypted_secrets where id=p_secret_id;
  return v_secret;
end;
$function$;

revoke all on function public.create_business_api_key(uuid,text,text[],timestamptz) from public,anon;
revoke all on function public.list_business_api_keys(uuid) from public,anon;
revoke all on function public.revoke_business_api_key(uuid,uuid,text) from public,anon;
revoke all on function public.create_business_webhook_endpoint(uuid,text,text,text[]) from public,anon;
revoke all on function public.list_business_webhook_endpoints(uuid) from public,anon;
revoke all on function public.revoke_business_webhook_endpoint(uuid,uuid,text) from public,anon;
revoke all on function public.authenticate_business_api_key(text,text) from public,anon,authenticated;
revoke all on function public.enqueue_business_webhook_event(uuid,text,jsonb) from public,anon,authenticated;
revoke all on function public.claim_business_webhook_deliveries(integer) from public,anon,authenticated;
revoke all on function public.complete_business_webhook_delivery(uuid,boolean,integer,text) from public,anon,authenticated;
revoke all on function public.get_business_webhook_signing_secret(uuid) from public,anon,authenticated;
grant execute on function public.create_business_api_key(uuid,text,text[],timestamptz) to authenticated;
grant execute on function public.list_business_api_keys(uuid) to authenticated;
grant execute on function public.revoke_business_api_key(uuid,uuid,text) to authenticated;
grant execute on function public.create_business_webhook_endpoint(uuid,text,text,text[]) to authenticated;
grant execute on function public.list_business_webhook_endpoints(uuid) to authenticated;
grant execute on function public.revoke_business_webhook_endpoint(uuid,uuid,text) to authenticated;
grant execute on function public.authenticate_business_api_key(text,text) to service_role;
grant execute on function public.enqueue_business_webhook_event(uuid,text,jsonb) to service_role;
grant execute on function public.claim_business_webhook_deliveries(integer) to service_role;
grant execute on function public.complete_business_webhook_delivery(uuid,boolean,integer,text) to service_role;
grant execute on function public.get_business_webhook_signing_secret(uuid) to service_role;
