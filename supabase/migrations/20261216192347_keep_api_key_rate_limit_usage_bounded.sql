alter table private.business_api_key_usage drop constraint if exists business_api_key_usage_pkey;
alter table private.business_api_key_usage add constraint business_api_key_usage_pkey primary key(api_key_id);

create or replace function public.authenticate_business_api_key(p_api_key text,p_required_scope text default null)
returns jsonb language plpgsql security definer set search_path=''
as $function$
declare v_key private.business_api_keys%rowtype; v_count integer; v_window timestamptz; v_retry integer;
begin
 if auth.uid() is not null or coalesce(auth.role(),'')<>'service_role' then raise exception 'Service authentication only' using errcode='42501'; end if;
 if p_api_key is null or char_length(p_api_key)<>72 or p_api_key not like 'yp_live_%' then return null; end if;
 select * into v_key from private.business_api_keys where key_hash=extensions.digest(convert_to(p_api_key,'UTF8'),'sha256') and revoked_at is null and (expires_at is null or expires_at>now()) limit 1;
 if not found then return null; end if;
 if p_required_scope is not null and not (p_required_scope=any(v_key.scopes)) then return null; end if;
 v_window:=date_trunc('minute',clock_timestamp());
 insert into private.business_api_key_usage(api_key_id,window_start,request_count) values(v_key.id,v_window,1)
 on conflict(api_key_id) do update set request_count=case when private.business_api_key_usage.window_start=excluded.window_start
  then private.business_api_key_usage.request_count+1 else 1 end,window_start=excluded.window_start returning request_count into v_count;
 if v_count>v_key.rate_limit_per_minute then
  v_retry:=greatest(1,60-extract(second from clock_timestamp())::integer);
  return jsonb_build_object('rate_limited',true,'retry_after_seconds',v_retry);
 end if;
 update private.business_api_keys set last_used_at=clock_timestamp() where id=v_key.id;
 return jsonb_build_object('business_id',v_key.business_id,'api_key_id',v_key.id,'scopes',v_key.scopes,'rate_limit_per_minute',v_key.rate_limit_per_minute,
  'rate_limit_remaining',greatest(0,v_key.rate_limit_per_minute-v_count));
end;
$function$;
