create extension if not exists pg_cron;
create extension if not exists pg_net;

create table if not exists private.webhook_worker_request_nonces(
 nonce uuid primary key,created_at timestamptz not null default now()
);
alter table private.webhook_worker_request_nonces enable row level security;
revoke all on private.webhook_worker_request_nonces from public,anon,authenticated;

do $block$
declare v_secret text;
begin
 select decrypted_secret into v_secret from vault.decrypted_secrets where name='webhook_worker_hmac_key';
 if v_secret is null then
  perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'webhook_worker_hmac_key','HMAC secret authenticating scheduled YEMZY PAY webhook worker dispatches');
 end if;
end;
$block$;

create or replace function public.verify_webhook_worker_request(p_timestamp bigint,p_nonce uuid,p_signature text)
returns boolean language plpgsql security definer set search_path=''
as $function$
declare v_secret text; v_expected text; v_inserted uuid;
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_timestamp is null or abs(extract(epoch from clock_timestamp())::bigint-p_timestamp)>90 or p_nonce is null
  or p_signature is null or p_signature !~ '^[a-f0-9]{64}$' then return false; end if;
 select decrypted_secret into v_secret from vault.decrypted_secrets where name='webhook_worker_hmac_key';
 if v_secret is null then return false; end if;
 v_expected:=encode(extensions.hmac(convert_to(p_timestamp::text||'.'||p_nonce::text,'UTF8'),convert_to(v_secret,'UTF8'),'sha256'),'hex');
 if v_expected<>lower(p_signature) then return false; end if;
 insert into private.webhook_worker_request_nonces(nonce) values(p_nonce) on conflict do nothing returning nonce into v_inserted;
 delete from private.webhook_worker_request_nonces where created_at<now()-interval '1 day';
 return v_inserted is not null;
end;
$function$;

create or replace function private.dispatch_webhook_delivery_worker()
returns bigint language plpgsql security definer set search_path=''
as $function$
declare v_secret text; v_timestamp bigint; v_nonce uuid:=gen_random_uuid(); v_signature text; v_request_id bigint;
begin
 select decrypted_secret into v_secret from vault.decrypted_secrets where name='webhook_worker_hmac_key';
 if v_secret is null then raise exception 'Webhook worker signing secret is not configured'; end if;
 v_timestamp:=extract(epoch from clock_timestamp())::bigint;
 v_signature:=encode(extensions.hmac(convert_to(v_timestamp::text||'.'||v_nonce::text,'UTF8'),convert_to(v_secret,'UTF8'),'sha256'),'hex');
 select net.http_post(
  url:='https://ufvgojmafmmwgfuohxph.supabase.co/functions/v1/webhook-delivery-worker',
  headers:=jsonb_build_object('Content-Type','application/json','apikey','eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InVmdmdvam1hZm1td2dmdW9oeHBoIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTczNjk1NTMsImV4cCI6MjExMjk0NTU1M30.Aw3gTeP51xzdyQ7Oyp3h8gpaaGBUDQLw5wY8uEwj1IQ','x-yemzy-timestamp',v_timestamp::text,'x-yemzy-nonce',v_nonce::text,'x-yemzy-signature',v_signature),
  body:='{}'::jsonb,timeout_milliseconds:=10000
 ) into v_request_id;
 return v_request_id;
end;
$function$;

revoke all on function public.verify_webhook_worker_request(bigint,uuid,text) from public,anon,authenticated;
grant execute on function public.verify_webhook_worker_request(bigint,uuid,text) to service_role;
revoke all on function private.dispatch_webhook_delivery_worker() from public,anon,authenticated;
grant execute on function private.dispatch_webhook_delivery_worker() to postgres;

select cron.unschedule(jobid) from cron.job where jobname='yemzy-webhook-delivery-worker';
select cron.schedule('yemzy-webhook-delivery-worker','* * * * *','select private.dispatch_webhook_delivery_worker();');
